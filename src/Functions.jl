# Functions.jl — Convex-style @query, @mutation, @action + fail-closed auth
#
# Auth is fail-closed by default (`auth = :required`, PocketBase pattern) so
# AI coding agents can never accidentally ship an unauthenticated endpoint.

struct FunctionDef
    name::Symbol
    kind::Symbol              # :query | :mutation | :action
    fn::Function
    auth::Symbol              # :required | :public | :internal
    return_type::Type
    arg_names::Vector{Symbol}
    arg_types::Vector{Type}
    kwarg_names::Vector{Symbol}
    kwarg_types::Vector{Type}
    source_file::String
    source_line::Int
    min_pos_args::Int
    max_pos_args::Int
end

function FunctionDef(
    name::Symbol,
    kind::Symbol,
    fn::Function,
    auth::Symbol,
    return_type::Type,
    arg_names::Vector{Symbol},
    arg_types::Vector{Type},
    kwarg_names::Vector{Symbol},
    kwarg_types::Vector{Type},
    source_file::String,
    source_line::Int,
)
    n = length(arg_names)
    return FunctionDef(name, kind, fn, auth, return_type, arg_names, arg_types, kwarg_names, kwarg_types, source_file, source_line, n, n)
end

mutable struct FunctionRegistry
    queries::Dict{Symbol, FunctionDef}
    mutations::Dict{Symbol, FunctionDef}
    actions::Dict{Symbol, FunctionDef}
end

FunctionRegistry() = FunctionRegistry(
    Dict{Symbol, FunctionDef}(),
    Dict{Symbol, FunctionDef}(),
    Dict{Symbol, FunctionDef}(),
)

const _GLOBAL_REGISTRY = FunctionRegistry()
default_registry() = _GLOBAL_REGISTRY

function register_function!(reg::FunctionRegistry, def::FunctionDef)::FunctionDef
    if def.kind === :query
        reg.queries[def.name] = def
    elseif def.kind === :mutation
        reg.mutations[def.name] = def
    elseif def.kind === :action
        reg.actions[def.name] = def
    else
        throw(ArgumentError("Unknown Recollect function kind: $(def.kind)"))
    end
    return def
end

function _parse_fn_macro_args(kind::Symbol, args...)
    auth = :required
    fn_ex = nothing
    for a in args
        if a isa Expr && a.head === :(=) && a.args[1] === :auth
            v = a.args[2]
            val = v isa QuoteNode ? v.value : v
            (val === :required || val === :public || val === :internal) || throw(ArgumentError("auth must be :required, :public, or :internal, got $v"))
            auth = val
        else
            fn_ex = a
        end
    end
    fn_ex isa Expr && fn_ex.head === :function || throw(ArgumentError("@$kind expects a `function ... end` definition"))
    return auth, fn_ex
end

function _extract_signature_meta(fn_ex::Expr)
    sig = fn_ex.args[1]
    ret_type_ex = :(Any)
    call_ex = sig
    if sig isa Expr && sig.head === :(::)
        call_ex = sig.args[1]
        ret_type_ex = sig.args[2]
    end
    call_ex isa Expr && call_ex.head === :call || throw(ArgumentError("Invalid function signature: $sig"))
    fname = call_ex.args[1]
    fname isa Symbol || throw(ArgumentError("Function name must be a Symbol, got $fname"))

    arg_names = Symbol[]
    arg_type_exprs = Any[]
    kw_names = Symbol[]
    kw_type_exprs = Any[]
    min_pos = 0
    max_pos = 0
    has_varargs = false

    pos_idx = 0
    for a in call_ex.args[2:end]
        if a isa Expr && a.head === :parameters
            for kw in a.args
                (kw isa Expr && kw.head === :...) && continue
                decl = (kw isa Expr && kw.head === :kw) ? kw.args[1] : kw
                if decl isa Expr && decl.head === :(::)
                    push!(kw_names, decl.args[1] isa Symbol ? decl.args[1] : :_kw)
                    push!(kw_type_exprs, decl.args[2])
                elseif decl isa Symbol
                    push!(kw_names, decl)
                    push!(kw_type_exprs, :Any)
                end
            end
        else
            pos_idx += 1
            pos_idx == 1 && continue # skip ctx::QueryCtx / MutationCtx / ActionCtx
            if a isa Expr && a.head === :...
                has_varargs = true
                continue
            end
            is_opt = a isa Expr && a.head === :kw
            is_opt || (min_pos += 1)
            max_pos += 1
            decl = is_opt ? a.args[1] : a
            if decl isa Expr && decl.head === :(::)
                if length(decl.args) == 1
                    push!(arg_names, Symbol("_arg", pos_idx - 1))
                    push!(arg_type_exprs, decl.args[1])
                else
                    push!(arg_names, decl.args[1] isa Symbol ? decl.args[1] : Symbol("_arg", pos_idx - 1))
                    push!(arg_type_exprs, decl.args[2])
                end
            elseif decl isa Symbol
                push!(arg_names, decl)
                push!(arg_type_exprs, :Any)
            end
        end
    end
    if has_varargs
        max_pos = typemax(Int)
    end
    return fname, ret_type_ex, arg_names, arg_type_exprs, kw_names, kw_type_exprs, min_pos, max_pos
end

function _build_fn_macro(kind::Symbol, src::LineNumberNode, args...)
    auth, fn_ex = _parse_fn_macro_args(kind, args...)
    fname, ret_type_ex, arg_names, arg_type_exprs, kw_names, kw_type_exprs, min_pos, max_pos = _extract_signature_meta(fn_ex)
    sfile = String(src.file)
    sline = Int(src.line)
    return quote
        $(esc(fn_ex))
        Recollect.register_function!(
            Recollect.default_registry(),
            Recollect.FunctionDef(
                $(QuoteNode(fname)),
                $(QuoteNode(kind)),
                $(esc(fname)),
                $(QuoteNode(auth)),
                $(esc(ret_type_ex)),
                $arg_names,
                Type[$(map(esc, arg_type_exprs)...)],
                $kw_names,
                Type[$(map(esc, kw_type_exprs)...)],
                $sfile,
                $sline,
                $min_pos,
                $max_pos,
            ),
        )
        $(esc(fname))
    end
end

"""
    @query [auth = :required | :public] function my_query(ctx::QueryCtx, ...)::ReturnType ... end

Register a read-only, reactive Recollect query. Auth is fail-closed (`:required`) by default.
"""
macro query(args...)
    return _build_fn_macro(:query, __source__, args...)
end

"""
    @mutation [auth = :required | :public] function my_mutation(ctx::MutationCtx, ...)::ReturnType ... end

Register an atomic, serializable OCC Recollect mutation (pure of external I/O).
"""
macro mutation(args...)
    return _build_fn_macro(:mutation, __source__, args...)
end

"""
    @action [auth = :required | :public] function my_action(ctx::ActionCtx, ...)::ReturnType ... end

Register an unconstrained side-effect action (HTTP, LLM APIs, SciML compute).
Cannot touch storage directly; calls `run_query` and `run_mutation`.
"""
macro action(args...)
    return _build_fn_macro(:action, __source__, args...)
end

"""Execute a registered `@query` with read-set tracking and auth enforcement."""
function run_query(
    backend::AbstractRecollectBackend,
    schema::Schema,
    fdef::FunctionDef,
    args...;
    auth::Union{Nothing, AuthContext} = nothing,
    max_rows_read::Int = 5000,
    kwargs...,
)
    fdef.kind === :query || throw(RecollectError(:wrong_function_kind, "`$(fdef.name)` is not a @query"))
    is_auth_expired(auth) && throw(RecollectError(:auth_expired, "Authentication token expired"; status = 401))
    if fdef.auth === :required && auth === nothing
        throw(RecollectError(:unauthenticated, "Query `$(fdef.name)` requires authentication"; status = 401))
    end
    return backend_with_snapshot(backend) do ver
        ctx = QueryCtx(backend, schema, auth, ver, now_utc_ms(), ReadSet(), 0, max_rows_read)
        res = fdef.fn(ctx, args...; kwargs...)
        return (result = res, snapshot_ver = ver, read_set = ctx.read_set, rows_read = ctx.rows_read)
    end
end

function run_query(
    backend::AbstractRecollectBackend,
    schema::Schema,
    fn::Function,
    args...;
    registry::FunctionRegistry = default_registry(),
    auth::Union{Nothing, AuthContext} = nothing,
    max_rows_read::Int = 5000,
    kwargs...,
)
    fdef = get_function_def(registry, :query, nameof(fn))
    return run_query(backend, schema, fdef, args...; auth = auth, max_rows_read = max_rows_read, kwargs...)
end

function run_query(ctx::ActionCtx, fn::Function, args...; kwargs...)
    return run_query(ctx.backend, ctx.schema, fn, args...; registry = ctx.registry, auth = ctx.auth, kwargs...).result
end

"""
    run_mutation(backend, schema, fdef_or_fn, args...; auth, max_retries=5, kwargs...)

Execute a registered `@mutation` with Convex-style Optimistic Concurrency Control:
runs against a snapshot, buffers writes, and commits atomically via `backend_commit_occ`
with automatic bounded retry on `OccConflictError`.
"""
function run_mutation(
    backend::AbstractRecollectBackend,
    schema::Schema,
    fdef::FunctionDef,
    args...;
    auth::Union{Nothing, AuthContext} = nothing,
    max_retries::Int = 5,
    max_rows_read::Int = 5000,
    max_writes::Int = 100,
    max_row_bytes::Int = 32 * 1024,
    kwargs...,
)
    fdef.kind === :mutation || throw(RecollectError(:wrong_function_kind, "`$(fdef.name)` is not a @mutation"))
    is_auth_expired(auth) && throw(RecollectError(:auth_expired, "Authentication token expired"; status = 401))
    if fdef.auth === :required && auth === nothing
        throw(RecollectError(:unauthenticated, "Mutation `$(fdef.name)` requires authentication"; status = 401))
    end
    for attempt in 1:max_retries
        ver, ctx, res = backend_with_snapshot(backend) do snap_ver
            mctx = MutationCtx(
                backend,
                schema,
                auth,
                snap_ver,
                now_utc_ms(),
                ReadSet(),
                WriteSet(),
                Dict{Tuple{String, String}, Union{Nothing, Dict{String, Any}}}(),
                0,
                max_rows_read,
                max_writes,
                max_row_bytes,
            )
            r = fdef.fn(mctx, args...; kwargs...)
            return (snap_ver, mctx, r)
        end
        try
            commit_ver, changes = backend_commit_occ(backend, schema, ver, ctx.read_set, ctx.write_set)
            return (result = res, commit_ver = commit_ver, changes = changes, attempts = attempt)
        catch e
            if e isa OccConflictError
                attempt < max_retries ? continue : break
            end
            rethrow(e)
        end
    end
    throw(RecollectError(:occ_conflict, "Mutation `$(fdef.name)` exceeded $max_retries OCC retries"; status = 409))
end

function run_mutation(
    backend::AbstractRecollectBackend,
    schema::Schema,
    fn::Function,
    args...;
    registry::FunctionRegistry = default_registry(),
    auth::Union{Nothing, AuthContext} = nothing,
    max_retries::Int = 5,
    max_row_bytes::Int = 32 * 1024,
    kwargs...,
)
    fdef = get_function_def(registry, :mutation, nameof(fn))
    return run_mutation(backend, schema, fdef, args...; auth = auth, max_retries = max_retries, max_row_bytes = max_row_bytes, kwargs...)
end

function run_mutation(ctx::ActionCtx, fn::Function, args...; kwargs...)
    mr = run_mutation(ctx.backend, ctx.schema, fn, args...; registry = ctx.registry, auth = ctx.auth, kwargs...)
    if ctx.broker !== nothing && !isempty(mr.changes)
        try
            broadcast_changes!(ctx.broker, mr.changes, mr.commit_ver)
        catch
        end
    end
    return mr.result
end

"""Execute a registered `@action`."""
function run_action(
    backend::AbstractRecollectBackend,
    schema::Schema,
    fdef::FunctionDef,
    args...;
    registry::FunctionRegistry = default_registry(),
    auth::Union{Nothing, AuthContext} = nothing,
    broker::Any = nothing,
    kwargs...,
)
    fdef.kind === :action || throw(RecollectError(:wrong_function_kind, "`$(fdef.name)` is not an @action"))
    is_auth_expired(auth) && throw(RecollectError(:auth_expired, "Authentication token expired"; status = 401))
    if fdef.auth === :required && auth === nothing
        throw(RecollectError(:unauthenticated, "Action `$(fdef.name)` requires authentication"; status = 401))
    end
    ctx = ActionCtx(backend, schema, auth, registry, broker)
    return fdef.fn(ctx, args...; kwargs...)
end

function run_action(
    backend::AbstractRecollectBackend,
    schema::Schema,
    fn::Function,
    args...;
    registry::FunctionRegistry = default_registry(),
    auth::Union{Nothing, AuthContext} = nothing,
    broker::Any = nothing,
    kwargs...,
)
    fdef = get_function_def(registry, :action, nameof(fn))
    return run_action(backend, schema, fdef, args...; registry = registry, auth = auth, broker = broker, kwargs...)
end

function get_function_def(reg::FunctionRegistry, kind::Symbol, name::Symbol)::FunctionDef
    dict = kind === :query ? reg.queries : (kind === :mutation ? reg.mutations : reg.actions)
    haskey(dict, name) || throw(RecollectError(:unknown_function, "Unknown Recollect @$kind `$name`"; status = 404))
    return dict[name]
end
