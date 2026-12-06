# MemoryBackend.jl — Pure-Julia ACID + Convex OCC in-memory backend
#
# Zero external driver dependencies: provides exact OCC read-set overlap validation,
# declared-index range queries, unique & foreign-key constraint enforcement,
# and pre∪post changelog tracking for instant local testing and reference checks.

mutable struct MemoryBackend <: AbstractRecollectBackend
    lock::ReentrantLock
    version::Int64
    min_retained_seq::Int64
    changelog_retention::Int
    tables::Dict{String, Dict{String, Dict{String, Any}}}
    changelog::Vector{ChangeRecord}
    schema_snapshot::Union{Nothing, Dict{String, Any}}
    migrations::Vector{Dict{String, Any}}
end

function MemoryBackend(schema::Schema; changelog_retention::Int = 2048)
    tbls = Dict{String, Dict{String, Dict{String, Any}}}()
    for td in schema.tables
        tbls[td.name] = Dict{String, Dict{String, Any}}()
    end
    snap = schema_to_dict(schema)
    mig = Dict{String, Any}(
        "idx" => 1,
        "tag" => "0001_safe_expand",
        "checksum" => schema_sha256(schema),
        "applied_at_ms" => now_utc_ms().ms,
    )
    return MemoryBackend(ReentrantLock(), Int64(0), Int64(0), max(1, changelog_retention), tbls, ChangeRecord[], snap, [mig])
end

backend_version(b::MemoryBackend)::Int64 = lock(b.lock) do
    return b.version
end

function backend_with_snapshot(f::Function, b::MemoryBackend)
    return lock(b.lock) do
        return f(b.version)
    end
end

function backend_get(b::MemoryBackend, td::TableDef, id::String)::Union{Nothing, Dict{String, Any}}
    return lock(b.lock) do
        tbl = Base.get(b.tables, td.name, nothing)
        tbl === nothing && return nothing
        row = Base.get(tbl, id, nothing)
        return row === nothing ? nothing : deepcopy(row)
    end
end

function backend_get_many(b::MemoryBackend, td::TableDef, ids::Vector{String})::Dict{String, Dict{String, Any}}
    return lock(b.lock) do
        out = Dict{String, Dict{String, Any}}()
        tbl = Base.get(b.tables, td.name, nothing)
        tbl === nothing && return out
        for id in ids
            row = Base.get(tbl, id, nothing)
            row !== nothing && (out[id] = deepcopy(row))
        end
        return out
    end
end

function _normalize_for_compare(col::ColumnDef, val)
    (val === nothing || val === missing) && return nothing
    tag = col.type_tag
    if tag == "epoch_ms"
        return lift_value(EpochMs, val).ms
    elseif tag == "bool"
        return lift_value(Bool, val)
    elseif tag == "i32" || tag == "enum"
        return Int32(lift_value(Int32, val))
    elseif tag == "i64"
        return lift_value(Int64, val)
    elseif tag == "f64"
        return Float64(lift_value(Float64, val))
    elseif tag == "bytes"
        return lift_value(Vector{UInt8}, val)
    elseif tag == "json"
        if val isa AbstractString
            return _canonical_json(JSON.parse(val))
        elseif val isa JSON.LazyValue
            return _canonical_json(JSON.parse(val))
        elseif val isa JSON.JSONText
            return _canonical_json(JSON.parse(val.value))
        elseif val isa JSONValue
            return _canonical_json(val.value)
        else
            return _canonical_json(val)
        end
    else
        return String(val)
    end
end

function _normalize_val_generic(val)
    (val === nothing || val === missing) && return nothing
    val isa EpochMs && return val.ms
    val isa Dates.DateTime && return EpochMs(val).ms
    val isa Id && return val.val
    val isa Enum && return Int32(val)
    return val
end

function _compare_sql_val(a, b)::Int
    na = _normalize_val_generic(a)
    nb = _normalize_val_generic(b)
    na === nb && return 0
    na === nothing && return -1
    nb === nothing && return 1
    if na isa Bool && nb isa Bool
        return na == nb ? 0 : (na ? 1 : -1)
    elseif na isa Number && nb isa Number
        return na < nb ? -1 : (na > nb ? 1 : 0)
    elseif na isa AbstractVector{UInt8} && nb isa AbstractVector{UInt8}
        return na < nb ? -1 : (na > nb ? 1 : 0)
    end
    sa, sb = string(na), string(nb)
    return sa < sb ? -1 : (sa > sb ? 1 : 0)
end

function _col_by_name_map(td::TableDef)::Dict{Symbol, ColumnDef}
    return Dict{Symbol, ColumnDef}(c.name => c for c in td.columns)
end

function _row_sort_lt(a::AbstractDict, b::AbstractDict, td::TableDef, ix::IndexDef, order::Symbol)::Bool
    cmap = _col_by_name_map(td)
    for col_sym in ix.columns
        cdef = cmap[col_sym]
        va = _normalize_for_compare(cdef, Base.get(a, String(col_sym), nothing))
        vb = _normalize_for_compare(cdef, Base.get(b, String(col_sym), nothing))
        c = _compare_sql_val(va, vb)
        c != 0 && return order === :asc ? (c < 0) : (c > 0)
    end
    cid = _compare_sql_val(String(Base.get(a, "id", "")), String(Base.get(b, "id", "")))
    return order === :asc ? (cid < 0) : (cid > 0)
end

function _compare_keyset_tuple(
    row::AbstractDict,
    td::TableDef,
    ix::IndexDef,
    neq::Int,
    target_tuple::Vector{Any},
    order::Symbol,
)::Int
    cmap = _col_by_name_map(td)
    rem_cols = ix.columns[(neq + 1):end]
    for (i, col_sym) in enumerate(rem_cols)
        cdef = cmap[col_sym]
        rv = _normalize_for_compare(cdef, Base.get(row, String(col_sym), nothing))
        tv = _normalize_for_compare(cdef, target_tuple[i])
        c = _compare_sql_val(rv, tv)
        if c != 0
            return order === :asc ? c : -c
        end
    end
    rid = String(Base.get(row, "id", ""))
    tid = String(target_tuple[end])
    cid = rid == tid ? 0 : (rid < tid ? -1 : 1)
    return order === :asc ? cid : -cid
end

function _row_matches_read_entry(row::Dict{String, Any}, td::TableDef, entry::ReadEntry)::Bool
    cmap = _col_by_name_map(td)
    if entry.index == "pk"
        idv = _normalize_for_compare(cmap[:id], Base.get(row, "id", nothing))
        if !isempty(entry.eq_values)
            eqv = _normalize_for_compare(cmap[:id], entry.eq_values[1])
            return idv == eqv
        end
        if entry.range_lo !== nothing || entry.range_hi !== nothing
            idv === nothing && return false
            rlo = _normalize_for_compare(cmap[:id], entry.range_lo)
            rhi = _normalize_for_compare(cmap[:id], entry.range_hi)
            if rlo !== nothing && _compare_sql_val(idv, rlo) < 0
                return false
            end
            if rhi !== nothing && _compare_sql_val(idv, rhi) >= 0
                return false
            end
        end
        ix_pk = IndexDef(:pk, [:id], true)
        if entry.after_tuple !== nothing
            _compare_keyset_tuple(row, td, ix_pk, 0, entry.after_tuple, entry.order) > 0 || return false
        end
        if entry.before_tuple !== nothing
            _compare_keyset_tuple(row, td, ix_pk, 0, entry.before_tuple, entry.order) <= 0 || return false
        end
        return true
    end
    ix = _find_index(td, Symbol(entry.index))
    ix === nothing && return true
    for (i, raw_eqv) in enumerate(entry.eq_values)
        col_sym = ix.columns[i]
        cdef = cmap[col_sym]
        rv = _normalize_for_compare(cdef, Base.get(row, String(col_sym), nothing))
        eqv = _normalize_for_compare(cdef, raw_eqv)
        rv == eqv || return false
    end
    if entry.range_lo !== nothing || entry.range_hi !== nothing
        rcol_idx = length(entry.eq_values) + 1
        if rcol_idx <= length(ix.columns)
            col_sym = ix.columns[rcol_idx]
            cdef = cmap[col_sym]
            v = _normalize_for_compare(cdef, Base.get(row, String(col_sym), nothing))
            v === nothing && return false # SQL range comparisons with NULL are always false
            if entry.range_lo !== nothing
                rlo = _normalize_for_compare(cdef, entry.range_lo)
                _compare_sql_val(v, rlo) < 0 && return false
            end
            if entry.range_hi !== nothing
                rhi = _normalize_for_compare(cdef, entry.range_hi)
                _compare_sql_val(v, rhi) >= 0 && return false
            end
        end
    end
    if entry.after_tuple !== nothing
        _compare_keyset_tuple(row, td, ix, length(entry.eq_values), entry.after_tuple, entry.order) > 0 || return false
    end
    if entry.before_tuple !== nothing
        _compare_keyset_tuple(row, td, ix, length(entry.eq_values), entry.before_tuple, entry.order) <= 0 || return false
    end
    return true
end

"""
    change_overlaps_read_set(change::ChangeRecord, schema::Schema, rs::ReadSet) -> Bool

Exact Convex pre-image ∪ post-image interval overlap check!
Returns `true` if EITHER `change.pre_row` OR `change.post_row` intersects any
`ReadEntry` in `rs`, catching predicate transitions (`done: false -> true`),
ownership transfers, inserts, and deletes.
"""
function change_overlaps_read_set(change::ChangeRecord, schema::Schema, rs::ReadSet)::Bool
    td = Base.get(schema.by_name, change.table, nothing)
    for entry in rs.entries
        entry.table == change.table || continue
        td === nothing && return true
        if change.pre_row !== nothing && _row_matches_read_entry(change.pre_row, td, entry)
            return true
        end
        if change.post_row !== nothing && _row_matches_read_entry(change.post_row, td, entry)
            return true
        end
    end
    return false
end

function backend_query(
    b::MemoryBackend,
    td::TableDef,
    ix::IndexDef,
    eq_vals::Vector{Any},
    rlo,
    rhi,
    order::Symbol,
    limit::Int,
)::Vector{Dict{String, Any}}
    entry = ReadEntry(td.name, String(ix.name), eq_vals, rlo, rhi)
    matched = lock(b.lock) do
        tbl = Base.get(b.tables, td.name, nothing)
        tbl === nothing && return Dict{String, Any}[]
        out = Dict{String, Any}[]
        for (_, row) in tbl
            if _row_matches_read_entry(row, td, entry)
                push!(out, deepcopy(row))
            end
        end
        out
    end
    sort!(matched; lt = (a, b) -> _row_sort_lt(a, b, td, ix, order))
    return length(matched) > limit ? matched[1:limit] : matched
end

function backend_paginate(
    b::MemoryBackend,
    td::TableDef,
    ix::IndexDef,
    eq_vals::Vector{Any},
    after_cols::Union{Nothing, Vector{Any}},
    after_id::Union{Nothing, String},
    order::Symbol,
    limit::Int,
)::Vector{Dict{String, Any}}
    after_tup = after_id === nothing ? nothing : Any[(after_cols === nothing ? Any[] : after_cols)..., after_id]
    entry = ReadEntry(td.name, String(ix.name), eq_vals, nothing, nothing, after_tup, nothing, order)
    matched = lock(b.lock) do
        tbl = Base.get(b.tables, td.name, nothing)
        tbl === nothing && return Dict{String, Any}[]
        out = Dict{String, Any}[]
        for (_, row) in tbl
            if _row_matches_read_entry(row, td, entry)
                push!(out, deepcopy(row))
            end
        end
        out
    end
    sort!(matched; lt = (a, b) -> _row_sort_lt(a, b, td, ix, order))
    return length(matched) > limit ? matched[1:limit] : matched
end

function backend_count(
    b::MemoryBackend,
    td::TableDef,
    ix::IndexDef,
    eq_vals::Vector{Any},
    rlo,
    rhi,
)::Int
    entry = ReadEntry(td.name, String(ix.name), eq_vals, rlo, rhi)
    return lock(b.lock) do
        tbl = Base.get(b.tables, td.name, nothing)
        tbl === nothing && return 0
        c = 0
        for (_, row) in tbl
            _row_matches_read_entry(row, td, entry) && (c += 1)
        end
        return c
    end
end

function _check_unique_constraints(td::TableDef, tbl::Dict{String, Dict{String, Any}}, id::String, candidate::Dict{String, Any})
    for ix in td.indexes
        ix.unique || continue
        cand_tuple = Tuple(Base.get(candidate, String(c), nothing) for c in ix.columns)
        any(isnothing, cand_tuple) && continue # SQL standard NULL != NULL in UNIQUE
        for (other_id, other_row) in tbl
            other_id == id && continue
            other_tuple = Tuple(Base.get(other_row, String(c), nothing) for c in ix.columns)
            if other_tuple == cand_tuple
                throw(RecollectError(:unique_violation, "Unique constraint `$(ix.name)` violated on `$(td.name)`"; status = 409))
            end
        end
    end
end

function _check_row_constraints(
    td::TableDef,
    schema::Schema,
    staged::Dict{String, Dict{String, Dict{String, Any}}},
    row::Dict{String, Any},
)
    for col in td.columns
        v = Base.get(row, String(col.name), nothing)
        if !col.nullable && (v === nothing || v === missing)
            throw(RecollectError(:constraint_violation, "NOT NULL constraint failed: $(td.name).$(col.name)"; status = 400))
        end
        if col.fk_table !== nothing && col.name !== :id && v !== nothing && v !== missing
            parent_tbl = Base.get(staged, col.fk_table, nothing)
            if parent_tbl === nothing || !haskey(parent_tbl, String(v))
                throw(RecollectError(:foreign_key_violation, "FOREIGN KEY constraint failed: $(td.name).$(col.name) -> $(col.fk_table).id"; status = 409))
            end
        end
    end
end

function _check_delete_fk_constraints(
    td::TableDef,
    schema::Schema,
    staged::Dict{String, Dict{String, Dict{String, Any}}},
    id::String,
)
    for other_td in schema.tables
        other_tbl = Base.get(staged, other_td.name, nothing)
        other_tbl === nothing && continue
        for col in other_td.columns
            col.fk_table == td.name && col.name !== :id || continue
            for (cid, crow) in other_tbl
                (other_td.name == td.name && cid == id) && continue
                v = Base.get(crow, String(col.name), nothing)
                if v !== nothing && String(v) == id
                    throw(RecollectError(:foreign_key_violation, "FOREIGN KEY constraint failed: $(other_td.name).$(col.name) references $(td.name)($id)"; status = 409))
                end
            end
        end
    end
end

function backend_commit_occ(
    b::MemoryBackend,
    schema::Schema,
    snapshot_ver::Int64,
    read_set::ReadSet,
    write_set::WriteSet,
)::Tuple{Int64, Vector{ChangeRecord}}
    return lock(b.lock) do
        # 1. Convex OCC read-set validation against changelog since snapshot_ver
        if b.version > snapshot_ver && !isempty(read_set.entries)
            # Fail closed if changelog entries after snapshot_ver were evicted
            if snapshot_ver < b.min_retained_seq
                throw(OccConflictError(snapshot_ver, b.version))
            end
            for ch in b.changelog
                ch.seq > snapshot_ver || continue
                if change_overlaps_read_set(ch, schema, read_set)
                    throw(OccConflictError(snapshot_ver, b.version))
                end
            end
        end
        isempty(write_set.ops) && return (b.version, ChangeRecord[])

        # 2. Apply writes atomically against a staged copy so any error rolls back cleanly
        staged = deepcopy(b.tables)
        next_ver = b.version + Int64(1)
        changes = ChangeRecord[]

        for op in write_set.ops
            td = schema[op.table]
            tbl = get!(staged, op.table) do
                Dict{String, Dict{String, Any}}()
            end
            pre = Base.get(tbl, op.id, nothing)
            if op.kind === :insert
                pre !== nothing && throw(RecollectError(:conflict, "Duplicate primary key $(op.id) in $(op.table)"; status = 409))
                row = deepcopy(op.data)
                _check_row_constraints(td, schema, staged, row)
                _check_unique_constraints(td, tbl, op.id, row)
                tbl[op.id] = row
                push!(changes, ChangeRecord(next_ver, op.table, op.id, nothing, deepcopy(row)))
            elseif op.kind === :patch
                pre === nothing && throw(RecollectError(:not_found, "Row $(op.id) not found in $(op.table)"; status = 404))
                row = deepcopy(pre)
                for (k, v) in op.data
                    row[k] = v
                end
                _check_row_constraints(td, schema, staged, row)
                _check_unique_constraints(td, tbl, op.id, row)
                tbl[op.id] = row
                push!(changes, ChangeRecord(next_ver, op.table, op.id, deepcopy(pre), deepcopy(row)))
            elseif op.kind === :replace
                row = deepcopy(op.data)
                _check_row_constraints(td, schema, staged, row)
                _check_unique_constraints(td, tbl, op.id, row)
                tbl[op.id] = row
                push!(changes, ChangeRecord(next_ver, op.table, op.id, pre === nothing ? nothing : deepcopy(pre), deepcopy(row)))
            elseif op.kind === :delete
                if pre !== nothing
                    _check_delete_fk_constraints(td, schema, staged, op.id)
                    delete!(tbl, op.id)
                    push!(changes, ChangeRecord(next_ver, op.table, op.id, deepcopy(pre), nothing))
                end
            end
        end

        b.tables = staged
        b.version = next_ver
        append!(b.changelog, changes)
        # Bound changelog history in memory by whole seq (retain last `changelog_retention` records + watermark)
        if length(b.changelog) > b.changelog_retention
            keep_start = length(b.changelog) - b.changelog_retention + 1
            cutoff_seq = b.changelog[keep_start].seq
            drop_end = 0
            for i in eachindex(b.changelog)
                if b.changelog[i].seq < cutoff_seq
                    drop_end = i
                else
                    break
                end
            end
            if drop_end > 0
                evicted_max = b.changelog[drop_end].seq
                if evicted_max > b.min_retained_seq
                    b.min_retained_seq = evicted_max
                end
                deleteat!(b.changelog, 1:drop_end)
            end
        end
        return (next_ver, changes)
    end
end

function backend_changes_since(b::MemoryBackend, since_ver::Int64)::Vector{ChangeRecord}
    return lock(b.lock) do
        return ChangeRecord[c for c in b.changelog if c.seq > since_ver]
    end
end
