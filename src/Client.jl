# Client.jl — Standalone HTTP RPC client using Julia stdlib Downloads.jl
#
# Zero HTTP.jl dependency: works cleanly inside Pluto notebooks,
# Snapshot.jl, Therapy.jl, and standalone Julia scripts.

struct RecollectClient
    base_url::String
    token::Union{Nothing, String}
end

function RecollectClient(base_url::AbstractString; token::Union{Nothing, AbstractString} = nothing)
    u = rstrip(String(base_url), '/')
    return RecollectClient(u, token === nothing ? nothing : String(token))
end

function _rpc_post(client::RecollectClient, body_dict::Dict{String, Any})
    url = "$(client.base_url)/_recollect/rpc"
    headers = Pair{String, String}["Content-Type" => "application/json", "Accept" => "application/json"]
    if client.token !== nothing
        push!(headers, "Authorization" => "Bearer $(client.token)")
    end
    in_buf = IOBuffer(JSON.json(body_dict))
    out_buf = IOBuffer()
    resp = Downloads.request(
        url;
        method = "POST",
        headers = headers,
        input = in_buf,
        output = out_buf,
        timeout = 30.0,
        throw = false,
    )
    resp isa Downloads.RequestError && throw(RecollectError(:network_error, resp.message; status = 503))
    raw = String(take!(out_buf))
    parsed = if isempty(raw)
        Dict{String, Any}()
    else
        try
            p = JSON.parse(raw)
            p isa AbstractDict ? p : Dict{String, Any}("errorMessage" => raw)
        catch
            Dict{String, Any}("errorMessage" => raw)
        end
    end
    if resp.status >= 400
        code = Symbol(String(Base.get(parsed, "errorCode", "rpc_error")))
        msg = String(Base.get(parsed, "errorMessage", raw))
        throw(RecollectError(code, msg; status = resp.status))
    end
    return parsed
end

"""Call a remote `@query` over HTTPS POST `/_recollect/rpc`."""
function call_query(client::RecollectClient, name::Symbol, args...; return_type::Type = Any, kwargs...)
    res = _rpc_post(client, Dict{String, Any}(
        "kind" => "query",
        "udfPath" => String(name),
        "args" => Any[lower_value(a, :wire) for a in args],
        "kwargs" => Dict{String, Any}(String(k) => lower_value(v, :wire) for (k, v) in kwargs),
    ))
    val = Base.get(res, "result", nothing)
    return _lift_rpc_result(return_type, val)
end

"""Call a remote `@mutation` over HTTPS POST `/_recollect/rpc`."""
function call_mutation(client::RecollectClient, name::Symbol, args...; return_type::Type = Any, kwargs...)
    res = _rpc_post(client, Dict{String, Any}(
        "kind" => "mutation",
        "udfPath" => String(name),
        "args" => Any[lower_value(a, :wire) for a in args],
        "kwargs" => Dict{String, Any}(String(k) => lower_value(v, :wire) for (k, v) in kwargs),
    ))
    val = Base.get(res, "result", nothing)
    return _lift_rpc_result(return_type, val)
end

"""Call a remote `@action` over HTTPS POST `/_recollect/rpc`."""
function call_action(client::RecollectClient, name::Symbol, args...; return_type::Type = Any, kwargs...)
    res = _rpc_post(client, Dict{String, Any}(
        "kind" => "action",
        "udfPath" => String(name),
        "args" => Any[lower_value(a, :wire) for a in args],
        "kwargs" => Dict{String, Any}(String(k) => lower_value(v, :wire) for (k, v) in kwargs),
    ))
    val = Base.get(res, "result", nothing)
    return _lift_rpc_result(return_type, val)
end

function _lift_rpc_result(::Type{T}, val) where {T}
    T === Any && return val
    if Nothing <: T
        (val === nothing || val === missing) && return nothing
        return _lift_rpc_result(Base.nonnothingtype(T), val)
    end
    if T <: PageResult && val isa AbstractDict
        E = T.parameters[1]
        items = _lift_rpc_result(Vector{E}, Base.get(val, "items", Any[]))
        nc_raw = Base.get(val, "next_cursor", nothing)
        nc = (nc_raw === nothing || nc_raw === missing) ? nothing : String(nc_raw)
        hm = Bool(Base.get(val, "has_more", false))
        return PageResult{E}(items, nc, hm)
    elseif T <: AbstractVector && val isa AbstractVector
        E = eltype(T)
        return E[_lift_rpc_result(E, x) for x in val]
    elseif _is_recollect_table(T) && val isa AbstractDict
        return lift_row(T, val)
    else
        return lift_value(T, val)
    end
end
