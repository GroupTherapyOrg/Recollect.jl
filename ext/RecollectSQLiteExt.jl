module RecollectSQLiteExt

using Recollect
using SQLite
using JSON
using SHA

mutable struct SQLiteBackend <: Recollect.AbstractRecollectBackend
    db::SQLite.DB
    lock::ReentrantLock
    changelog_retention::Int
end

SQLiteBackend(db::SQLite.DB, lock::ReentrantLock) = SQLiteBackend(db, lock, 2048)

function _exec_close!(db::SQLite.DB, sql::AbstractString, params = ())
    stmt = SQLite.Stmt(db, sql)
    try
        if isempty(params)
            SQLite.execute(stmt)
        else
            SQLite.execute(stmt, params)
        end
    finally
        SQLite.DBInterface.close!(stmt)
    end
    return nothing
end

function _query_rows(f::Function, db::SQLite.DB, sql::AbstractString, params = ())
    stmt = SQLite.Stmt(db, sql)
    try
        q = isempty(params) ? SQLite.DBInterface.execute(stmt) : SQLite.DBInterface.execute(stmt, params)
        return f(q)
    finally
        SQLite.DBInterface.close!(stmt)
    end
end

function _query_one_val(db::SQLite.DB, sql::AbstractString, col::Symbol, fallback)
    return _query_rows(db, sql) do q
        for row in q
            return getproperty(row, col)
        end
        return fallback
    end
end

function Recollect.sqlite_backend(
    path::AbstractString,
    schema::Recollect.Schema;
    allow_destructive::Bool = false,
    allow_staged_expand::Bool = false,
    changelog_retention::Int = 2048,
)::SQLiteBackend
    db = SQLite.DB(String(path))
    _exec_close!(db, "PRAGMA foreign_keys = ON;")
    _exec_close!(db, "PRAGMA journal_mode = WAL;")
    _exec_close!(db, "PRAGMA busy_timeout = 5000;")
    _exec_close!(db, """
        CREATE TABLE IF NOT EXISTS _recollect_meta (
            key TEXT PRIMARY KEY,
            val TEXT NOT NULL
        ) STRICT;
    """)
    _exec_close!(db, "INSERT OR IGNORE INTO _recollect_meta (key, val) VALUES ('commit_ver', '0');")
    _exec_close!(db, "INSERT OR IGNORE INTO _recollect_meta (key, val) VALUES ('min_retained_seq', '0');")
    _exec_close!(db, """
        CREATE TABLE IF NOT EXISTS _recollect_changelog (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            seq INTEGER NOT NULL,
            table_name TEXT NOT NULL,
            row_id TEXT NOT NULL,
            pre_json TEXT,
            post_json TEXT
        ) STRICT;
    """)
    _exec_close!(db, "CREATE INDEX IF NOT EXISTS idx_recollect_changelog_seq ON _recollect_changelog (seq);")
    _exec_close!(db, """
        CREATE TABLE IF NOT EXISTS _recollect_migrations (
            idx INTEGER PRIMARY KEY,
            tag TEXT NOT NULL,
            checksum TEXT NOT NULL,
            applied_at_ms INTEGER NOT NULL
        ) STRICT;
    """)
    b = SQLiteBackend(db, ReentrantLock(), max(1, changelog_retention))
    Recollect.migrate!(b, schema; allow_destructive = allow_destructive, allow_staged_expand = allow_staged_expand)
    return b
end

function Recollect.migrate!(
    b::SQLiteBackend,
    schema::Recollect.Schema;
    allow_destructive::Bool = false,
    allow_staged_expand::Bool = false,
)::Dict{String, Any}
    return lock(b.lock) do
        prev_raw = _query_one_val(b.db, "SELECT val FROM _recollect_meta WHERE key = 'schema_snapshot'", :val, nothing)
        prev_snap = (prev_raw === nothing || prev_raw === missing) ? nothing : JSON.parse(String(prev_raw))
        mp = Recollect.plan(schema; prev_snapshot = prev_snap)
        if isempty(mp.ops)
            if prev_snap === nothing
                snap_json = Recollect.schema_json(schema)
                _exec_close!(b.db, "INSERT OR REPLACE INTO _recollect_meta (key, val) VALUES ('schema_snapshot', ?)", (snap_json,))
            end
            return Dict{String, Any}(
                "applied" => false,
                "ops" => 0,
                "safety" => "none",
                "from_sha256" => mp.from_sha256,
                "to_sha256" => mp.to_sha256,
            )
        end
        stmts = Recollect.compile_migration_sql(mp, :sqlite; allow_destructive = allow_destructive, allow_staged_expand = allow_staged_expand)
        next_snap = Recollect._persisted_snapshot_after_migrate(schema, mp, allow_staged_expand)
        next_snap_json = Recollect._canonical_json(next_snap)
        checksum = bytes2hex(SHA.sha256(next_snap_json))
        _exec_close!(b.db, "BEGIN IMMEDIATE;")
        try
            for stmt in stmts
                _exec_close!(b.db, stmt)
            end
            max_idx = _query_one_val(b.db, "SELECT COALESCE(MAX(idx), 0) AS m FROM _recollect_migrations", :m, Int64(0))
            idx = Int(max_idx === missing ? 0 : max_idx) + 1
            tag = lpad(string(idx), 4, '0') * "_" * String(mp.safety)
            _exec_close!(
                b.db,
                "INSERT INTO _recollect_migrations (idx, tag, checksum, applied_at_ms) VALUES (?, ?, ?, ?)",
                (idx, tag, checksum, Recollect.now_utc_ms().ms),
            )
            _exec_close!(
                b.db,
                "INSERT OR REPLACE INTO _recollect_meta (key, val) VALUES ('schema_snapshot', ?)",
                (next_snap_json,),
            )
            _exec_close!(b.db, "COMMIT;")
            return Dict{String, Any}(
                "applied" => true,
                "ops" => length(mp.ops),
                "safety" => String(mp.safety),
                "idx" => idx,
                "tag" => tag,
                "checksum" => checksum,
                "from_sha256" => mp.from_sha256,
                "to_sha256" => mp.to_sha256,
            )
        catch e
            try _exec_close!(b.db, "ROLLBACK;") catch end
            e isa Recollect.RecollectError && rethrow(e)
            _map_sqlite_error(e)
        end
    end
end

function Recollect.backend_with_snapshot(f::Function, b::SQLiteBackend)
    return lock(b.lock) do
        ver = parse(Int64, String(_query_one_val(b.db, "SELECT val FROM _recollect_meta WHERE key = 'commit_ver'", :val, "0")))
        return f(ver)
    end
end

function _map_sqlite_error(e)
    msg = sprint(showerror, e)
    if occursin("UNIQUE constraint failed", msg) || occursin("PRIMARY KEY constraint failed", msg)
        throw(Recollect.RecollectError(:unique_violation, msg; status = 409))
    elseif occursin("FOREIGN KEY constraint failed", msg)
        throw(Recollect.RecollectError(:foreign_key_violation, msg; status = 409))
    elseif occursin("NOT NULL constraint failed", msg) || occursin("CHECK constraint failed", msg)
        throw(Recollect.RecollectError(:constraint_violation, msg; status = 400))
    end
    rethrow(e)
end

function Recollect.backend_version(b::SQLiteBackend)::Int64
    return lock(b.lock) do
        v = _query_one_val(b.db, "SELECT val FROM _recollect_meta WHERE key = 'commit_ver'", :val, "0")
        return parse(Int64, String(v))
    end
end

function _sqlite_row_to_dict(td::Recollect.TableDef, row)::Dict{String, Any}
    d = Dict{String, Any}()
    for col in td.columns
        v = getproperty(row, col.name)
        d[String(col.name)] = v === missing ? nothing : v
    end
    return d
end

function Recollect.backend_get(b::SQLiteBackend, td::Recollect.TableDef, id::String)::Union{Nothing, Dict{String, Any}}
    return lock(b.lock) do
        return _query_rows(b.db, "SELECT * FROM \"$(td.name)\" WHERE \"id\" = ? LIMIT 1", (id,)) do q
            for row in q
                return _sqlite_row_to_dict(td, row)
            end
            return nothing
        end
    end
end

function Recollect.backend_get_many(b::SQLiteBackend, td::Recollect.TableDef, ids::Vector{String})::Dict{String, Dict{String, Any}}
    out = Dict{String, Dict{String, Any}}()
    isempty(ids) && return out
    return lock(b.lock) do
        for i in 1:500:length(ids)
            chunk = ids[i:min(i + 499, length(ids))]
            phs = join(fill("?", length(chunk)), ", ")
            sql = "SELECT * FROM \"$(td.name)\" WHERE \"id\" IN ($phs)"
            _query_rows(b.db, sql, Tuple(chunk)) do q
                for row in q
                    d = _sqlite_row_to_dict(td, row)
                    out[String(d["id"])] = d
                end
            end
        end
        return out
    end
end

function _sqlite_where_for_range(
    td::Recollect.TableDef,
    ix::Recollect.IndexDef,
    eq_vals::Vector{Any},
    rlo,
    rhi,
)::Tuple{String, Vector{Any}}
    where_clauses = String[]
    params = Any[]
    for (i, v) in enumerate(eq_vals)
        cname = String(ix.columns[i])
        if v === nothing
            push!(where_clauses, "\"$cname\" IS NULL")
        else
            push!(where_clauses, "\"$cname\" = ?")
            push!(params, v)
        end
    end
    if rlo !== nothing || rhi !== nothing
        rcol = String(ix.columns[length(eq_vals) + 1])
        if rlo !== nothing
            push!(where_clauses, "\"$rcol\" >= ?")
            push!(params, rlo)
        end
        if rhi !== nothing
            push!(where_clauses, "\"$rcol\" < ?")
            push!(params, rhi)
        end
    end
    wsql = isempty(where_clauses) ? "" : " WHERE " * join(where_clauses, " AND ")
    return (wsql, params)
end

function Recollect.backend_query(
    b::SQLiteBackend,
    td::Recollect.TableDef,
    ix::Recollect.IndexDef,
    eq_vals::Vector{Any},
    rlo,
    rhi,
    order::Symbol,
    limit::Int,
)::Vector{Dict{String, Any}}
    wsql, params = _sqlite_where_for_range(td, ix, eq_vals, rlo, rhi)
    osql = Recollect._sql_order_clause(ix, order)
    sql = "SELECT * FROM \"$(td.name)\"$wsql$osql LIMIT ?"
    push!(params, limit)
    return lock(b.lock) do
        out = Dict{String, Any}[]
        _query_rows(b.db, sql, Tuple(params)) do q
            for row in q
                push!(out, _sqlite_row_to_dict(td, row))
            end
        end
        out
    end
end

function Recollect.backend_paginate(
    b::SQLiteBackend,
    td::Recollect.TableDef,
    ix::Recollect.IndexDef,
    eq_vals::Vector{Any},
    after_cols::Union{Nothing, Vector{Any}},
    after_id::Union{Nothing, String},
    order::Symbol,
    limit::Int,
)::Vector{Dict{String, Any}}
    where_clauses = String[]
    params = Any[]
    Recollect._append_keyset_where!(
        where_clauses,
        params,
        td,
        ix,
        eq_vals,
        after_cols,
        after_id,
        order,
        (_cdef, _idx) -> "?",
    )
    wsql = isempty(where_clauses) ? "" : " WHERE " * join(where_clauses, " AND ")
    osql = Recollect._sql_order_clause(ix, order)
    sql = "SELECT * FROM \"$(td.name)\"$wsql$osql LIMIT ?"
    push!(params, limit)
    return lock(b.lock) do
        out = Dict{String, Any}[]
        _query_rows(b.db, sql, Tuple(params)) do q
            for row in q
                push!(out, _sqlite_row_to_dict(td, row))
            end
        end
        out
    end
end

function Recollect.backend_count(
    b::SQLiteBackend,
    td::Recollect.TableDef,
    ix::Recollect.IndexDef,
    eq_vals::Vector{Any},
    rlo,
    rhi,
)::Int
    wsql, params = _sqlite_where_for_range(td, ix, eq_vals, rlo, rhi)
    sql = "SELECT COUNT(*) AS cnt FROM \"$(td.name)\"$wsql"
    return lock(b.lock) do
        v = _query_rows(b.db, sql, Tuple(params)) do q
            for row in q
                return Int(row.cnt)
            end
            return 0
        end
        return v
    end
end

function _decode_sqlite_changelog_row(schema::Recollect.Schema, ch_row)::Recollect.ChangeRecord
    tname = String(ch_row.table_name)
    td = Base.get(schema.by_name, tname, nothing)
    pre = if ch_row.pre_json === missing
        nothing
    else
        p = JSON.parse(String(ch_row.pre_json))
        td === nothing ? p : Recollect.changelog_dict_to_row(td, p, :sqlite)
    end
    post = if ch_row.post_json === missing
        nothing
    else
        p = JSON.parse(String(ch_row.post_json))
        td === nothing ? p : Recollect.changelog_dict_to_row(td, p, :sqlite)
    end
    return Recollect.ChangeRecord(Int64(ch_row.seq), tname, String(ch_row.row_id), pre, post)
end

function _prune_sqlite_changelog!(db::SQLite.DB, retention::Int)
    total = Int(_query_one_val(db, "SELECT COUNT(*) AS cnt FROM _recollect_changelog", :cnt, Int64(0)))
    total > retention || return nothing
    cutoff_seq = _query_rows(db, "SELECT seq FROM _recollect_changelog ORDER BY seq DESC, id DESC LIMIT 1 OFFSET ?", (retention - 1,)) do q
        for row in q
            return Int64(row.seq)
        end
        return nothing
    end
    cutoff_seq === nothing && return nothing
    max_evicted = _query_rows(db, "SELECT MAX(seq) AS m FROM _recollect_changelog WHERE seq < ?", (cutoff_seq,)) do q
        for row in q
            return row.m === missing ? nothing : Int64(row.m)
        end
        return nothing
    end
    max_evicted === nothing && return nothing
    _exec_close!(db, "DELETE FROM _recollect_changelog WHERE seq < ?", (cutoff_seq,))
    cur_min = parse(Int64, String(_query_one_val(db, "SELECT val FROM _recollect_meta WHERE key = 'min_retained_seq'", :val, "0")))
    if max_evicted > cur_min
        _exec_close!(db, "INSERT OR REPLACE INTO _recollect_meta (key, val) VALUES ('min_retained_seq', ?)", (string(max_evicted),))
    end
    return nothing
end

function Recollect.backend_commit_occ(
    b::SQLiteBackend,
    schema::Recollect.Schema,
    snapshot_ver::Int64,
    read_set::Recollect.ReadSet,
    write_set::Recollect.WriteSet,
)::Tuple{Int64, Vector{Recollect.ChangeRecord}}
    return lock(b.lock) do
        _exec_close!(b.db, "BEGIN IMMEDIATE;")
        try
            cur_ver = parse(Int64, String(_query_one_val(b.db, "SELECT val FROM _recollect_meta WHERE key = 'commit_ver'", :val, "0")))
            min_retained = parse(Int64, String(_query_one_val(b.db, "SELECT val FROM _recollect_meta WHERE key = 'min_retained_seq'", :val, "0")))
            if cur_ver > snapshot_ver && !isempty(read_set.entries)
                if snapshot_ver < min_retained
                    _exec_close!(b.db, "ROLLBACK;")
                    throw(Recollect.OccConflictError(snapshot_ver, cur_ver))
                end
                conflict = _query_rows(b.db, "SELECT seq, table_name, row_id, pre_json, post_json FROM _recollect_changelog WHERE seq > ?", (snapshot_ver,)) do q_cl
                    for ch_row in q_cl
                        ch = _decode_sqlite_changelog_row(schema, ch_row)
                        if Recollect.change_overlaps_read_set(ch, schema, read_set)
                            return true
                        end
                    end
                    return false
                end
                if conflict
                    _exec_close!(b.db, "ROLLBACK;")
                    throw(Recollect.OccConflictError(snapshot_ver, cur_ver))
                end
            end
            if isempty(write_set.ops)
                _exec_close!(b.db, "COMMIT;")
                return (cur_ver, Recollect.ChangeRecord[])
            end
            next_ver = cur_ver + Int64(1)
            changes = Recollect.ChangeRecord[]
            for op in write_set.ops
                td = schema[op.table]
                pre = _query_rows(b.db, "SELECT * FROM \"$(td.name)\" WHERE \"id\" = ? LIMIT 1", (op.id,)) do q_pre
                    for r in q_pre
                        return _sqlite_row_to_dict(td, r)
                    end
                    return nothing
                end
                if op.kind === :insert || op.kind === :replace
                    cols = [String(c.name) for c in td.columns]
                    placeholders = join(fill("?", length(cols)), ", ")
                    col_list = join(["\"$c\"" for c in cols], ", ")
                    vals = Tuple(Base.get(op.data, c, nothing) === nothing ? missing : op.data[c] for c in cols)
                    sql_ins = if op.kind === :insert
                        "INSERT INTO \"$(td.name)\" ($col_list) VALUES ($placeholders)"
                    else
                        non_id = [c for c in cols if c != "id"]
                        if isempty(non_id)
                            "INSERT INTO \"$(td.name)\" ($col_list) VALUES ($placeholders) ON CONFLICT(\"id\") DO NOTHING"
                        else
                            up_sets = join(["\"$c\" = excluded.\"$c\"" for c in non_id], ", ")
                            "INSERT INTO \"$(td.name)\" ($col_list) VALUES ($placeholders) ON CONFLICT(\"id\") DO UPDATE SET $up_sets"
                        end
                    end
                    _exec_close!(b.db, sql_ins, vals)
                    post = copy(op.data)
                    push!(changes, Recollect.ChangeRecord(next_ver, td.name, op.id, pre, post))
                elseif op.kind === :patch
                    pre === nothing && throw(Recollect.RecollectError(:not_found, "Row $(op.id) not found in $(td.name)"; status = 404))
                    ks = sort(collect(keys(op.data)))
                    isempty(ks) && continue
                    sets = join(["\"$k\" = ?" for k in ks], ", ")
                    vals = (Any[op.data[k] === nothing ? missing : op.data[k] for k in ks]..., op.id)
                    _exec_close!(b.db, "UPDATE \"$(td.name)\" SET $sets WHERE \"id\" = ?", vals)
                    post = copy(pre)
                    for (k, v) in op.data; post[k] = v; end
                    push!(changes, Recollect.ChangeRecord(next_ver, td.name, op.id, pre, post))
                elseif op.kind === :delete
                    _exec_close!(b.db, "DELETE FROM \"$(td.name)\" WHERE \"id\" = ?", (op.id,))
                    pre !== nothing && push!(changes, Recollect.ChangeRecord(next_ver, td.name, op.id, pre, nothing))
                end
            end
            for ch in changes
                td = schema[ch.table]
                pre_str = ch.pre_row === nothing ? missing : JSON.json(Recollect.row_to_changelog_dict(td, ch.pre_row))
                post_str = ch.post_row === nothing ? missing : JSON.json(Recollect.row_to_changelog_dict(td, ch.post_row))
                _exec_close!(
                    b.db,
                    "INSERT INTO _recollect_changelog (seq, table_name, row_id, pre_json, post_json) VALUES (?, ?, ?, ?, ?)",
                    (ch.seq, ch.table, ch.id, pre_str, post_str),
                )
            end
            _prune_sqlite_changelog!(b.db, b.changelog_retention)
            _exec_close!(b.db, "UPDATE _recollect_meta SET val = ? WHERE key = 'commit_ver'", (string(next_ver),))
            _exec_close!(b.db, "COMMIT;")
            return (next_ver, changes)
        catch e
            try _exec_close!(b.db, "ROLLBACK;") catch end
            e isa Recollect.RecollectError && rethrow(e)
            e isa Recollect.OccConflictError && rethrow(e)
            _map_sqlite_error(e)
        end
    end
end

function Recollect.backend_changes_since(b::SQLiteBackend, since_ver::Int64)::Vector{Recollect.ChangeRecord}
    return lock(b.lock) do
        out = Recollect.ChangeRecord[]
        _query_rows(b.db, "SELECT seq, table_name, row_id, pre_json, post_json FROM _recollect_changelog WHERE seq > ? ORDER BY id ASC", (since_ver,)) do q
            for ch_row in q
                pre = ch_row.pre_json === missing ? nothing : JSON.parse(String(ch_row.pre_json))
                post = ch_row.post_json === missing ? nothing : JSON.parse(String(ch_row.post_json))
                push!(out, Recollect.ChangeRecord(Int64(ch_row.seq), String(ch_row.table_name), String(ch_row.row_id), pre, post))
            end
        end
        out
    end
end

end # module RecollectSQLiteExt
