# DevServer.jl — Agent-first JSON introspection & RPC dispatch (mirroring Therapy's /_therapy/status)

mutable struct RecollectApp{B <: AbstractRecollectBackend}
    backend::B
    schema::Schema
    registry::FunctionRegistry
    broker::SyncBroker{B}
    target::Symbol
    migrations_dir::String
    last_error::Union{Nothing, Dict{String, Any}}
    max_rpc_body_bytes::Int
    max_row_bytes::Int
end

function RecollectApp(
    backend::B,
    schema::Schema;
    registry::FunctionRegistry = default_registry(),
    target::Symbol = :edge,
    migrations_dir::AbstractString = "recollect/migrations",
    max_rpc_body_bytes::Int = 1_048_576,
    max_row_bytes::Int = 32 * 1024,
) where {B <: AbstractRecollectBackend}
    broker = SyncBroker(backend, schema; registry = registry)
    return RecollectApp{B}(backend, schema, registry, broker, target, String(migrations_dir), nothing, max_rpc_body_bytes, max_row_bytes)
end

"""Clear sticky `last_error` on a `RecollectApp` after investigating an internal 500 error."""
function clear_error!(app::RecollectApp)::Nothing
    app.last_error = nothing
    return nothing
end

"""Machine-readable status payload for `GET /_recollect/status` (coding agents & dev overlay)."""
function status_payload(app::RecollectApp)::Dict{String, Any}
    v = verify(app.schema; target = app.target)
    return Dict{String, Any}(
        "ok" => v["ok"] && app.last_error === nothing,
        "engine" => String(nameof(typeof(app.backend))),
        "target" => String(app.target),
        "schema_sha256" => v["schema_sha256"],
        "commit_version" => backend_version(app.backend),
        "queries" => sort([String(k) for k in keys(app.registry.queries)]),
        "mutations" => sort([String(k) for k in keys(app.registry.mutations)]),
        "actions" => sort([String(k) for k in keys(app.registry.actions)]),
        "active_ws_clients" => lock(app.broker.lock) do; length(app.broker.senders); end,
        "diagnostics" => v["diagnostics"],
        "last_error" => app.last_error,
    )
end

"""Handle a JSON RPC request (`POST /_recollect/rpc`) returning `(status::Int, body::Dict)`."""
function handle_rpc_request(
    app::RecollectApp,
    payload::AbstractDict;
    auth::Union{Nothing, AuthContext} = nothing,
    dev_mode::Bool = false,
)::Tuple{Int, Dict{String, Any}}
    kind_str = String(Base.get(payload, "kind", "query"))
    kind = if kind_str == "query"
        :query
    elseif kind_str == "mutation"
        :mutation
    elseif kind_str == "action"
        :action
    else
        return (400, Dict{String, Any}("ok" => false, "errorCode" => "invalid_kind", "errorMessage" => "Unknown kind: $kind_str"))
    end
    raw_fname = String(Base.get(payload, "udfPath", ""))
    raw_args = Base.get(payload, "args", Any[])
    raw_kwargs = Base.get(payload, "kwargs", Dict{String, Any}())

    try
        if is_auth_expired(auth)
            throw(RecollectError(:auth_expired, "Authentication token expired"; status = 401))
        end
        fdef = _lookup_function_by_name(app.registry, kind, raw_fname)
        fdef.auth === :internal && throw(RecollectError(:forbidden, "Internal function `$(fdef.name)` cannot be invoked over RPC"; status = 403))
        coerced_args = _coerce_call_args(fdef, raw_args)
        coerced_kw = _extract_whitelisted_kwargs(fdef, raw_kwargs)
        if kind === :query
            qr = run_query(app.backend, app.schema, fdef, coerced_args...; auth = auth, coerced_kw...)
            return (200, Dict{String, Any}(
                "ok" => true,
                "ts" => qr.snapshot_ver,
                "result" => _serialize_query_result(qr.result),
            ))
        elseif kind === :mutation
            mr = run_mutation(app.backend, app.schema, fdef, coerced_args...; auth = auth, max_row_bytes = app.max_row_bytes, coerced_kw...)
            try
                broadcast_changes!(app.broker, mr.changes, mr.commit_ver)
            catch
            end
            return (200, Dict{String, Any}(
                "ok" => true,
                "ts" => mr.commit_ver,
                "result" => _serialize_query_result(mr.result),
            ))
        else
            res = run_action(app.backend, app.schema, fdef, coerced_args...; registry = app.registry, auth = auth, broker = app.broker, coerced_kw...)
            return (200, Dict{String, Any}(
                "ok" => true,
                "result" => _serialize_query_result(res),
            ))
        end
    catch e
        if e isa RecollectError
            return (e.status, Dict{String, Any}("ok" => false, "errorCode" => String(e.code), "errorMessage" => e.message))
        end
        app.last_error = Dict{String, Any}("message" => sprint(showerror, e), "function" => raw_fname)
        err_msg = dev_mode ? sprint(showerror, e) : "Internal server error"
        return (500, Dict{String, Any}("ok" => false, "errorCode" => "internal_error", "errorMessage" => err_msg))
    end
end
