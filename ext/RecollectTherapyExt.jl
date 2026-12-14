module RecollectTherapyExt

using Recollect
using Therapy
using JSON
using UUIDs

# Zero-state value handle returned by `use_mutation(fn)` so Therapy's closure
# rebinding (`_KFH_CAP_*`) compiles cleanly through WasmTarget's TrimVerifier.
struct MutationHandle{F}
    udf_path::String
end

@noinline _rc_arg_reset()::Nothing = ccall((:arg_reset, "recollect"), Cvoid, ())
@noinline _rc_arg_str(s::Therapy.WasmTarget.WasmExternRef)::Nothing = ccall((:arg_str, "recollect"), Cvoid, (Therapy.WasmTarget.WasmExternRef,), s)
@noinline _rc_arg_i64(v::Int64)::Nothing = ccall((:arg_i64, "recollect"), Cvoid, (Int64,), v)
@noinline _rc_arg_i32(v::Int32)::Nothing = ccall((:arg_i32, "recollect"), Cvoid, (Int32,), v)
@noinline _rc_arg_f64(v::Float64)::Nothing = ccall((:arg_f64, "recollect"), Cvoid, (Float64,), v)
@noinline _rc_arg_bool(v::Int32)::Nothing = ccall((:arg_bool, "recollect"), Cvoid, (Int32,), v)
@noinline _rc_arg_null()::Nothing = ccall((:arg_null, "recollect"), Cvoid, ())
@noinline _rc_arg_json_str(s::Therapy.WasmTarget.WasmExternRef)::Nothing = ccall((:arg_json_str, "recollect"), Cvoid, (Therapy.WasmTarget.WasmExternRef,), s)
@noinline _rc_arg_bytes_start(n::Int32)::Nothing = ccall((:arg_bytes_start, "recollect"), Cvoid, (Int32,), n)
@noinline _rc_arg_bytes_push(b::Int32)::Nothing = ccall((:arg_bytes_push, "recollect"), Cvoid, (Int32,), b)
@noinline _rc_arg_bytes_end()::Nothing = ccall((:arg_bytes_end, "recollect"), Cvoid, ())
@noinline _rc_arg_obj_start()::Nothing = ccall((:arg_obj_start, "recollect"), Cvoid, ())
@noinline _rc_arg_obj_str(k::Therapy.WasmTarget.WasmExternRef, s::Therapy.WasmTarget.WasmExternRef)::Nothing = ccall((:arg_obj_str, "recollect"), Cvoid, (Therapy.WasmTarget.WasmExternRef, Therapy.WasmTarget.WasmExternRef), k, s)
@noinline _rc_arg_obj_i64(k::Therapy.WasmTarget.WasmExternRef, v::Int64)::Nothing = ccall((:arg_obj_i64, "recollect"), Cvoid, (Therapy.WasmTarget.WasmExternRef, Int64), k, v)
@noinline _rc_arg_obj_i32(k::Therapy.WasmTarget.WasmExternRef, v::Int32)::Nothing = ccall((:arg_obj_i32, "recollect"), Cvoid, (Therapy.WasmTarget.WasmExternRef, Int32), k, v)
@noinline _rc_arg_obj_f64(k::Therapy.WasmTarget.WasmExternRef, v::Float64)::Nothing = ccall((:arg_obj_f64, "recollect"), Cvoid, (Therapy.WasmTarget.WasmExternRef, Float64), k, v)
@noinline _rc_arg_obj_bool(k::Therapy.WasmTarget.WasmExternRef, v::Int32)::Nothing = ccall((:arg_obj_bool, "recollect"), Cvoid, (Therapy.WasmTarget.WasmExternRef, Int32), k, v)
@noinline _rc_arg_obj_null(k::Therapy.WasmTarget.WasmExternRef)::Nothing = ccall((:arg_obj_null, "recollect"), Cvoid, (Therapy.WasmTarget.WasmExternRef,), k)
@noinline _rc_arg_obj_vec_str_start()::Nothing = ccall((:arg_obj_vec_str_start, "recollect"), Cvoid, ())
@noinline _rc_arg_obj_vec_str_push(s::Therapy.WasmTarget.WasmExternRef)::Nothing = ccall((:arg_obj_vec_str_push, "recollect"), Cvoid, (Therapy.WasmTarget.WasmExternRef,), s)
@noinline _rc_arg_obj_vec_str_end(k::Therapy.WasmTarget.WasmExternRef)::Nothing = ccall((:arg_obj_vec_str_end, "recollect"), Cvoid, (Therapy.WasmTarget.WasmExternRef,), k)
@noinline _rc_arg_obj_end()::Nothing = ccall((:arg_obj_end, "recollect"), Cvoid, ())

@noinline _rc_kw_str(k::Therapy.WasmTarget.WasmExternRef, s::Therapy.WasmTarget.WasmExternRef)::Nothing = ccall((:kw_str, "recollect"), Cvoid, (Therapy.WasmTarget.WasmExternRef, Therapy.WasmTarget.WasmExternRef), k, s)
@noinline _rc_kw_i64(k::Therapy.WasmTarget.WasmExternRef, v::Int64)::Nothing = ccall((:kw_i64, "recollect"), Cvoid, (Therapy.WasmTarget.WasmExternRef, Int64), k, v)
@noinline _rc_kw_i32(k::Therapy.WasmTarget.WasmExternRef, v::Int32)::Nothing = ccall((:kw_i32, "recollect"), Cvoid, (Therapy.WasmTarget.WasmExternRef, Int32), k, v)
@noinline _rc_kw_f64(k::Therapy.WasmTarget.WasmExternRef, v::Float64)::Nothing = ccall((:kw_f64, "recollect"), Cvoid, (Therapy.WasmTarget.WasmExternRef, Float64), k, v)
@noinline _rc_kw_bool(k::Therapy.WasmTarget.WasmExternRef, v::Int32)::Nothing = ccall((:kw_bool, "recollect"), Cvoid, (Therapy.WasmTarget.WasmExternRef, Int32), k, v)
@noinline _rc_kw_null(k::Therapy.WasmTarget.WasmExternRef)::Nothing = ccall((:kw_null, "recollect"), Cvoid, (Therapy.WasmTarget.WasmExternRef,), k)
@noinline _rc_kw_json_str(k::Therapy.WasmTarget.WasmExternRef, s::Therapy.WasmTarget.WasmExternRef)::Nothing = ccall((:kw_json_str, "recollect"), Cvoid, (Therapy.WasmTarget.WasmExternRef, Therapy.WasmTarget.WasmExternRef), k, s)
@noinline _rc_kw_bytes_start(k::Therapy.WasmTarget.WasmExternRef, n::Int32)::Nothing = ccall((:kw_bytes_start, "recollect"), Cvoid, (Therapy.WasmTarget.WasmExternRef, Int32), k, n)
@noinline _rc_kw_bytes_end()::Nothing = ccall((:kw_bytes_end, "recollect"), Cvoid, ())
@noinline _rc_kw_obj_end(k::Therapy.WasmTarget.WasmExternRef)::Nothing = ccall((:kw_obj_end, "recollect"), Cvoid, (Therapy.WasmTarget.WasmExternRef,), k)

@noinline _rc_mut_invoke(p::Therapy.WasmTarget.WasmExternRef)::Nothing = ccall((:mut_invoke, "recollect"), Cvoid, (Therapy.WasmTarget.WasmExternRef,), p)

@inline _push_mut_arg(v::String) = _rc_arg_str(Therapy.WasmTarget.to_js_string(v))
@inline _push_mut_arg(v::Recollect.Id) = _rc_arg_str(Therapy.WasmTarget.to_js_string(v.val))
@inline _push_mut_arg(v::Recollect.EpochMs) = _rc_arg_i64(v.ms)
@inline _push_mut_arg(v::Bool) = _rc_arg_bool(v ? Int32(1) : Int32(0))
@inline _push_mut_arg(v::Int64) = _rc_arg_i64(v)
@inline _push_mut_arg(v::Int32) = _rc_arg_i32(v)
@inline _push_mut_arg(v::Float64) = _rc_arg_f64(v)
@inline _push_mut_arg(v::Enum) = _rc_arg_i32(Int32(v))
@inline _push_mut_arg(::Nothing) = _rc_arg_null()
@inline function _push_mut_arg(v::Vector{UInt8})
    _rc_arg_bytes_start(Int32(length(v)))
    i = 1
    n = length(v)
    while i <= n
        @inbounds _rc_arg_bytes_push(Int32(v[i]))
        i += 1
    end
    _rc_arg_bytes_end()
end
@inline function _push_mut_obj_field(k::String, v)
    jk = Therapy.WasmTarget.to_js_string(k)
    if v === nothing
        _rc_arg_obj_null(jk)
    elseif v isa String
        _rc_arg_obj_str(jk, Therapy.WasmTarget.to_js_string(v))
    elseif v isa Recollect.Id
        _rc_arg_obj_str(jk, Therapy.WasmTarget.to_js_string(v.val))
    elseif v isa Recollect.EpochMs
        _rc_arg_obj_i64(jk, v.ms)
    elseif v isa Bool
        _rc_arg_obj_bool(jk, v ? Int32(1) : Int32(0))
    elseif v isa Int64
        _rc_arg_obj_i64(jk, v)
    elseif v isa Int32
        _rc_arg_obj_i32(jk, v)
    elseif v isa Float64
        _rc_arg_obj_f64(jk, v)
    elseif v isa Enum
        _rc_arg_obj_i32(jk, Int32(v))
    elseif v isa Vector{String}
        _rc_arg_obj_vec_str_start()
        for s in v
            _rc_arg_obj_vec_str_push(Therapy.WasmTarget.to_js_string(s))
        end
        _rc_arg_obj_vec_str_end(jk)
    end
    return nothing
end
@generated function _push_json_struct_obj(v::T) where {T}
    fnames = fieldnames(T)
    calls = Expr[:(_push_mut_obj_field($(String(fn)), getfield(v, $(QuoteNode(fn))))) for fn in fnames]
    return Expr(:block, :(_rc_arg_obj_start()), calls..., :(return nothing))
end
@inline function _push_mut_arg(v::Recollect.JSONValue)
    inner = v.value
    if inner isa String
        _rc_arg_json_str(Therapy.WasmTarget.to_js_string(inner))
    else
        _push_json_struct_obj(inner)
        _rc_arg_obj_end()
    end
end

@inline function _push_mut_kwarg(k::Symbol, v)
    jk = Therapy.WasmTarget.to_js_string(string(k))
    if v === nothing
        _rc_kw_null(jk)
    elseif v isa String
        _rc_kw_str(jk, Therapy.WasmTarget.to_js_string(v))
    elseif v isa Recollect.Id
        _rc_kw_str(jk, Therapy.WasmTarget.to_js_string(v.val))
    elseif v isa Recollect.EpochMs
        _rc_kw_i64(jk, v.ms)
    elseif v isa Bool
        _rc_kw_bool(jk, v ? Int32(1) : Int32(0))
    elseif v isa Int64
        _rc_kw_i64(jk, v)
    elseif v isa Int32
        _rc_kw_i32(jk, v)
    elseif v isa Float64
        _rc_kw_f64(jk, v)
    elseif v isa Enum
        _rc_kw_i32(jk, Int32(v))
    elseif v isa Vector{UInt8}
        _rc_kw_bytes_start(jk, Int32(length(v)))
        i = 1
        n = length(v)
        while i <= n
            @inbounds _rc_arg_bytes_push(Int32(v[i]))
            i += 1
        end
        _rc_kw_bytes_end()
    elseif v isa Recollect.JSONValue
        inner = v.value
        if inner isa String
            _rc_kw_json_str(jk, Therapy.WasmTarget.to_js_string(inner))
        else
            _push_json_struct_obj(inner)
            _rc_kw_obj_end(jk)
        end
    end
    return nothing
end

# Fixed-arity positional methods avoid Core._apply_iterate vararg splatting so
# WasmTarget compiles every mutation call site to zero-allocation WasmGC.
function (h::MutationHandle)()::Nothing
    _rc_arg_reset()
    _rc_mut_invoke(Therapy.WasmTarget.to_js_string(h.udf_path))
    return nothing
end
function (h::MutationHandle)(a)::Nothing
    _rc_arg_reset()
    _push_mut_arg(a)
    _rc_mut_invoke(Therapy.WasmTarget.to_js_string(h.udf_path))
    return nothing
end
function (h::MutationHandle)(a, b)::Nothing
    _rc_arg_reset()
    _push_mut_arg(a)
    _push_mut_arg(b)
    _rc_mut_invoke(Therapy.WasmTarget.to_js_string(h.udf_path))
    return nothing
end
function (h::MutationHandle)(a, b, c)::Nothing
    _rc_arg_reset()
    _push_mut_arg(a)
    _push_mut_arg(b)
    _push_mut_arg(c)
    _rc_mut_invoke(Therapy.WasmTarget.to_js_string(h.udf_path))
    return nothing
end
function (h::MutationHandle)(a, b, c, d)::Nothing
    _rc_arg_reset()
    _push_mut_arg(a)
    _push_mut_arg(b)
    _push_mut_arg(c)
    _push_mut_arg(d)
    _rc_mut_invoke(Therapy.WasmTarget.to_js_string(h.udf_path))
    return nothing
end
function (h::MutationHandle)(a, b, c, d, e)::Nothing
    _rc_arg_reset()
    _push_mut_arg(a)
    _push_mut_arg(b)
    _push_mut_arg(c)
    _push_mut_arg(d)
    _push_mut_arg(e)
    _rc_mut_invoke(Therapy.WasmTarget.to_js_string(h.udf_path))
    return nothing
end
function (h::MutationHandle)(a, b, c, d, e, f)::Nothing
    _rc_arg_reset()
    _push_mut_arg(a)
    _push_mut_arg(b)
    _push_mut_arg(c)
    _push_mut_arg(d)
    _push_mut_arg(e)
    _push_mut_arg(f)
    _rc_mut_invoke(Therapy.WasmTarget.to_js_string(h.udf_path))
    return nothing
end
function (h::MutationHandle)(a, b, c, d, e, f, g)::Nothing
    _rc_arg_reset()
    _push_mut_arg(a)
    _push_mut_arg(b)
    _push_mut_arg(c)
    _push_mut_arg(d)
    _push_mut_arg(e)
    _push_mut_arg(f)
    _push_mut_arg(g)
    _rc_mut_invoke(Therapy.WasmTarget.to_js_string(h.udf_path))
    return nothing
end
function (h::MutationHandle)(a, b, c, d, e, f, g, h2)::Nothing
    _rc_arg_reset()
    _push_mut_arg(a)
    _push_mut_arg(b)
    _push_mut_arg(c)
    _push_mut_arg(d)
    _push_mut_arg(e)
    _push_mut_arg(f)
    _push_mut_arg(g)
    _push_mut_arg(h2)
    _rc_mut_invoke(Therapy.WasmTarget.to_js_string(h.udf_path))
    return nothing
end
function (h::MutationHandle)(args...; kwargs...)::Nothing
    _rc_arg_reset()
    for a in args
        _push_mut_arg(a)
    end
    for (k, v) in pairs(kwargs)
        _push_mut_kwarg(k, v)
    end
    _rc_mut_invoke(Therapy.WasmTarget.to_js_string(h.udf_path))
    return nothing
end

struct _ReactiveInputSpec
    is_kwarg::Bool
    pos_idx::Int
    kw_name::String
    signal_id::UInt64
    val_type::DataType
end

struct _QueryBinding
    data_sig_id::UInt64
    loading_sig_id::UInt64
    err_sig_id::UInt64
    cursor_sig_id::UInt64    # UInt64(0) unless :page_result
    has_more_sig_id::UInt64  # UInt64(0) unless :page_result
    result_kind::Symbol      # :vector | :page_result | :scalar | :table | :opt_table
    row_type::DataType
    udf_path::String
    args::Vector{Any}
    kwargs::Dict{String, Any}
    reactive_inputs::Vector{_ReactiveInputSpec}
end

struct _MutationBinding
    pending_sig_id::UInt64
    err_sig_id::UInt64
    udf_path::String
end

const _MAX_BINDINGS = 2048
const _BINDINGS_LOCK = ReentrantLock()
const _QUERY_BINDINGS = Dict{UInt64, _QueryBinding}()
const _QUERY_BINDING_ORDER = UInt64[]
const _MUTATION_BINDINGS = Dict{UInt64, _MutationBinding}()
const _MUTATION_BINDING_ORDER = UInt64[]

function _put_query_binding!(sig_id::UInt64, qb::_QueryBinding)
    lock(_BINDINGS_LOCK) do
        if !haskey(_QUERY_BINDINGS, sig_id)
            push!(_QUERY_BINDING_ORDER, sig_id)
        end
        _QUERY_BINDINGS[sig_id] = qb
        while length(_QUERY_BINDING_ORDER) > _MAX_BINDINGS
            old = popfirst!(_QUERY_BINDING_ORDER)
            delete!(_QUERY_BINDINGS, old)
        end
    end
end

function _put_mutation_binding!(sig_id::UInt64, mb::_MutationBinding)
    lock(_BINDINGS_LOCK) do
        if !haskey(_MUTATION_BINDINGS, sig_id)
            push!(_MUTATION_BINDING_ORDER, sig_id)
        end
        _MUTATION_BINDINGS[sig_id] = mb
        while length(_MUTATION_BINDING_ORDER) > _MAX_BINDINGS
            old = popfirst!(_MUTATION_BINDING_ORDER)
            delete!(_MUTATION_BINDINGS, old)
        end
    end
end

function _wire_arg_val(v)
    if v === nothing
        return nothing
    elseif v isa Recollect.Id
        return v.val
    elseif v isa Recollect.EpochMs
        return v.ms
    elseif v isa Enum
        return Int32(v)
    elseif v isa Int64
        return string(v)
    elseif v isa Recollect.JSONValue
        return v.value
    elseif v isa Vector{UInt8}
        return Recollect.Base64.base64encode(v)
    else
        return v
    end
end

function _pull_json_field_expr(FT, key_str::String)
    if FT isa Union && Nothing <: FT
        inner = FT.a === Nothing ? FT.b : FT.a
        inner_ex = _pull_json_field_expr(inner, key_str)
        return :(_rc_j_is_null(_WT.to_js_string($key_str)) != Int32(0) ? nothing : $inner_ex)
    elseif FT === String
        return :(_WT.from_js_string(_rc_j_str(_WT.to_js_string($key_str))))
    elseif FT <: Recollect.Id
        return :($FT(_WT.from_js_string(_rc_j_str(_WT.to_js_string($key_str)))))
    elseif FT === Recollect.EpochMs
        return :($(Recollect.EpochMs)(_rc_j_i64(_WT.to_js_string($key_str))))
    elseif FT === Bool
        return :(_rc_j_i32(_WT.to_js_string($key_str)) != Int32(0))
    elseif FT === Int64
        return :(_rc_j_i64(_WT.to_js_string($key_str)))
    elseif FT === Int32
        return :(_rc_j_i32(_WT.to_js_string($key_str)))
    elseif FT === Float64
        return :(_rc_j_f64(_WT.to_js_string($key_str)))
    elseif FT <: Enum
        return :($FT(_rc_j_i32(_WT.to_js_string($key_str))))
    elseif FT === Vector{String}
        return :(_rc_pull_j_vec_str($key_str))
    elseif FT === Vector{Int64}
        return :(_rc_pull_j_vec_i64($key_str))
    else
        error("RecollectTherapyExt: unsupported JSONValue struct field type $(FT) for field `$(key_str)`")
    end
end

function _pull_field_expr(FT, col_expr, row_sym)
    if FT isa Union && Nothing <: FT
        inner = FT.a === Nothing ? FT.b : FT.a
        inner_expr = _pull_field_expr(inner, col_expr, row_sym)
        return :(_rc_is_null($col_expr, $row_sym) != Int32(0) ? nothing : $inner_expr)
    elseif FT === String
        return :(_WT.from_js_string(_rc_str($col_expr, $row_sym)))
    elseif FT <: Recollect.Id
        return :($FT(_WT.from_js_string(_rc_str($col_expr, $row_sym))))
    elseif FT === Recollect.EpochMs
        return :($(Recollect.EpochMs)(_rc_i64($col_expr, $row_sym)))
    elseif FT === Bool
        return :(_rc_i32($col_expr, $row_sym) != Int32(0))
    elseif FT === Int64
        return :(_rc_i64($col_expr, $row_sym))
    elseif FT === Int32
        return :(_rc_i32($col_expr, $row_sym))
    elseif FT === Float64
        return :(_rc_f64($col_expr, $row_sym))
    elseif FT <: Enum
        return :($FT(_rc_i32($col_expr, $row_sym)))
    elseif FT === Vector{UInt8}
        return :(_rc_pull_bytes($col_expr, $row_sym))
    elseif FT <: Recollect.JSONValue
        inner = FT.parameters[1]
        if inner === String
            return :($FT(_WT.from_js_string(_rc_json_str($col_expr, $row_sym))))
        elseif isconcretetype(inner) && isstructtype(inner)
            fnames = fieldnames(inner)
            ftypes = fieldtypes(inner)
            fexprs = Expr[_pull_json_field_expr(ftypes[i], String(fnames[i])) for i in eachindex(fnames)]
            return :(begin
                _rc_j_open($col_expr, $row_sym)
                $FT($inner($(fexprs...)))
            end)
        else
            error("RecollectTherapyExt: unsupported JSONValue inner type $(inner) in pull-cursor decoder")
        end
    else
        error("RecollectTherapyExt: unsupported @table field type $(FT) in pull-cursor decoder")
    end
end

function _recollect_phase2_exprs(analysis, sig_idx, _island_mod)
    extra_p2 = Expr[]
    extra_keep = Expr[]
    matched = Tuple{Int, _QueryBinding}[]
    matched_muts = Tuple{Int, Int, _MutationBinding}[]
    lock(_BINDINGS_LOCK) do
        for sig in analysis.signals
            qb = get(_QUERY_BINDINGS, sig.id, nothing)
            if qb !== nothing
                didx = get(sig_idx, qb.data_sig_id, nothing)
                didx !== nothing && push!(matched, (didx, qb))
            end
            mb = get(_MUTATION_BINDINGS, sig.id, nothing)
            if mb !== nothing
                pidx = get(sig_idx, mb.pending_sig_id, nothing)
                eidx = get(sig_idx, mb.err_sig_id, nothing)
                if pidx !== nothing && eidx !== nothing
                    push!(matched_muts, (pidx, eidx, mb))
                end
            end
        end
    end
    isempty(matched) && isempty(matched_muts) && return (extra_p2, extra_keep)

    if !isempty(matched)
        push!(extra_p2, quote
            @noinline _rc_bind_rows(qid_idx::Int32)::Int32 = ccall((:bind_rows, "recollect"), Int32, (Int32,), qid_idx)
            @noinline _rc_page_cursor(qid_idx::Int32)::_WT.WasmExternRef = ccall((:page_cursor, "recollect"), _WT.WasmExternRef, (Int32,), qid_idx)
            @noinline _rc_page_has_more(qid_idx::Int32)::Int32 = ccall((:page_has_more, "recollect"), Int32, (Int32,), qid_idx)
            @noinline _rc_i32(col::Int32, row::Int32)::Int32 = ccall((:i32, "recollect"), Int32, (Int32, Int32), col, row)
            @noinline _rc_i64(col::Int32, row::Int32)::Int64 = ccall((:i64, "recollect"), Int64, (Int32, Int32), col, row)
            @noinline _rc_f64(col::Int32, row::Int32)::Float64 = ccall((:f64, "recollect"), Float64, (Int32, Int32), col, row)
            @noinline _rc_str(col::Int32, row::Int32)::_WT.WasmExternRef = ccall((:str, "recollect"), _WT.WasmExternRef, (Int32, Int32), col, row)
            @noinline _rc_json_str(col::Int32, row::Int32)::_WT.WasmExternRef = ccall((:json_str, "recollect"), _WT.WasmExternRef, (Int32, Int32), col, row)
            @noinline _rc_is_null(col::Int32, row::Int32)::Int32 = ccall((:is_null, "recollect"), Int32, (Int32, Int32), col, row)
            @noinline _rc_bytes_len(col::Int32, row::Int32)::Int32 = ccall((:bytes_len, "recollect"), Int32, (Int32, Int32), col, row)
            @noinline _rc_byte_at(idx::Int32)::Int32 = ccall((:byte_at, "recollect"), Int32, (Int32,), idx)
            @noinline _rc_j_open(col::Int32, row::Int32)::Nothing = ccall((:j_open, "recollect"), Cvoid, (Int32, Int32), col, row)
            @noinline _rc_j_is_null(k::_WT.WasmExternRef)::Int32 = ccall((:j_is_null, "recollect"), Int32, (_WT.WasmExternRef,), k)
            @noinline _rc_j_str(k::_WT.WasmExternRef)::_WT.WasmExternRef = ccall((:j_str, "recollect"), _WT.WasmExternRef, (_WT.WasmExternRef,), k)
            @noinline _rc_j_i32(k::_WT.WasmExternRef)::Int32 = ccall((:j_i32, "recollect"), Int32, (_WT.WasmExternRef,), k)
            @noinline _rc_j_i64(k::_WT.WasmExternRef)::Int64 = ccall((:j_i64, "recollect"), Int64, (_WT.WasmExternRef,), k)
            @noinline _rc_j_f64(k::_WT.WasmExternRef)::Float64 = ccall((:j_f64, "recollect"), Float64, (_WT.WasmExternRef,), k)
            @noinline _rc_j_vec_len(k::_WT.WasmExternRef)::Int32 = ccall((:j_vec_len, "recollect"), Int32, (_WT.WasmExternRef,), k)
            @noinline _rc_j_vec_str(idx::Int32)::_WT.WasmExternRef = ccall((:j_vec_str, "recollect"), _WT.WasmExternRef, (Int32,), idx)
            @noinline _rc_j_vec_i64(idx::Int32)::Int64 = ccall((:j_vec_i64, "recollect"), Int64, (Int32,), idx)

            function _rc_pull_bytes(col::Int32, row::Int32)::Vector{UInt8}
                n = _rc_bytes_len(col, row)
                out = Vector{UInt8}(undef, Int(n))
                i = Int32(0)
                while i < n
                    @inbounds out[Int(i) + 1] = UInt8(_rc_byte_at(i))
                    i += Int32(1)
                end
                return out
            end

            function _rc_pull_j_vec_str(k::String)::Vector{String}
                n = _rc_j_vec_len(_WT.to_js_string(k))
                out = Vector{String}(undef, Int(n))
                i = Int32(0)
                while i < n
                    @inbounds out[Int(i) + 1] = _WT.from_js_string(_rc_j_vec_str(i))
                    i += Int32(1)
                end
                return out
            end

            function _rc_pull_j_vec_i64(k::String)::Vector{Int64}
                n = _rc_j_vec_len(_WT.to_js_string(k))
                out = Vector{Int64}(undef, Int(n))
                i = Int32(0)
                while i < n
                    @inbounds out[Int(i) + 1] = _rc_j_vec_i64(i)
                    i += Int32(1)
                end
                return out
            end
        end)
    end

    for (didx, qb) in matched
        T = qb.row_type
        lidx = get(sig_idx, qb.loading_sig_id, nothing)
        eidx = get(sig_idx, qb.err_sig_id, nothing)
        push_sym = Symbol("_recollect_push_s$(didx)")
        push_name = "_recollect_push_s$(didx)"
        err_sym = Symbol("_recollect_err_s$(didx)")
        err_name = "_recollect_err_s$(didx)"
        data_setter = Symbol("_S$(didx)")

        set_loading_false = lidx === nothing ? :(nothing) : :($(Symbol("_S$(lidx)"))()(false))
        set_err_empty = eidx === nothing ? :(nothing) : :($(Symbol("_S$(eidx)"))()(""))
        set_err_msg = eidx === nothing ? :(nothing) : :($(Symbol("_S$(eidx)"))()(_WT.from_js_string(_Therapy._wasm_dom_take_str())))

        if qb.result_kind === :scalar
            val_expr = _pull_field_expr(T, Int32(0), Int32(0))
            push!(extra_p2, quote
                Base.@ccallable $push_name function $push_sym(qid_idx::Int32)::Nothing
                    @noinline
                    n = _rc_bind_rows(qid_idx)
                    _batch_start()
                    if n > Int32(0)
                        $data_setter()($val_expr)
                    end
                    $set_loading_false
                    $set_err_empty
                    _batch_end()
                    return nothing
                end

                Base.@ccallable $err_name function $err_sym()::Nothing
                    @noinline
                    _batch_start()
                    $set_loading_false
                    $set_err_msg
                    _batch_end()
                    return nothing
                end
            end)
        elseif qb.result_kind === :table
            fnames = fieldnames(T)
            ftypes = fieldtypes(T)
            field_exprs = Expr[_pull_field_expr(ftypes[k], Int32(k - 1), Int32(0)) for k in eachindex(fnames)]
            push!(extra_p2, quote
                Base.@ccallable $push_name function $push_sym(qid_idx::Int32)::Nothing
                    @noinline
                    n = _rc_bind_rows(qid_idx)
                    _batch_start()
                    if n > Int32(0)
                        $data_setter()($T($(field_exprs...)))
                    end
                    $set_loading_false
                    $set_err_empty
                    _batch_end()
                    return nothing
                end

                Base.@ccallable $err_name function $err_sym()::Nothing
                    @noinline
                    _batch_start()
                    $set_loading_false
                    $set_err_msg
                    _batch_end()
                    return nothing
                end
            end)
        else
            # :vector, :opt_table, or :page_result
            fnames = fieldnames(T)
            ftypes = fieldtypes(T)
            field_exprs = Expr[_pull_field_expr(ftypes[k], Int32(k - 1), :_r) for k in eachindex(fnames)]
            cidx = qb.cursor_sig_id != UInt64(0) ? get(sig_idx, qb.cursor_sig_id, nothing) : nothing
            hmidx = qb.has_more_sig_id != UInt64(0) ? get(sig_idx, qb.has_more_sig_id, nothing) : nothing
            set_cursor = cidx === nothing ? :(nothing) : :($(Symbol("_S$(cidx)"))()(_WT.from_js_string(_rc_page_cursor(qid_idx))))
            set_has_more = hmidx === nothing ? :(nothing) : :($(Symbol("_S$(hmidx)"))()(_rc_page_has_more(qid_idx) != Int32(0)))
            push!(extra_p2, quote
                Base.@ccallable $push_name function $push_sym(qid_idx::Int32)::Nothing
                    @noinline
                    n = _rc_bind_rows(qid_idx)
                    rows = Vector{$T}(undef, Int(n))
                    _r = Int32(0)
                    while _r < n
                        @inbounds rows[Int(_r) + 1] = $T($(field_exprs...))
                        _r += Int32(1)
                    end
                    _batch_start()
                    $data_setter()(rows)
                    $set_cursor
                    $set_has_more
                    $set_loading_false
                    $set_err_empty
                    _batch_end()
                    return nothing
                end

                Base.@ccallable $err_name function $err_sym()::Nothing
                    @noinline
                    _batch_start()
                    $set_loading_false
                    $set_err_msg
                    _batch_end()
                    return nothing
                end
            end)
        end
        push!(extra_keep, :($push_sym(Int32(0))))
        push!(extra_keep, :($err_sym()))

        # Emit reactive input reader exports if query has reactive args/kwargs
        for (ri, rspec) in enumerate(qb.reactive_inputs)
            ridx = get(sig_idx, rspec.signal_id, nothing)
            ridx === nothing && continue
            rsym = Symbol("_recollect_rarg_$(didx)_$(ri)")
            rname = "_recollect_rarg_$(didx)_$(ri)"
            sfield = Symbol("s_$(ridx)")
            vt = rspec.val_type
            if vt === String
                push!(extra_p2, quote
                    Base.@ccallable $rname function $rsym()::_WT.WasmExternRef
                        @noinline
                        return _WT.to_js_string(_STATE.$sfield)
                    end
                end)
            elseif vt === Bool
                push!(extra_p2, quote
                    Base.@ccallable $rname function $rsym()::Int32
                        @noinline
                        return _STATE.$sfield ? Int32(1) : Int32(0)
                    end
                end)
            elseif vt === Int32
                push!(extra_p2, quote
                    Base.@ccallable $rname function $rsym()::Int32
                        @noinline
                        return _STATE.$sfield
                    end
                end)
            elseif vt === Float64
                push!(extra_p2, quote
                    Base.@ccallable $rname function $rsym()::Float64
                        @noinline
                        return _STATE.$sfield
                    end
                end)
            else
                push!(extra_p2, quote
                    Base.@ccallable $rname function $rsym()::Int64
                        @noinline
                        return Int64(_STATE.$sfield)
                    end
                end)
            end
            push!(extra_keep, :($rsym()))
        end
    end

    for (pidx, eidx, _mb) in matched_muts
        mp_sym = Symbol("_recollect_mut_state_s$(pidx)")
        mp_name = "_recollect_mut_state_s$(pidx)"
        p_setter = Symbol("_S$(pidx)")
        e_setter = Symbol("_S$(eidx)")
        push!(extra_p2, quote
            Base.@ccallable $mp_name function $mp_sym(pending_flag::Int32)::Nothing
                @noinline
                _batch_start()
                $p_setter()(pending_flag != Int32(0))
                $e_setter()(_WT.from_js_string(_Therapy._wasm_dom_take_str()))
                _batch_end()
                return nothing
            end
        end)
        push!(extra_keep, :($mp_sym(Int32(0))))
    end
    return (extra_p2, extra_keep)
end

function _safe_script_json(val)::String
    s = JSON.json(val)
    s = replace(s, "<" => "\\u003c")
    s = replace(s, ">" => "\\u003e")
    s = replace(s, "&" => "\\u0026")
    s = replace(s, "\u2028" => "\\u2028")
    s = replace(s, "\u2029" => "\\u2029")
    return s
end

function _recollect_hydrate_js(analysis, sig_idx, _component_name)
    lines = String[]
    lock(_BINDINGS_LOCK) do
        has_reactive_query = false
        for sig in analysis.signals
            qb = get(_QUERY_BINDINGS, sig.id, nothing)
            if qb !== nothing
                didx = get(sig_idx, qb.data_sig_id, nothing)
                if didx !== nothing
                    cols_json = qb.result_kind === :scalar ? "[]" : _safe_script_json([String(fn) for fn in fieldnames(qb.row_type)])
                    args_json = _safe_script_json(qb.args)
                    kw_json = _safe_script_json(qb.kwargs)
                    udf_json = _safe_script_json(qb.udf_path)
                    is_page = qb.result_kind === :page_result ? "true" : "false"

                    if isempty(qb.reactive_inputs)
                        push!(lines, "(function(){if(!window.__recollect)return;var sub=window.__recollect.subscribe($(udf_json),$(args_json),$(kw_json),function(){ex._recollect_push_s$(didx)(Number(sub.qid.slice(1))|0);_io.present();},function(code,msg){_io._st.s=String((code||'error')+': '+(msg||''));ex._recollect_err_s$(didx)();_io.present();});window.__recollect.setColumns(sub.qid,$(cols_json),$(is_page));island._therapyUnsubs.push(sub.unsub);})();")
                    else
                        has_reactive_query = true
                        readers = String[]
                        for (ri, rspec) in enumerate(qb.reactive_inputs)
                            ridx = get(sig_idx, rspec.signal_id, nothing)
                            ridx === nothing && continue
                            fn_call = "ex._recollect_rarg_$(didx)_$(ri)()"
                            val_js = rspec.val_type === Bool ? "Boolean($(fn_call))" : (rspec.val_type === Int64 ? "String($(fn_call))" : fn_call)
                            if rspec.is_kwarg
                                push!(readers, "kw[$(_safe_script_json(rspec.kw_name))]=$(val_js);")
                            else
                                push!(readers, "a[$(rspec.pos_idx - 1)]=$(val_js);")
                            end
                        end
                        readers_js = join(readers, "")
                        push!(lines, "(function(){if(!window.__recollect)return;var _a=$(args_json),_kw=$(kw_json),_sub=null,_lastKey='';function _bind(){var a=_a.slice(),kw=Object.assign({},_kw);$(readers_js)var k=JSON.stringify([a,kw]);if(_sub&&k===_lastKey)return;_lastKey=k;if(_sub){_sub.unsub();}_sub=window.__recollect.subscribe($(udf_json),a,kw,function(){ex._recollect_push_s$(didx)(Number(_sub.qid.slice(1))|0);_io.present();},function(code,msg){_io._st.s=String((code||'error')+': '+(msg||''));ex._recollect_err_s$(didx)();_io.present();});window.__recollect.setColumns(_sub.qid,$(cols_json),$(is_page));}_bind();_io._rcRefreshers=_io._rcRefreshers||[];_io._rcRefreshers.push(_bind);island._therapyUnsubs.push(function(){if(_sub)_sub.unsub();});})();")
                    end
                end
            end
            mb = get(_MUTATION_BINDINGS, sig.id, nothing)
            if mb !== nothing
                pidx = get(sig_idx, mb.pending_sig_id, nothing)
                if pidx !== nothing
                    udf_json = _safe_script_json(mb.udf_path)
                    push!(lines, "(function(){if(!_io._rcMutHooks)return;var _u=$(udf_json);var _fn=function(pend,errMsg){_io._st.s=errMsg?String(errMsg):'';ex._recollect_mut_state_s$(pidx)(pend?1:0);_io.present();};_io._rcMutHooks.set(_u,_fn);island._therapyUnsubs.push(function(){_io._rcMutHooks.delete(_u);});})();")
                end
            end
        end
        if has_reactive_query
            pushfirst!(lines, "_io._rcRefresh=function(){if(!_io._rcRefreshers)return;for(var i=0;i<_io._rcRefreshers.length;i++){try{_io._rcRefreshers[i]();}catch(e){}}};")
        end
    end
    return lines
end

"""
    recollect_client_js() -> String

Compact multiplexed WebSocket + Columnar Pull-Cursor browser runtime
persisted on `window.__recollect` across View Transitions:
- Speaks Convex sync grammar (ModifyQuerySet / Transition / Mutation / MutationResponse / Ping / Pong)
- Chunks ModifyQuerySet frames to <= 32 modifications on both live batching and reconnect
- Rejects stale Transition frames (`endVersion < lastSeq`)
- Micro-batches mount subscriptions over 16ms, closes idle sockets after 5 min `hidden` or 30 min inactivity
- Uses jittered exponential reconnect backoff, `online` listener, and 30s heartbeat
- Surfaces `ReloadRequired` (4409) & `ReauthRequired` cleanly
"""
function recollect_client_js()::String
    return raw"""
(function(){
  if (window.__recollect) return;
  var bp = (document.documentElement.getAttribute('data-base-path') || '').replace(/\/+$/, '');
  var ws = null, wsBase = '', nextSubId = 1, nextReqId = 1, lastSeq = 0, lastState = 'disconnected', reconnectDelay = 1000;
  var hiddenTimer = null, idleTimer = null, reconnectTimer = null, pingTimer = null;
  var subs = new Map(), pendingMods = [], batchTimer = null, pendingMuts = new Map();
  var colBuf = new Map(), colSchemas = new Map(), pageMeta = new Map(), frameListeners = [], statusListeners = [];
  function emitFrame(dir, msg) {
    for (var i = 0; i < frameListeners.length; i++) { try { frameListeners[i](dir, msg); } catch {} }
  }
  function emitStatus(state) {
    lastState = state;
    for (var i = 0; i < statusListeners.length; i++) { try { statusListeners[i](state, lastSeq); } catch {} }
  }
  function sendFrame(obj) {
    emitFrame('out', obj);
    ws.send(JSON.stringify(obj));
  }

  function recollectBase() {
    var attr = document.documentElement.getAttribute('data-recollect-base');
    if (attr) {
      var clean = String(attr).replace(/\/+$/, '');
      if (clean.charAt(0) === '/' && clean.charAt(1) !== '/' && clean.indexOf('@') === -1 && clean.indexOf('\\') === -1) {
        return clean;
      }
    }
    return bp + '/_recollect';
  }
  function wsUrl() {
    var proto = location.protocol === 'https:' ? 'wss:' : 'ws:';
    return proto + '//' + location.host + recollectBase() + '/ws';
  }
  function rpcUrl() { return recollectBase() + '/rpc'; }

  function resetIdle() {
    if (idleTimer) clearTimeout(idleTimer);
    idleTimer = setTimeout(function(){ if (ws && ws.readyState === 1) ws.close(1000, 'idle'); }, 30 * 60 * 1000);
  }
  function startHeartbeat(sock) {
    if (pingTimer) clearInterval(pingTimer);
    pingTimer = setInterval(function(){
      if (ws === sock && sock.readyState === 1) {
        try { sock.send('{"type":"Ping"}'); } catch {}
      }
    }, 30000);
  }
  document.addEventListener('visibilitychange', function(){
    if (document.visibilityState === 'hidden') {
      hiddenTimer = setTimeout(function(){ if (ws && ws.readyState === 1) ws.close(1000, 'hidden'); }, 5 * 60 * 1000);
    } else {
      if (hiddenTimer) { clearTimeout(hiddenTimer); hiddenTimer = null; }
      if (subs.size > 0) ensureWs();
    }
  });
  window.addEventListener('online', function(){
    reconnectDelay = 1000;
    if (subs.size > 0 && document.visibilityState !== 'hidden') ensureWs();
  });

  function flushMods() {
    batchTimer = null;
    if (!pendingMods.length || !ws || ws.readyState !== 1) return;
    while (pendingMods.length) {
      var chunk = pendingMods.splice(0, 32);
      sendFrame({ type: 'ModifyQuerySet', modifications: chunk });
    }
  }
  function queueMod(mod) {
    pendingMods.push(mod);
    if (!batchTimer) batchTimer = setTimeout(flushMods, 16);
  }

  function ensureWs() {
    var curBase = recollectBase();
    if (ws && wsBase !== curBase) {
      try { ws.close(1000, 'base_changed'); } catch {}
      ws = null;
    }
    if (ws && (ws.readyState === 0 || ws.readyState === 1)) return;
    if (reconnectTimer) { clearTimeout(reconnectTimer); reconnectTimer = null; }
    wsBase = curBase;
    emitStatus('connecting');
    var sock = new WebSocket(wsUrl());
    ws = sock;
    sock.onopen = function() {
      if (ws !== sock) return;
      reconnectDelay = 1000;
      resetIdle();
      startHeartbeat(sock);
      emitStatus('connected');
      pendingMods.length = 0;
      if (batchTimer) { clearTimeout(batchTimer); batchTimer = null; }
      var mods = [];
      subs.forEach(function(s, qid){ mods.push({ type: 'Add', queryId: qid, udfPath: s.udfPath, args: s.args, kwargs: s.kwargs }); });
      for (var i = 0; i < mods.length; i += 32) {
        var chunk = mods.slice(i, i + 32);
        sendFrame(i === 0
          ? { type: 'ModifyQuerySet', lastSeq: lastSeq, modifications: chunk }
          : { type: 'ModifyQuerySet', modifications: chunk });
      }
    };
    sock.onmessage = function(ev) {
      if (ws !== sock) return;
      resetIdle();
      var msg; try { msg = JSON.parse(ev.data); } catch { return; }
      if (msg.type === 'Pong') return;
      emitFrame('in', msg);
      if (msg.type === 'Transition') {
        if (typeof msg.endVersion === 'number') {
          if (msg.endVersion < lastSeq) return;
          lastSeq = msg.endVersion;
          emitStatus('connected');
        }
        (msg.modifications || []).forEach(function(m) {
          var qid = String(m.queryId);
          var s = subs.get(qid);
          if (!s) return;
          if (m.type === 'QueryUpdated') {
            var schemaMeta = colSchemas.get(qid);
            if (schemaMeta && schemaMeta.isPage && m.value && typeof m.value === 'object' && Array.isArray(m.value.items)) {
              colBuf.set(qid, m.value.items);
              pageMeta.set(qid, { next_cursor: m.value.next_cursor || '', has_more: !!m.value.has_more });
            } else {
              colBuf.set(qid, Array.isArray(m.value) ? m.value : (m.value == null ? [] : [m.value]));
            }
            s.onData(m.value);
          } else if (m.type === 'QueryFailed') {
            s.onError(m.errorCode || 'query_failed', m.errorMessage || '');
          }
        });
      } else if (msg.type === 'MutationResponse') {
        if (typeof msg.ts === 'number') { lastSeq = Math.max(lastSeq, msg.ts); emitStatus('connected'); }
        var p = pendingMuts.get(msg.requestId);
        if (p) {
          pendingMuts.delete(msg.requestId);
          if (msg.success) p.resolve(msg.result);
          else p.reject(new Error((msg.errorCode || 'error') + ': ' + (msg.errorMessage || '')));
        }
      } else if (msg.type === 'ReloadRequired') {
        window.dispatchEvent(new CustomEvent('recollect:reload_required', { detail: msg }));
      } else if (msg.type === 'ReauthRequired') {
        window.dispatchEvent(new CustomEvent('recollect:reauth_required', { detail: msg }));
      }
    };
    sock.onclose = function(e) {
      if (ws !== sock) return;
      ws = null;
      if (pingTimer) { clearInterval(pingTimer); pingTimer = null; }
      pendingMuts.forEach(function(p) { try { p.reject(new Error('connection_closed: WebSocket closed (' + e.code + ')')); } catch {} });
      pendingMuts.clear();
      emitStatus('disconnected');
      if (e.code === 4409) window.dispatchEvent(new CustomEvent('recollect:reload_required'));
      if (e.code !== 1000 && e.code !== 4001 && e.code !== 4409 && e.code !== 4410 && subs.size > 0 && document.visibilityState !== 'hidden') {
        var base = reconnectDelay;
        reconnectDelay = Math.min(30000, reconnectDelay * 2);
        var wait = Math.floor(base * (0.5 + Math.random() * 0.5));
        reconnectTimer = setTimeout(ensureWs, wait);
      }
    };
  }

  function subscribe(udfPath, args, kwargs, onData, onError) {
    var qid = 'q' + (nextSubId++);
    subs.set(qid, { udfPath: udfPath, args: args || [], kwargs: kwargs || {}, onData: onData, onError: onError || function(){} });
    ensureWs();
    if (ws && ws.readyState === 1) queueMod({ type: 'Add', queryId: qid, udfPath: udfPath, args: args || [], kwargs: kwargs || {} });
    return {
      qid: qid,
      unsub: function() {
        subs.delete(qid);
        colBuf.delete(qid);
        colSchemas.delete(qid);
        pageMeta.delete(qid);
        if (ws && ws.readyState === 1) queueMod({ type: 'Remove', queryId: qid });
      }
    };
  }

  function mutate(udfPath, args, kwargs) {
    if (ws && ws.readyState === 1) {
      var rid = nextReqId++;
      return new Promise(function(resolve, reject){
        pendingMuts.set(rid, { resolve: resolve, reject: reject });
        sendFrame({ type: 'Mutation', requestId: rid, udfPath: udfPath, args: args || [], kwargs: kwargs || {} });
      });
    }
    return fetch(rpcUrl(), {
      method: 'POST',
      credentials: 'same-origin',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ kind: 'mutation', udfPath: udfPath, args: args || [], kwargs: kwargs || {} })
    }).then(function(r){ return r.json(); }).then(function(j){
      if (!j.ok) throw new Error((j.errorCode || 'error') + ': ' + (j.errorMessage || ''));
      return j.result;
    });
  }

  window.__recollect = {
    subscribe: subscribe,
    mutate: mutate,
    setColumns: function(qid, cols, isPage) { colSchemas.set(String(qid), { cols: Array.isArray(cols) ? cols : [], isPage: !!isPage }); },
    onFrame: function(cb) {
      frameListeners.push(cb);
      return function() { var i = frameListeners.indexOf(cb); if (i >= 0) frameListeners.splice(i, 1); };
    },
    onStatus: function(cb) {
      statusListeners.push(cb);
      try { cb(lastState, lastSeq); } catch {}
      return function() { var i = statusListeners.indexOf(cb); if (i >= 0) statusListeners.splice(i, 1); };
    },
    recollectBase: recollectBase,
    _buf: colBuf
  };
  window.__tw_ext = window.__tw_ext || {};
  window.__tw_ext.Recollect = function(_el, _io) {
    var curQid = '';
    var curRows = [];
    var curCols = null;
    var curBytes = null;
    var curJson = null;
    var curJVec = [];
    var argBuf = [];
    var kwBuf = {};
    var mutBytes = [];
    var curKwBytesKey = '';
    var mutObj = {};
    var mutVecStr = [];
    var mutHooks = new Map();
    _io._rcMutHooks = mutHooks;
    function colVal(col, row) {
      var r = curRows[row];
      if (r === undefined || r === null) return undefined;
      if (typeof r !== 'object') return r;
      var k = (curCols && curCols[col] != null) ? curCols[col] : Object.keys(r)[col];
      return r[k];
    }
    return {
      recollect: {
        bind_rows: function(qidIdx) {
          curQid = 'q' + qidIdx;
          curRows = colBuf.get(curQid) || [];
          var meta = colSchemas.get(curQid);
          curCols = meta ? meta.cols : null;
          return curRows.length | 0;
        },
        page_cursor: function(qidIdx) { var pm = pageMeta.get('q' + qidIdx); return pm ? String(pm.next_cursor || '') : ''; },
        page_has_more: function(qidIdx) { var pm = pageMeta.get('q' + qidIdx); return (pm && pm.has_more) ? 1 : 0; },
        i32: function(col, row) { var v = colVal(col, row); return (typeof v === 'boolean' ? (v ? 1 : 0) : Number(v || 0)) | 0; },
        i64: function(col, row) { var v = colVal(col, row); return BigInt(v == null ? 0 : v); },
        f64: function(col, row) { var v = colVal(col, row); return Number(v || 0); },
        str: function(col, row) { var v = colVal(col, row); return v == null ? '' : String(v); },
        json_str: function(col, row) { var v = colVal(col, row); return v == null ? '' : (typeof v === 'string' ? v : JSON.stringify(v)); },
        is_null: function(col, row) { var v = colVal(col, row); return (v === null || v === undefined) ? 1 : 0; },
        bytes_len: function(col, row) {
          var v = colVal(col, row);
          if (v == null) { curBytes = null; return 0; }
          if (v instanceof Uint8Array) { curBytes = v; return v.length | 0; }
          var bin = atob(String(v));
          var arr = new Uint8Array(bin.length);
          for (var i = 0; i < bin.length; i++) arr[i] = bin.charCodeAt(i);
          curBytes = arr;
          return arr.length | 0;
        },
        byte_at: function(idx) { return (curBytes && idx >= 0 && idx < curBytes.length) ? (curBytes[idx] | 0) : 0; },
        j_open: function(col, row) {
          var v = colVal(col, row);
          if (typeof v === 'string') { try { curJson = JSON.parse(v); } catch { curJson = null; } }
          else { curJson = (v && typeof v === 'object') ? v : null; }
        },
        j_is_null: function(k) { var v = curJson ? curJson[String(k)] : null; return (v === null || v === undefined) ? 1 : 0; },
        j_str: function(k) { var v = curJson ? curJson[String(k)] : ''; return v == null ? '' : String(v); },
        j_i32: function(k) { var v = curJson ? curJson[String(k)] : 0; return (typeof v === 'boolean' ? (v ? 1 : 0) : Number(v || 0)) | 0; },
        j_i64: function(k) { var v = curJson ? curJson[String(k)] : 0; return BigInt(v == null ? 0 : v); },
        j_f64: function(k) { var v = curJson ? curJson[String(k)] : 0; return Number(v || 0); },
        j_vec_len: function(k) { var v = curJson ? curJson[String(k)] : null; curJVec = Array.isArray(v) ? v : []; return curJVec.length | 0; },
        j_vec_str: function(i) { var v = curJVec[i]; return v == null ? '' : String(v); },
        j_vec_i64: function(i) { var v = curJVec[i]; return BigInt(v == null ? 0 : v); },
        arg_reset: function() { argBuf = []; kwBuf = {}; },
        arg_str: function(s) { argBuf.push(String(s)); },
        arg_i64: function(n) { argBuf.push(String(n)); },
        arg_i32: function(n) { argBuf.push(n | 0); },
        arg_f64: function(n) { argBuf.push(Number(n)); },
        arg_bool: function(n) { argBuf.push(!!n); },
        arg_null: function() { argBuf.push(null); },
        arg_json_str: function(s) { try { argBuf.push(JSON.parse(String(s))); } catch { argBuf.push(String(s)); } },
        arg_bytes_start: function(n) { mutBytes = []; },
        arg_bytes_push: function(b) { mutBytes.push(b & 255); },
        arg_bytes_end: function() {
          var s = ''; for (var i = 0; i < mutBytes.length; i++) s += String.fromCharCode(mutBytes[i]);
          argBuf.push(btoa(s)); mutBytes = [];
        },
        arg_obj_start: function() { mutObj = {}; },
        arg_obj_str: function(k, v) { mutObj[String(k)] = String(v); },
        arg_obj_i64: function(k, v) { mutObj[String(k)] = Number(v); },
        arg_obj_i32: function(k, v) { mutObj[String(k)] = v | 0; },
        arg_obj_f64: function(k, v) { mutObj[String(k)] = Number(v); },
        arg_obj_bool: function(k, v) { mutObj[String(k)] = !!v; },
        arg_obj_null: function(k) { mutObj[String(k)] = null; },
        arg_obj_vec_str_start: function() { mutVecStr = []; },
        arg_obj_vec_str_push: function(s) { mutVecStr.push(String(s)); },
        arg_obj_vec_str_end: function(k) { mutObj[String(k)] = mutVecStr; mutVecStr = []; },
        arg_obj_end: function() { argBuf.push(mutObj); mutObj = {}; },
        kw_str: function(k, s) { kwBuf[String(k)] = String(s); },
        kw_i64: function(k, n) { kwBuf[String(k)] = String(n); },
        kw_i32: function(k, n) { kwBuf[String(k)] = n | 0; },
        kw_f64: function(k, n) { kwBuf[String(k)] = Number(n); },
        kw_bool: function(k, n) { kwBuf[String(k)] = !!n; },
        kw_null: function(k) { kwBuf[String(k)] = null; },
        kw_json_str: function(k, s) { try { kwBuf[String(k)] = JSON.parse(String(s)); } catch { kwBuf[String(k)] = String(s); } },
        kw_bytes_start: function(k, n) { curKwBytesKey = String(k); mutBytes = []; },
        kw_bytes_end: function() {
          var s = ''; for (var i = 0; i < mutBytes.length; i++) s += String.fromCharCode(mutBytes[i]);
          kwBuf[curKwBytesKey] = btoa(s); mutBytes = []; curKwBytesKey = '';
        },
        kw_obj_end: function(k) { kwBuf[String(k)] = mutObj; mutObj = {}; },
        mut_invoke: function(udfPath) {
          var u = String(udfPath);
          var args = argBuf.slice();
          var kwargs = Object.assign({}, kwBuf);
          argBuf = [];
          kwBuf = {};
          var hook = mutHooks.get(u);
          if (hook) { try { hook(true, ''); } catch {} }
          mutate(u, args, kwargs).then(function() {
            var h = mutHooks.get(u);
            if (h) { try { h(false, ''); } catch {} }
          }, function(err) {
            var h = mutHooks.get(u);
            if (h) { try { h(false, (err && err.message) ? err.message : String(err)); } catch {} }
          });
        }
      }
    };
  };
})();
"""
end

function _header_val(req, name::AbstractString)::String
    lname = lowercase(String(name))
    for (k, v) in req.headers
        lowercase(String(k)) == lname && return String(v)
    end
    return ""
end

function _normalize_origin_host(origin::AbstractString)::Union{Nothing, String}
    m = match(r"^https?://([^/]+)$"i, strip(String(origin)))
    m === nothing && return nothing
    return lowercase(m.captures[1])
end

function _is_allowed_origin(
    req;
    allow_empty::Bool = false,
    allowed_origins::AbstractVector{<:AbstractString} = String[],
)::Bool
    origin = strip(_header_val(req, "origin"))
    isempty(origin) && return allow_empty
    norm_origin = lowercase(origin)
    for ao in allowed_origins
        ao_clean = lowercase(rstrip(strip(String(ao)), '/'))
        norm_origin == ao_clean && return true
    end
    origin_host = _normalize_origin_host(origin)
    origin_host === nothing && return false
    host = lowercase(strip(_header_val(req, "host")))
    isempty(host) && return false
    return origin_host == host
end

_is_same_origin(req) = _is_allowed_origin(req; allow_empty = false)

"""
    Recollect.mount!(app::Therapy.App, recollect_app::Recollect.RecollectApp; auth_resolver = req -> nothing, dev_mode = false, ...)

Mount Recollect into a `Therapy.App`:
1. Registers the `"recollect"` `Therapy.HostExtension` (Columnar Pull-Cursor bridge + single `recollect_client_js()` runtime injection)
2. Adds Recollect HTTP middleware (`/_recollect/rpc` with CSRF Origin, Content-Type, and body size guards, and in `dev_mode`: `/_recollect/status`, `/_recollect/schema`, `/_recollect/plan`)
3. Registers `Therapy.websocket("/_recollect/ws", ...)` with per-request `Sec-WebSocket-Key` auth resolution, strict CSWSH Origin enforcement (rejecting empty Origin by default unless `allow_empty_ws_origin = true`), connection/rate caps, and `broker.send_locks` serialization on all sends.
"""
function Recollect.mount!(
    app::Therapy.App,
    recollect_app::Recollect.RecollectApp;
    auth_resolver::Function = (_req) -> nothing,
    dev_mode::Bool = false,
    base_path::AbstractString = "/_recollect",
    allowed_origins::AbstractVector{<:AbstractString} = String[],
    allow_empty_ws_origin::Bool = false,
    max_rpc_body_bytes::Int = recollect_app.max_rpc_body_bytes,
    max_ws_connections::Int = 256,
    max_ws_frames_per_sec::Int = 60,
    max_ws_mutations_per_sec::Int = 4,
    max_ws_frame_bytes::Int = 65536,
    max_subs_per_client::Int = 64,
    max_sub_args_bytes::Int = 4096,
)
    bp = rstrip(String(base_path), '/')
    allowed_vec = String[String(o) for o in allowed_origins]
    if isdefined(Therapy, :register_host_extension!) && isdefined(Therapy, :HostExtension)
        Therapy.register_host_extension!(Therapy.HostExtension(
            name = "Recollect",
            host_modules = ["recollect"],
            runtime_js = recollect_client_js,
            phase2_exprs = _recollect_phase2_exprs,
            hydrate_js = _recollect_hydrate_js,
        ))
    end

    # HTTP middleware for $(bp)/*
    recollect_mw = function (handler)
        return function (req)
            target = String(req.target)
            path = split(target, "?")[1]
            if path == "$(bp)/rpc" && uppercase(String(req.method)) == "POST"
                ct = lowercase(_header_val(req, "content-type"))
                if !occursin("application/json", ct)
                    return Therapy.json_response(Dict("ok" => false, "errorCode" => "invalid_content_type", "errorMessage" => "Content-Type must be application/json"); status = 415)
                end
                if !_is_allowed_origin(req; allow_empty = true, allowed_origins = allowed_vec)
                    return Therapy.json_response(Dict("ok" => false, "errorCode" => "forbidden_origin", "errorMessage" => "Cross-origin RPC rejected"); status = 403)
                end
                if max_rpc_body_bytes > 0 && hasproperty(req, :body) && sizeof(req.body) > max_rpc_body_bytes
                    return Therapy.json_response(Dict("ok" => false, "errorCode" => "payload_too_large", "errorMessage" => "RPC request body exceeds $(max_rpc_body_bytes) bytes"); status = 413)
                end
                auth = auth_resolver(req)
                body = Therapy.json_body(req)
                body === nothing && return Therapy.json_response(Dict("ok" => false, "errorCode" => "empty_body"); status = 400)
                st, payload = Recollect.handle_rpc_request(recollect_app, body; auth = auth, dev_mode = dev_mode)
                return Therapy.json_response(payload; status = st, headers = ["Cache-Control" => "private, no-store"])
            elseif path == "$(bp)/status" && uppercase(String(req.method)) == "GET"
                full = Recollect.status_payload(recollect_app)
                if dev_mode
                    return Therapy.json_response(full; headers = ["Cache-Control" => "no-store"])
                end
                minimal = Dict{String, Any}(
                    "ok" => true,
                    "engine" => Base.get(full, "engine", "Recollect.jl SQLite"),
                    "commit_version" => Base.get(full, "commit_version", 0),
                )
                return Therapy.json_response(minimal; headers = ["Cache-Control" => "no-store"])
            elseif dev_mode && path == "$(bp)/schema" && uppercase(String(req.method)) == "GET"
                sd = Recollect.schema_to_dict(recollect_app.schema)
                mp = Recollect.plan(recollect_app.schema)
                sd["sqlite_ddl"] = Recollect.compile_migration_sql(mp, :sqlite)
                sd["postgres_ddl"] = Recollect.compile_migration_sql(mp, :postgres)
                return Therapy.json_response(sd; headers = ["Cache-Control" => "no-store"])
            elseif dev_mode && path == "$(bp)/plan" && uppercase(String(req.method)) == "GET"
                mp = Recollect.plan(recollect_app.schema)
                return Therapy.json_response(Dict(
                    "safety" => String(mp.safety),
                    "from_sha256" => mp.from_sha256,
                    "to_sha256" => mp.to_sha256,
                    "ops" => [Dict("kind" => String(o.kind), "safety" => String(o.safety), "table" => o.table, "reason" => o.reason) for o in mp.ops],
                    "warnings" => mp.warnings,
                ); headers = ["Cache-Control" => "no-store"])
            end
            return handler(req)
        end
    end
    pushfirst!(app.middleware, recollect_mw)

    # Per-request WebSocket auth keyed by Sec-WebSocket-Key (zero shared-slot race)
    # + strict CSWSH Origin enforcement before upgrade.
    ws_auth_lock = ReentrantLock()
    ws_auth_by_key = Dict{String, Any}()
    ws_auth_mw = function (next)
        return function (req)
            if !_is_allowed_origin(req; allow_empty = allow_empty_ws_origin, allowed_origins = allowed_vec)
                return Therapy.HTTP.Response(403, ["Content-Type" => "text/plain"], "Forbidden WebSocket origin")
            end
            active_ws = lock(recollect_app.broker.lock) do
                length(recollect_app.broker.senders)
            end
            if max_ws_connections > 0 && active_ws >= max_ws_connections
                return Therapy.HTTP.Response(429, ["Content-Type" => "text/plain"], "Too many active WebSocket connections")
            end
            ws_key = _header_val(req, "sec-websocket-key")
            auth_val = auth_resolver(req)
            if !isempty(ws_key)
                lock(ws_auth_lock) do
                    ws_auth_by_key[ws_key] = auth_val
                end
            end
            try
                return next(req)
            finally
                if !isempty(ws_key)
                    lock(ws_auth_lock) do
                        delete!(ws_auth_by_key, ws_key)
                    end
                end
            end
        end
    end
    Therapy.websocket("$(bp)/ws"; middleware = Function[ws_auth_mw]) do ws
        ws_auth = nothing
        if hasproperty(ws, :request) && ws.request !== nothing
            ws_key = _header_val(ws.request, "sec-websocket-key")
            if !isempty(ws_key)
                ws_auth = lock(ws_auth_lock) do
                    pop!(ws_auth_by_key, ws_key, nothing)
                end
            else
                ws_auth = auth_resolver(ws.request)
            end
        end
        cid = string(UUIDs.uuid4())
        Recollect.register_client!(recollect_app.broker, cid, frame -> begin
            try Therapy.HTTP.WebSockets.send(ws, frame) catch end
            nothing
        end; auth = ws_auth)
        win_start = time()
        win_count = 0
        mut_win_start = time()
        mut_win_count = 0
        try
            for raw in ws
                now_t = time()
                if now_t - win_start >= 1.0
                    win_start = now_t
                    win_count = 0
                end
                win_count += 1
                if max_ws_frames_per_sec > 0 && win_count > max_ws_frames_per_sec
                    Recollect.send_to_client!(recollect_app.broker, cid, JSON.json(Dict("type" => "Error", "errorCode" => "rate_limited", "errorMessage" => "WebSocket frame rate limit exceeded")))
                    continue
                end
                s = String(raw)
                if max_ws_frame_bytes > 0 && ncodeunits(s) > max_ws_frame_bytes
                    Recollect.send_to_client!(recollect_app.broker, cid, JSON.json(Dict("type" => "Error", "errorCode" => "frame_too_large", "errorMessage" => "WebSocket frame exceeds $(max_ws_frame_bytes) byte limit")))
                    continue
                end
                msg = try
                    JSON.parse(s)
                catch
                    Recollect.send_to_client!(recollect_app.broker, cid, JSON.json(Dict("type" => "Error", "errorCode" => "invalid_json", "errorMessage" => "Malformed JSON frame")))
                    continue
                end
                if !(msg isa AbstractDict)
                    Recollect.send_to_client!(recollect_app.broker, cid, JSON.json(Dict("type" => "Error", "errorCode" => "invalid_frame", "errorMessage" => "Frame must be a JSON object")))
                    continue
                end
                if String(Base.get(msg, "type", "")) == "Mutation" && max_ws_mutations_per_sec > 0
                    if now_t - mut_win_start >= 1.0
                        mut_win_start = now_t
                        mut_win_count = 0
                    end
                    mut_win_count += 1
                    if mut_win_count > max_ws_mutations_per_sec
                        Recollect.send_to_client!(recollect_app.broker, cid, JSON.json(Dict(
                            "type" => "MutationResponse",
                            "requestId" => Base.get(msg, "requestId", ""),
                            "success" => false,
                            "errorCode" => "rate_limited",
                            "errorMessage" => "WebSocket mutation rate limit exceeded",
                        )))
                        continue
                    end
                end
                resp = Recollect.handle_sync_message!(
                    recollect_app.broker,
                    cid,
                    msg;
                    auth = ws_auth,
                    dev_mode = dev_mode,
                    max_subs_per_client = max_subs_per_client,
                    max_sub_args_bytes = max_sub_args_bytes,
                    max_row_bytes = recollect_app.max_row_bytes,
                )
                Recollect.send_to_client!(recollect_app.broker, cid, JSON.json(resp))
            end
        catch
        finally
            Recollect.unregister_client!(recollect_app.broker, cid)
        end
    end
    return recollect_app
end

function _prepare_query_inputs(args::Tuple, kwargs)
    static_args = Vector{Any}(undef, length(args))
    static_kwargs = Dict{String, Any}()
    reactive = _ReactiveInputSpec[]

    for (i, a) in enumerate(args)
        if a isa Therapy.SignalGetter
            push!(reactive, _ReactiveInputSpec(false, i, "", a.signal.id, typeof(a.signal.value)))
            static_args[i] = _wire_arg_val(a.signal.value)
            let g = a
                Therapy.create_effect(() -> begin
                    _ = g()
                    Therapy.js("if(_io._rcRefresh)_io._rcRefresh();")
                    return nothing
                end)
            end
        else
            static_args[i] = _wire_arg_val(a)
        end
    end
    for (k, v) in pairs(kwargs)
        kstr = String(k)
        if v isa Therapy.SignalGetter
            push!(reactive, _ReactiveInputSpec(true, 0, kstr, v.signal.id, typeof(v.signal.value)))
            static_kwargs[kstr] = _wire_arg_val(v.signal.value)
            let g = v
                Therapy.create_effect(() -> begin
                    _ = g()
                    Therapy.js("if(_io._rcRefresh)_io._rcRefresh();")
                    return nothing
                end)
            end
        else
            static_kwargs[kstr] = _wire_arg_val(v)
        end
    end
    return static_args, static_kwargs, reactive
end

"""
    use_query(::Type{Vector{T}}, fn, args...; kwargs...) -> (data_sig, loading_sig, err_sig)
    use_query(::Type{PageResult{T}}, fn, args...; kwargs...) -> (items_sig, cursor_sig, has_more_sig, loading_sig, err_sig)
    use_query(::Type{T}, fn, args...; default = ..., kwargs...) -> (data_sig, loading_sig, err_sig)

Inside a `Therapy.@island`: creates concrete Therapy signals plus separate `loading::Signal{Bool}`
and `err::Signal{String}` signals so `WasmTarget.TrimVerifier` stays 100% concrete and static
`Therapy.build` never touches the database. Supports positional/keyword and reactive `SignalGetter` args.
"""
function Recollect.use_query(::Type{Vector{T}}, fn, args...; kwargs...) where {T}
    data, _set_data = Therapy.create_signal(T[])
    loading, _set_loading = Therapy.create_signal(true)
    err, _set_err = Therapy.create_signal("")
    sargs, skw, reactive = _prepare_query_inputs(args, kwargs)
    _put_query_binding!(data.signal.id, _QueryBinding(
        data.signal.id,
        loading.signal.id,
        err.signal.id,
        UInt64(0),
        UInt64(0),
        :vector,
        T,
        String(nameof(fn)),
        sargs,
        skw,
        reactive,
    ))
    return (data, loading, err)
end

function Recollect.use_query(::Type{Recollect.PageResult{T}}, fn, args...; kwargs...) where {T}
    items, _ = Therapy.create_signal(T[])
    cursor, _ = Therapy.create_signal("")
    has_more, _ = Therapy.create_signal(false)
    loading, _ = Therapy.create_signal(true)
    err, _ = Therapy.create_signal("")
    sargs, skw, reactive = _prepare_query_inputs(args, kwargs)
    _put_query_binding!(items.signal.id, _QueryBinding(
        items.signal.id,
        loading.signal.id,
        err.signal.id,
        cursor.signal.id,
        has_more.signal.id,
        :page_result,
        T,
        String(nameof(fn)),
        sargs,
        skw,
        reactive,
    ))
    return (items, cursor, has_more, loading, err)
end

function _default_scalar_for(::Type{T}) where {T}
    T === String && return ""
    T === Bool && return false
    T === Int32 && return Int32(0)
    T === Int64 && return Int64(0)
    T === Float64 && return 0.0
    T === Recollect.EpochMs && return Recollect.EpochMs(0)
    T <: Recollect.Id && return T("00000000000000000000000000")
    T <: Enum && return first(instances(T))
    return nothing
end

function Recollect.use_query(::Type{T}, fn, args...; default = nothing, kwargs...) where {T}
    if Nothing <: T
        inner = Base.nonnothingtype(T)
        if Recollect._is_recollect_table(inner)
            data, _ = Therapy.create_signal(inner[])
            loading, _ = Therapy.create_signal(true)
            err, _ = Therapy.create_signal("")
            sargs, skw, reactive = _prepare_query_inputs(args, kwargs)
            _put_query_binding!(data.signal.id, _QueryBinding(
                data.signal.id,
                loading.signal.id,
                err.signal.id,
                UInt64(0),
                UInt64(0),
                :opt_table,
                inner,
                String(nameof(fn)),
                sargs,
                skw,
                reactive,
            ))
            return (data, loading, err)
        end
        throw(ArgumentError("Unsupported Union return type $T for Recollect.use_query; use Vector{T} or pass concrete scalar/table with `default`"))
    end
    init_val = default === nothing ? _default_scalar_for(T) : convert(T, default)
    init_val === nothing && throw(ArgumentError("Provide `default` keyword argument for single-row Recollect.use_query($T, ...)"))
    rkind = Recollect._is_recollect_table(T) ? :table : :scalar
    data, _ = Therapy.create_signal(init_val)
    loading, _ = Therapy.create_signal(true)
    err, _ = Therapy.create_signal("")
    sargs, skw, reactive = _prepare_query_inputs(args, kwargs)
    _put_query_binding!(data.signal.id, _QueryBinding(
        data.signal.id,
        loading.signal.id,
        err.signal.id,
        UInt64(0),
        UInt64(0),
        rkind,
        T,
        String(nameof(fn)),
        sargs,
        skw,
        reactive,
    ))
    return (data, loading, err)
end

"""
    use_mutation(fn) -> (handle::MutationHandle, pending_sig, err_sig)

Ported from SolidJS/Leptos `create_action`: returns a zero-state `MutationHandle`
safe under Therapy's `_KFH_CAP_*` closure rebinding plus reactive `pending` & `err` signals.
"""
function Recollect.use_mutation(fn::Function)
    pending, _set_pending = Therapy.create_signal(false)
    err, _set_err = Therapy.create_signal("")
    udf = String(nameof(fn))
    _put_mutation_binding!(pending.signal.id, _MutationBinding(
        pending.signal.id,
        err.signal.id,
        udf,
    ))
    return (MutationHandle{typeof(fn)}(udf), pending, err)
end

end # module RecollectTherapyExt
