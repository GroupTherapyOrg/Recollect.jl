# Database.jl — Convex-style 6-primitive typed ctx.db API + OCC ReadSet/WriteSet
#
# Index-by-construction: every range/list query MUST name `:pk` or a declared `@index`
# / `@unique` on the `@table` struct, making unindexed full-table scans impossible.

abstract type AbstractRecollectBackend end

"""A single point read or index range read recorded during query/mutation execution."""
struct ReadEntry
    table::String
    index::String          # "pk" or index name
    eq_values::Vector{Any} # prefix equality bindings
    range_lo::Any
    range_hi::Any
    after_tuple::Union{Nothing, Vector{Any}}
    before_tuple::Union{Nothing, Vector{Any}}
    order::Symbol
end

function ReadEntry(
    table::String,
    index::String,
    eq_values::Vector{Any},
    range_lo,
    range_hi,
)
    return ReadEntry(table, index, eq_values, range_lo, range_hi, nothing, nothing, :asc)
end

"""A single buffered mutation operation validated and committed atomically under OCC."""
struct WriteOp
    kind::Symbol           # :insert | :patch | :replace | :delete
    table::String
    id::String
    data::Dict{String, Any}
end

"""A committed invalidation record capturing pre-image ∪ post-image keys."""
struct ChangeRecord
    seq::Int64
    table::String
    id::String
    pre_row::Union{Nothing, Dict{String, Any}}
    post_row::Union{Nothing, Dict{String, Any}}
end

mutable struct ReadSet
    entries::Vector{ReadEntry}
    ReadSet() = new(ReadEntry[])
end

mutable struct WriteSet
    ops::Vector{WriteOp}
    WriteSet() = new(WriteOp[])
end

struct OccConflictError <: Exception
    snapshot_ver::Int64
    latest_ver::Int64
end

"""Read-only reactive query context."""
mutable struct QueryCtx{B <: AbstractRecollectBackend}
    backend::B
    schema::Schema
    auth::Union{Nothing, AuthContext}
    snapshot_ver::Int64
    now_ms::EpochMs
    read_set::ReadSet
    rows_read::Int
    max_rows_read::Int
end

"""Atomic transactional mutation context (pure of external I/O so OCC retries are safe)."""
mutable struct MutationCtx{B <: AbstractRecollectBackend}
    backend::B
    schema::Schema
    auth::Union{Nothing, AuthContext}
    snapshot_ver::Int64
    now_ms::EpochMs
    read_set::ReadSet
    write_set::WriteSet
    pending_rows::Dict{Tuple{String, String}, Union{Nothing, Dict{String, Any}}}
    rows_read::Int
    max_rows_read::Int
    max_writes::Int
    max_row_bytes::Int
end

function MutationCtx(
    backend::B,
    schema::Schema,
    auth::Union{Nothing, AuthContext},
    snapshot_ver::Int64,
    now_ms::EpochMs,
    read_set::ReadSet,
    write_set::WriteSet,
    pending_rows::Dict{Tuple{String, String}, Union{Nothing, Dict{String, Any}}},
    rows_read::Int,
    max_rows_read::Int,
    max_writes::Int,
) where {B <: AbstractRecollectBackend}
    return MutationCtx{B}(backend, schema, auth, snapshot_ver, now_ms, read_set, write_set, pending_rows, rows_read, max_rows_read, max_writes, 32 * 1024)
end

"""Unconstrained external side-effect context (cannot mutate DB directly; calls @query/@mutation)."""
struct ActionCtx{B <: AbstractRecollectBackend}
    backend::B
    schema::Schema
    auth::Union{Nothing, AuthContext}
    registry::Any
    broker::Any
end

function ActionCtx(
    backend::B,
    schema::Schema,
    auth::Union{Nothing, AuthContext},
    registry::Any,
) where {B <: AbstractRecollectBackend}
    return ActionCtx{B}(backend, schema, auth, registry, nothing)
end

const AnyDbCtx = Union{QueryCtx, MutationCtx}

"""Enforce an authorization or business invariant inside a query or mutation."""
@inline function require(cond::Bool, code::Symbol = :forbidden, msg::AbstractString = string(code))::Nothing
    cond || throw(RecollectError(code, msg))
    return nothing
end

"""Validate user input inside a query or mutation (returns HTTP 400 by default)."""
@inline function validate(cond::Bool, code::Symbol = :invalid_input, msg::AbstractString = string(code))::Nothing
    cond || throw(RecollectError(code, msg; status = 400))
    return nothing
end

"""Return authenticated `AuthContext` or throw `RecollectError(:unauthenticated, ..., 401)`."""
@inline function require_auth(ctx::Union{QueryCtx, MutationCtx, ActionCtx})::AuthContext
    ctx.auth === nothing && throw(RecollectError(:unauthenticated, "Authentication required"; status = 401))
    is_auth_expired(ctx.auth) && throw(RecollectError(:auth_expired, "Authentication token expired"; status = 401))
    return ctx.auth
end

function _find_index(td::TableDef, index_name::Symbol)::Union{Nothing, IndexDef}
    index_name === :pk && return IndexDef(:pk, [:id], true)
    for ix in td.indexes
        ix.name === index_name && return ix
    end
    return nothing
end

function _validate_index_query(td::TableDef, index_name::Symbol, eq::Tuple, range_bounds)
    ix = _find_index(td, index_name)
    ix === nothing && throw(RecollectError(
        :missing_index,
        "Table `$(td.name)` has no index `:$index_name`. Add `@index $index_name (...)` to `@table $(nameof(td.type))`.",
    ))
    neq = length(eq)
    if neq > length(ix.columns)
        throw(RecollectError(:invalid_index_prefix, "Index `:$index_name` on `$(td.name)` has $(length(ix.columns)) columns, got $neq equality bindings"))
    end
    if range_bounds !== nothing && neq >= length(ix.columns)
        throw(RecollectError(:invalid_index_range, "Index `:$index_name` on `$(td.name)` has no remaining column for range bounds after $neq equality bindings"))
    end
    return ix
end

# ── 6-Primitive Typed ctx.db API ─────────────────────────────────────────────

"""Fetch a single row by primary key `Id{T}`, or `nothing` if absent."""
function Base.get(ctx::AnyDbCtx, ::Type{T}, id::Id{T})::Union{Nothing, T} where {T}
    td = ctx.schema[T]
    push!(ctx.read_set.entries, ReadEntry(td.name, "pk", Any[id.val], nothing, nothing))
    if ctx isa MutationCtx
        k = (td.name, id.val)
        if haskey(ctx.pending_rows, k)
            raw = ctx.pending_rows[k]
            return raw === nothing ? nothing : lift_row(T, raw)
        end
    end
    raw = backend_get(ctx.backend, td, id.val)
    ctx.rows_read += 1
    ctx.rows_read > ctx.max_rows_read && throw(RecollectError(:query_too_expensive, "Exceeded max rows_read ($(ctx.max_rows_read))"; status = 422))
    return raw === nothing ? nothing : lift_row(T, raw)
end

"""Fetch a single row by primary key `Id{T}` or throw `RecollectError(:not_found, ..., 404)`."""
function Base.get!(ctx::AnyDbCtx, ::Type{T}, id::Id{T})::T where {T}
    row = Base.get(ctx, T, id)
    row === nothing && throw(RecollectError(:not_found, "$(nameof(T)) $(id.val) not found"; status = 404))
    return row
end

function _merge_pending_rows(
    raw_rows::Vector{Dict{String, Any}},
    ctx::MutationCtx,
    td::TableDef,
    ix::IndexDef,
    entry::ReadEntry,
    order::Symbol,
    limit::Int,
)::Vector{Dict{String, Any}}
    has_table_pending = any(k -> k[1] == td.name, keys(ctx.pending_rows))
    has_table_pending || return (length(raw_rows) > limit ? raw_rows[1:limit] : raw_rows)
    merged = Dict{String, Dict{String, Any}}()
    for r in raw_rows
        rid = String(Base.get(r, "id", ""))
        merged[rid] = r
    end
    for ((tname, rid), prow) in ctx.pending_rows
        tname == td.name || continue
        if prow === nothing
            delete!(merged, rid)
        elseif _row_matches_read_entry(prow, td, entry)
            merged[rid] = prow
        else
            delete!(merged, rid)
        end
    end
    out = collect(values(merged))
    sort!(out; lt = (a, b) -> _row_sort_lt(a, b, td, ix, order))
    return length(out) > limit ? out[1:limit] : out
end

function _saturated_before_tuple(
    raw_rows::Vector{Dict{String, Any}},
    td::TableDef,
    ix::IndexDef,
    neq::Int,
    limit::Int,
)::Union{Nothing, Vector{Any}}
    length(raw_rows) == limit || return nothing
    isempty(raw_rows) && return nothing
    last_row = raw_rows[end]
    rem_cols = ix.columns[(neq + 1):end]
    tup = Vector{Any}(undef, length(rem_cols) + 1)
    for (i, c) in enumerate(rem_cols)
        tup[i] = Base.get(last_row, String(c), nothing)
    end
    tup[end] = String(Base.get(last_row, "id", ""))
    return tup
end

"""
    query(ctx, Table, index_name; eq=(), range=nothing, order=:asc, limit=100) -> Vector{Table}

Index-by-construction typed range query. Every query names `:pk` or a declared
`@index`/`@unique`, records its exact read-set interval for OCC & reactivity,
and enforces the hard `limit <= 1000` ceiling.
"""
function query(
    ctx::AnyDbCtx,
    ::Type{T},
    index_name::Symbol = :pk;
    eq::Tuple = (),
    range::Union{Nothing, Tuple{Any, Any}} = nothing,
    order::Symbol = :asc,
    limit::Int = 100,
)::Vector{T} where {T}
    (order === :asc || order === :desc) || throw(RecollectError(:invalid_order, "order must be :asc or :desc"))
    (1 <= limit <= 1000) || throw(RecollectError(:invalid_limit, "limit must be between 1 and 1000"))
    td = ctx.schema[T]
    ix = _validate_index_query(td, index_name, eq, range)
    dialect = backend_dialect(ctx.backend)
    eq_vals = Any[lower_value(v, dialect) for v in eq]
    rlo = range === nothing ? nothing : lower_value(range[1], dialect)
    rhi = range === nothing ? nothing : lower_value(range[2], dialect)
    base_entry = ReadEntry(td.name, String(ix.name), eq_vals, rlo, rhi, nothing, nothing, order)
    fetch_limit = if ctx isa MutationCtx && !isempty(ctx.pending_rows)
        n_pend = count(k -> k[1] == td.name, keys(ctx.pending_rows))
        min(1000, limit + n_pend)
    else
        limit
    end
    raw_rows = backend_query(ctx.backend, td, ix, eq_vals, rlo, rhi, order, fetch_limit)
    if ctx isa MutationCtx && !isempty(ctx.pending_rows)
        raw_rows = _merge_pending_rows(raw_rows, ctx, td, ix, base_entry, order, limit)
    elseif length(raw_rows) > limit
        raw_rows = raw_rows[1:limit]
    end
    before_tup = _saturated_before_tuple(raw_rows, td, ix, length(eq), limit)
    push!(ctx.read_set.entries, ReadEntry(td.name, String(ix.name), eq_vals, rlo, rhi, nothing, before_tup, order))
    ctx.rows_read += max(1, length(raw_rows))
    ctx.rows_read > ctx.max_rows_read && throw(RecollectError(:query_too_expensive, "Exceeded max rows_read ($(ctx.max_rows_read))"; status = 422))
    out = Vector{T}(undef, length(raw_rows))
    for i in eachindex(raw_rows)
        out[i] = lift_row(T, raw_rows[i])
    end
    return out
end

"""Fetch the first matching row for `index_name` (or `nothing` if empty)."""
function Base.first(
    ctx::AnyDbCtx,
    ::Type{T},
    index_name::Symbol = :pk;
    eq::Tuple = (),
    range::Union{Nothing, Tuple{Any, Any}} = nothing,
    order::Symbol = :asc,
)::Union{Nothing, T} where {T}
    rows = query(ctx, T, index_name; eq = eq, range = range, order = order, limit = 1)
    return isempty(rows) ? nothing : rows[1]
end

"""Return `true` if at least one row matches the index predicate."""
function exists(
    ctx::AnyDbCtx,
    ::Type{T},
    index_name::Symbol = :pk;
    eq::Tuple = (),
    range::Union{Nothing, Tuple{Any, Any}} = nothing,
)::Bool where {T}
    return Base.first(ctx, T, index_name; eq = eq, range = range) !== nothing
end

exists(ctx::AnyDbCtx, ::Type{T}, id::Id{T}) where {T} = Base.get(ctx, T, id) !== nothing

"""Count matching rows on a declared index with exact OCC ReadSet tracking."""
function Base.count(
    ctx::AnyDbCtx,
    ::Type{T},
    index_name::Symbol = :pk;
    eq::Tuple = (),
    range::Union{Nothing, Tuple{Any, Any}} = nothing,
)::Int where {T}
    td = ctx.schema[T]
    ix = _validate_index_query(td, index_name, eq, range)
    dialect = backend_dialect(ctx.backend)
    eq_vals = Any[lower_value(v, dialect) for v in eq]
    rlo = range === nothing ? nothing : lower_value(range[1], dialect)
    rhi = range === nothing ? nothing : lower_value(range[2], dialect)
    entry = ReadEntry(td.name, String(ix.name), eq_vals, rlo, rhi)
    push!(ctx.read_set.entries, entry)
    cnt = backend_count(ctx.backend, td, ix, eq_vals, rlo, rhi)
    if ctx isa MutationCtx && !isempty(ctx.pending_rows)
        for ((tname, rid), prow) in ctx.pending_rows
            tname == td.name || continue
            pre_db = backend_get(ctx.backend, td, rid)
            was_match = pre_db !== nothing && _row_matches_read_entry(pre_db, td, entry)
            now_match = prow !== nothing && _row_matches_read_entry(prow, td, entry)
            if !was_match && now_match
                cnt += 1
            elseif was_match && !now_match
                cnt -= 1
            end
        end
    end
    ctx.rows_read += 1
    ctx.rows_read > ctx.max_rows_read && throw(RecollectError(:query_too_expensive, "Exceeded max rows_read ($(ctx.max_rows_read))"; status = 422))
    return max(0, cnt)
end

"""Batch-fetch rows by primary key vector, preserving input order (with `nothing` for missing IDs)."""
function get_many(ctx::AnyDbCtx, ::Type{T}, ids::AbstractVector{Id{T}})::Vector{Union{Nothing, T}} where {T}
    isempty(ids) && return Union{Nothing, T}[]
    td = ctx.schema[T]
    need_db = String[]
    seen = Set{String}()
    for id in ids
        push!(ctx.read_set.entries, ReadEntry(td.name, "pk", Any[id.val], nothing, nothing))
        if ctx isa MutationCtx && haskey(ctx.pending_rows, (td.name, id.val))
            continue
        end
        if !(id.val in seen)
            push!(seen, id.val)
            push!(need_db, id.val)
        end
    end
    db_map = isempty(need_db) ? Dict{String, Dict{String, Any}}() : backend_get_many(ctx.backend, td, need_db)
    ctx.rows_read += length(need_db)
    ctx.rows_read > ctx.max_rows_read && throw(RecollectError(:query_too_expensive, "Exceeded max rows_read ($(ctx.max_rows_read))"; status = 422))
    out = Vector{Union{Nothing, T}}(undef, length(ids))
    for i in eachindex(ids)
        idv = ids[i].val
        raw = if ctx isa MutationCtx && haskey(ctx.pending_rows, (td.name, idv))
            ctx.pending_rows[(td.name, idv)]
        else
            Base.get(db_map, idv, nothing)
        end
        out[i] = raw === nothing ? nothing : lift_row(T, raw)
    end
    return out
end

struct PageResult{T}
    items::Vector{T}
    next_cursor::Union{Nothing, String}
    has_more::Bool
end

"""
    paginate(ctx, Table, index_name; eq=(), cursor=nothing, order=:asc, limit=50) -> PageResult{Table}

Strict SQL tuple keyset cursor pagination (`(col..., id)`) over any declared index.
Uses explicit `NULLS FIRST` (`:asc`) / `NULLS LAST` (`:desc`) parity across backends.
"""
function paginate(
    ctx::AnyDbCtx,
    ::Type{T},
    index_name::Symbol = :pk;
    eq::Tuple = (),
    cursor::Union{Nothing, AbstractString} = nothing,
    order::Symbol = :asc,
    limit::Int = 50,
)::PageResult{T} where {T}
    (order === :asc || order === :desc) || throw(RecollectError(:invalid_order, "order must be :asc or :desc"))
    (1 <= limit <= 500) || throw(RecollectError(:invalid_limit, "paginate limit must be between 1 and 500"))
    td = ctx.schema[T]
    ix = _validate_index_query(td, index_name, eq, nothing)
    dialect = backend_dialect(ctx.backend)
    eq_vals = Any[lower_value(v, dialect) for v in eq]
    rem_cols = ix.columns[(length(eq) + 1):end]
    col_by_sym = Dict{Symbol, ColumnDef}(c.name => c for c in td.columns)

    after_cols = nothing
    after_id = nothing
    after_tup = nothing
    if cursor !== nothing && !isempty(cursor)
        parsed = try
            raw = String(Base64.base64decode(String(cursor)))
            JSON.parse(raw)
        catch
            throw(RecollectError(:invalid_cursor, "Malformed pagination cursor"; status = 400))
        end
        if !(parsed isa AbstractDict) || !haskey(parsed, "id")
            throw(RecollectError(:invalid_cursor, "Invalid pagination cursor payload"; status = 400))
        end
        after_id = String(parsed["id"])
        isempty(after_id) && throw(RecollectError(:invalid_cursor, "Invalid pagination cursor id"; status = 400))
        vals = if haskey(parsed, "vals")
            pv = parsed["vals"]
            pv isa AbstractVector || throw(RecollectError(:invalid_cursor, "Invalid pagination cursor vals"; status = 400))
            length(pv) == length(rem_cols) || throw(RecollectError(:invalid_cursor, "Cursor column count mismatch"; status = 400))
            Any[lower_value(lift_value(col_by_sym[rem_cols[i]].julia_type, pv[i]), dialect) for i in eachindex(rem_cols)]
        elseif isempty(rem_cols)
            Any[]
        elseif haskey(parsed, "v")
            cdef = col_by_sym[rem_cols[1]]
            Any[lower_value(lift_value(cdef.julia_type, parsed["v"]), dialect)]
        else
            throw(RecollectError(:invalid_cursor, "Invalid pagination cursor payload"; status = 400))
        end
        after_cols = vals
        after_tup = Any[vals..., after_id]
    end

    fetch_limit = if ctx isa MutationCtx && !isempty(ctx.pending_rows)
        n_pend = count(k -> k[1] == td.name, keys(ctx.pending_rows))
        limit + 1 + n_pend
    else
        limit + 1
    end
    raw_rows = backend_paginate(ctx.backend, td, ix, eq_vals, after_cols, after_id, order, fetch_limit)
    if ctx isa MutationCtx && !isempty(ctx.pending_rows)
        pag_entry = ReadEntry(td.name, String(ix.name), eq_vals, nothing, nothing, after_tup, nothing, order)
        raw_rows = _merge_pending_rows(raw_rows, ctx, td, ix, pag_entry, order, limit + 1)
    end
    has_more = length(raw_rows) > limit
    page_rows = has_more ? raw_rows[1:limit] : raw_rows
    before_tup = has_more ? _saturated_before_tuple(page_rows, td, ix, length(eq), limit) : nothing
    push!(ctx.read_set.entries, ReadEntry(td.name, String(ix.name), eq_vals, nothing, nothing, after_tup, before_tup, order))
    ctx.rows_read += max(1, length(page_rows))
    ctx.rows_read > ctx.max_rows_read && throw(RecollectError(:query_too_expensive, "Exceeded max rows_read ($(ctx.max_rows_read))"; status = 422))

    items = Vector{T}(undef, length(page_rows))
    for i in eachindex(page_rows)
        items[i] = lift_row(T, page_rows[i])
    end
    next_cur = if has_more && !isempty(items)
        last_item = items[end]
        wire_vals = Any[lower_value(getfield(last_item, c), :wire) for c in rem_cols]
        Base64.base64encode(JSON.json(Dict{String, Any}(
            "v" => isempty(wire_vals) ? last_item.id.val : wire_vals[1],
            "vals" => wire_vals,
            "id" => last_item.id.val,
        )))
    else
        nothing
    end
    return PageResult{T}(items, next_cur, has_more)
end

function _struct_to_storage_dict(td::TableDef, row::T, dialect::Symbol = :sqlite)::Dict{String, Any} where {T}
    d = Dict{String, Any}()
    for col in td.columns
        v = getfield(row, col.name)
        if v isa AbstractFloat
            check_finite(v, col.name)
        end
        d[String(col.name)] = lower_value(v, dialect)
    end
    return d
end

function _estimate_row_bytes(d::AbstractDict)::Int
    sz = 0
    for (_, v) in d
        if v === nothing || v === missing
            continue
        elseif v isa AbstractString
            sz += ncodeunits(v)
        elseif v isa AbstractVector{UInt8}
            sz += length(v)
        else
            sz += 8
        end
    end
    return sz
end

function _check_row_bytes(d::AbstractDict, max_bytes::Int)::Nothing
    max_bytes <= 0 && return nothing
    nb = _estimate_row_bytes(d)
    nb > max_bytes && throw(RecollectError(:row_too_large, "Row payload size ($nb bytes) exceeds limit ($max_bytes bytes)"; status = 413))
    return nothing
end

"""Insert a new typed `@table` record inside a `@mutation`."""
function Base.insert!(ctx::MutationCtx, ::Type{T}; kwargs...)::T where {T}
    length(ctx.write_set.ops) >= ctx.max_writes && throw(RecollectError(:write_limit_exceeded, "Exceeded max writes per mutation ($(ctx.max_writes))"))
    td = ctx.schema[T]
    row = T(; kwargs...)
    d = _struct_to_storage_dict(td, row, backend_dialect(ctx.backend))
    _check_row_bytes(d, ctx.max_row_bytes)
    id_str = String(row.id)
    push!(ctx.write_set.ops, WriteOp(:insert, td.name, id_str, d))
    ctx.pending_rows[(td.name, id_str)] = d
    return row
end

"""Patch selected fields on an existing `@table` record inside a `@mutation`."""
function patch!(ctx::MutationCtx, row::T; kwargs...)::T where {T}
    length(ctx.write_set.ops) >= ctx.max_writes && throw(RecollectError(:write_limit_exceeded, "Exceeded max writes per mutation ($(ctx.max_writes))"))
    td = ctx.schema[T]
    kw = Dict{Symbol, Any}(kwargs)
    isempty(kw) && return row
    haskey(kw, :id) && throw(RecollectError(:immutable_id, "Cannot mutate primary key `id` via patch!"))
    valid_cols = Set{Symbol}(col.name for col in td.columns)
    for k in keys(kw)
        (k in valid_cols) || throw(RecollectError(:unknown_column, "Table `$(td.name)` has no column `$k`"; status = 400))
    end
    dialect = backend_dialect(ctx.backend)
    vals = Any[]
    patch_dict = Dict{String, Any}()
    for col in td.columns
        v = haskey(kw, col.name) ? kw[col.name] : getfield(row, col.name)
        v isa AbstractFloat && check_finite(v, col.name)
        push!(vals, v)
        if haskey(kw, col.name)
            patch_dict[String(col.name)] = lower_value(v, dialect)
        end
    end
    updated = T(vals...)
    full_dict = _struct_to_storage_dict(td, updated, dialect)
    _check_row_bytes(full_dict, ctx.max_row_bytes)
    id_str = String(updated.id)
    push!(ctx.write_set.ops, WriteOp(:patch, td.name, id_str, patch_dict))
    ctx.pending_rows[(td.name, id_str)] = full_dict
    return updated
end

"""Replace an entire `@table` record by `id` inside a `@mutation`."""
function Base.replace!(ctx::MutationCtx, row::T)::T where {T}
    length(ctx.write_set.ops) >= ctx.max_writes && throw(RecollectError(:write_limit_exceeded, "Exceeded max writes per mutation ($(ctx.max_writes))"))
    td = ctx.schema[T]
    d = _struct_to_storage_dict(td, row, backend_dialect(ctx.backend))
    _check_row_bytes(d, ctx.max_row_bytes)
    id_str = String(row.id)
    push!(ctx.write_set.ops, WriteOp(:replace, td.name, id_str, d))
    ctx.pending_rows[(td.name, id_str)] = d
    return row
end
function Base.replace!(::MutationCtx, ::Pair)
    throw(RecollectError(:invalid_row, "replace! expects a @table row struct, not a Pair"))
end

"""Delete a `@table` record by `Id{T}` or struct instance inside a `@mutation`."""
function Base.delete!(ctx::MutationCtx, ::Type{T}, id::Id{T})::Nothing where {T}
    length(ctx.write_set.ops) >= ctx.max_writes && throw(RecollectError(:write_limit_exceeded, "Exceeded max writes per mutation ($(ctx.max_writes))"))
    td = ctx.schema[T]
    push!(ctx.write_set.ops, WriteOp(:delete, td.name, id.val, Dict{String, Any}()))
    ctx.pending_rows[(td.name, id.val)] = nothing
    return nothing
end
Base.delete!(ctx::MutationCtx, row::T) where {T} = Base.delete!(ctx, T, row.id)

# Backend protocol methods implemented by MemoryBackend, RecollectSQLiteExt, RecollectPostgresExt
backend_dialect(::AbstractRecollectBackend)::Symbol = :sqlite
function backend_version(::AbstractRecollectBackend)::Int64
    error("backend_version not implemented")
end
function backend_with_snapshot(f::Function, b::AbstractRecollectBackend)
    return f(backend_version(b))
end
function backend_get(::AbstractRecollectBackend, ::TableDef, ::String)::Union{Nothing, Dict{String, Any}}
    error("backend_get not implemented")
end
function backend_query(
    ::AbstractRecollectBackend,
    ::TableDef,
    ::IndexDef,
    ::Vector{Any},
    ::Any,
    ::Any,
    ::Symbol,
    ::Int,
)::Vector{Dict{String, Any}}
    error("backend_query not implemented")
end
function backend_commit_occ(
    ::AbstractRecollectBackend,
    ::Schema,
    ::Int64,
    ::ReadSet,
    ::WriteSet,
)::Tuple{Int64, Vector{ChangeRecord}}
    error("backend_commit_occ not implemented")
end
function _sql_order_clause(ix::IndexDef, order::Symbol)::String
    dir = order === :desc ? "DESC" : "ASC"
    null_dir = order === :desc ? "NULLS LAST" : "NULLS FIRST"
    cols = String["\"$(String(c))\" $dir $null_dir" for c in ix.columns]
    if !(:id in ix.columns)
        push!(cols, "\"id\" $dir")
    end
    return " ORDER BY " * join(cols, ", ")
end

function _append_keyset_where!(
    where_clauses::Vector{String},
    params::Vector{Any},
    td::TableDef,
    ix::IndexDef,
    eq_vals::Vector{Any},
    after_cols::Union{Nothing, Vector{Any}},
    after_id::Union{Nothing, String},
    order::Symbol,
    placeholder_fn::Function,
)::Nothing
    col_by_sym = Dict{Symbol, ColumnDef}(c.name => c for c in td.columns)
    for (i, v) in enumerate(eq_vals)
        cname = String(ix.columns[i])
        if v === nothing
            push!(where_clauses, "\"$cname\" IS NULL")
        else
            push!(params, v)
            ph = placeholder_fn(col_by_sym[ix.columns[i]], length(params))
            push!(where_clauses, "\"$cname\" = $ph")
        end
    end
    after_id === nothing && return nothing
    rem_cols = ix.columns[(length(eq_vals) + 1):end]
    acols = after_cols === nothing ? Any[] : after_cols
    length(acols) == length(rem_cols) || throw(RecollectError(:invalid_cursor, "Cursor column count mismatch"; status = 400))

    # Build exact lexicographic keyset disjunction over [rem_cols..., :id]
    kcols = Symbol[rem_cols..., :id]
    kvals = Any[acols..., after_id]
    branches = String[]
    for j in eachindex(kcols)
        csym = kcols[j]
        cname = String(csym)
        cdef = col_by_sym[csym]
        v = kvals[j]
        # In DESC NULLS LAST, nothing is strictly after NULL at this column position
        (v === nothing && order === :desc) && continue
        prefix_eq = String[]
        for p in 1:(j - 1)
            psym = kcols[p]
            pname = String(psym)
            pv = kvals[p]
            if pv === nothing
                push!(prefix_eq, "\"$pname\" IS NULL")
            else
                push!(params, pv)
                pph = placeholder_fn(col_by_sym[psym], length(params))
                push!(prefix_eq, "\"$pname\" = $pph")
            end
        end
        strict_sql = if v === nothing
            "\"$cname\" IS NOT NULL"
        else
            push!(params, v)
            ph = placeholder_fn(cdef, length(params))
            if order === :asc
                "\"$cname\" > $ph"
            elseif csym === :id
                "\"$cname\" < $ph"
            else
                "(\"$cname\" < $ph OR \"$cname\" IS NULL)"
            end
        end
        if isempty(prefix_eq)
            push!(branches, strict_sql)
        else
            push!(branches, "(" * join(prefix_eq, " AND ") * " AND " * strict_sql * ")")
        end
    end
    if isempty(branches)
        push!(where_clauses, "1 = 0")
    else
        push!(where_clauses, "(" * join(branches, " OR ") * ")")
    end
    return nothing
end

function backend_changes_since(::AbstractRecollectBackend, ::Int64)::Vector{ChangeRecord}
    error("backend_changes_since not implemented")
end
function backend_paginate(
    b::AbstractRecollectBackend,
    td::TableDef,
    ix::IndexDef,
    eq_vals::Vector{Any},
    after_cols::Union{Nothing, Vector{Any}},
    after_id::Union{Nothing, String},
    order::Symbol,
    limit::Int,
)::Vector{Dict{String, Any}}
    error("backend_paginate not implemented")
end
function backend_count(
    ::AbstractRecollectBackend,
    ::TableDef,
    ::IndexDef,
    ::Vector{Any},
    ::Any,
    ::Any,
)::Int
    error("backend_count not implemented")
end
function backend_get_many(b::AbstractRecollectBackend, td::TableDef, ids::Vector{String})::Dict{String, Dict{String, Any}}
    out = Dict{String, Dict{String, Any}}()
    for id in ids
        r = backend_get(b, td, id)
        r !== nothing && (out[id] = r)
    end
    return out
end
function broadcast_changes! end
