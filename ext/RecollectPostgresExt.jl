module RecollectPostgresExt

using Recollect
using Postgres
using Postgres: DBInterface
using Dates
using JSON
using SHA

mutable struct PostgresBackend <: Recollect.AbstractRecollectBackend
    pool::Postgres.ConnectionPool
    dsn::String
    changelog_retention::Int
end

PostgresBackend(pool::Postgres.ConnectionPool, dsn::String) = PostgresBackend(pool, dsn, 2048)

Recollect.backend_dialect(::PostgresBackend)::Symbol = :postgres

const _PG_SNAPSHOT_CONN_KEY = :_recollect_pg_snapshot_conn

function _pg_with_conn(f::Function, b::PostgresBackend)
    pinned = get(task_local_storage(), _PG_SNAPSHOT_CONN_KEY, nothing)
    if pinned !== nothing && pinned[1] === b
        return f(pinned[2])
    end
    return Postgres.with_connection(f, b.pool)
end

function _map_pg_error(e, snapshot_ver::Int64 = Int64(0), cur_ver::Int64 = Int64(0))
    code = if hasproperty(e, :code)
        String(getproperty(e, :code))
    elseif hasproperty(e, :sqlstate)
        String(getproperty(e, :sqlstate))
    else
        ""
    end
    msg = sprint(showerror, e)
    if code == "40001" || occursin("40001", msg) || occursin("could not serialize access", msg)
        throw(Recollect.OccConflictError(snapshot_ver, cur_ver))
    elseif code == "23505" || occursin("23505", msg) || occursin("duplicate key value violates unique constraint", msg)
        throw(Recollect.RecollectError(:unique_violation, msg; status = 409))
    elseif code == "23503" || occursin("23503", msg) || occursin("violates foreign key constraint", msg)
        throw(Recollect.RecollectError(:foreign_key_violation, msg; status = 409))
    elseif code == "23502" || code == "23514" || occursin("violates not-null constraint", msg) || occursin("violates check constraint", msg)
        throw(Recollect.RecollectError(:constraint_violation, msg; status = 400))
    elseif code == "57014" || occursin("canceling statement due to statement timeout", msg)
        throw(Recollect.RecollectError(:query_timeout, msg; status = 504))
    end
    rethrow(e)
end

function _pg_row_to_dict(td::Recollect.TableDef, row)::Dict{String, Any}
    d = Dict{String, Any}()
    for col in td.columns
        v = getproperty(row, col.name)
        if v === missing
            d[String(col.name)] = nothing
        elseif v isa Dates.TimeType
            d[String(col.name)] = Recollect.EpochMs(Dates.DateTime(v)).ms
        elseif col.type_tag == "bytes" && v isa AbstractVector{UInt8}
            d[String(col.name)] = Vector{UInt8}(v)
        elseif v isa JSON.LazyValue
            d[String(col.name)] = JSON.parse(v, JSON.JSONText).value
        elseif v isa JSON.JSONText
            d[String(col.name)] = v.value
        else
            d[String(col.name)] = v
        end
    end
    return d
end

function _pg_bind_val(v)
    return v === nothing ? missing : v
end

function _pg_placeholder(col::Recollect.ColumnDef, idx::Int)::String
    return col.type_tag == "json" ? "\$$idx::jsonb" : "\$$idx"
end

function Recollect.postgres_backend(
    dsn::AbstractString,
    schema::Recollect.Schema;
    pool_size::Int = 8,
    allow_destructive::Bool = false,
    allow_staged_expand::Bool = false,
    changelog_retention::Int = 2048,
    statement_timeout_ms::Int = 10_000,
)::PostgresBackend
    dsn_str = String(dsn)
    params = Postgres.parse_dsn(dsn_str)
    pool = Postgres.ConnectionPool(; limit = pool_size) do
        c = DBInterface.connect(Postgres.Connection, params)
        DBInterface.execute(c, "SET TIME ZONE 'UTC';")
        if statement_timeout_ms > 0
            DBInterface.execute(c, "SET statement_timeout = $(Int(statement_timeout_ms));")
        end
        return c
    end
    Postgres.with_connection(pool) do conn
        DBInterface.execute(conn, """
            CREATE TABLE IF NOT EXISTS _recollect_meta (
                key TEXT PRIMARY KEY,
                val TEXT NOT NULL
            );
        """)
        DBInterface.execute(conn, "INSERT INTO _recollect_meta (key, val) VALUES ('commit_ver', '0') ON CONFLICT (key) DO NOTHING;")
        DBInterface.execute(conn, "INSERT INTO _recollect_meta (key, val) VALUES ('min_retained_seq', '0') ON CONFLICT (key) DO NOTHING;")
        DBInterface.execute(conn, """
            CREATE TABLE IF NOT EXISTS _recollect_changelog (
                id BIGSERIAL PRIMARY KEY,
                seq BIGINT NOT NULL,
                table_name TEXT NOT NULL,
                row_id TEXT NOT NULL,
                pre_json JSONB,
                post_json JSONB
            );
        """)
        DBInterface.execute(conn, "CREATE INDEX IF NOT EXISTS idx_recollect_changelog_seq ON _recollect_changelog (seq);")
        DBInterface.execute(conn, """
            CREATE TABLE IF NOT EXISTS _recollect_migrations (
                idx INTEGER PRIMARY KEY,
                tag TEXT NOT NULL,
                checksum TEXT NOT NULL,
                applied_at_ms BIGINT NOT NULL
            );
        """)
    end
    b = PostgresBackend(pool, dsn_str, max(1, changelog_retention))
    Recollect.migrate!(b, schema; allow_destructive = allow_destructive, allow_staged_expand = allow_staged_expand)
    return b
end

function Recollect.migrate!(
    b::PostgresBackend,
    schema::Recollect.Schema;
    allow_destructive::Bool = false,
    allow_staged_expand::Bool = false,
)::Dict{String, Any}
    return Postgres.with_connection(b.pool) do conn
        DBInterface.execute(conn, "BEGIN;")
        try
            prev_raw = nothing
            for row in DBInterface.execute(conn, "SELECT val FROM _recollect_meta WHERE key = 'schema_snapshot' FOR UPDATE")
                prev_raw = String(row.val)
                break
            end
            prev_snap = prev_raw === nothing ? nothing : JSON.parse(prev_raw)
            mp = Recollect.plan(schema; prev_snapshot = prev_snap)
            if isempty(mp.ops)
                if prev_snap === nothing
                    DBInterface.execute(
                        conn,
                        "INSERT INTO _recollect_meta (key, val) VALUES ('schema_snapshot', \$1) ON CONFLICT (key) DO UPDATE SET val = EXCLUDED.val",
                        (Recollect.schema_json(schema),),
                    )
                end
                DBInterface.execute(conn, "COMMIT;")
                return Dict{String, Any}(
                    "applied" => false,
                    "ops" => 0,
                    "safety" => "none",
                    "from_sha256" => mp.from_sha256,
                    "to_sha256" => mp.to_sha256,
                )
            end
            stmts = Recollect.compile_migration_sql(mp, :postgres; allow_destructive = allow_destructive, allow_staged_expand = allow_staged_expand)
            next_snap = Recollect._persisted_snapshot_after_migrate(schema, mp, allow_staged_expand)
            next_snap_json = Recollect._canonical_json(next_snap)
            checksum = bytes2hex(SHA.sha256(next_snap_json))
            for stmt in stmts
                DBInterface.execute(conn, stmt)
            end
            max_idx = 0
            for row in DBInterface.execute(conn, "SELECT COALESCE(MAX(idx), 0)::integer AS m FROM _recollect_migrations")
                max_idx = Int(row.m)
                break
            end
            idx = max_idx + 1
            tag = lpad(string(idx), 4, '0') * "_" * String(mp.safety)
            DBInterface.execute(
                conn,
                "INSERT INTO _recollect_migrations (idx, tag, checksum, applied_at_ms) VALUES (\$1, \$2, \$3, \$4)",
                (idx, tag, checksum, Recollect.now_utc_ms().ms),
            )
            DBInterface.execute(
                conn,
                "INSERT INTO _recollect_meta (key, val) VALUES ('schema_snapshot', \$1) ON CONFLICT (key) DO UPDATE SET val = EXCLUDED.val",
                (next_snap_json,),
            )
            DBInterface.execute(conn, "COMMIT;")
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
            try DBInterface.execute(conn, "ROLLBACK;") catch end
            e isa Recollect.RecollectError && rethrow(e)
            _map_pg_error(e)
        end
    end
end

function Recollect.backend_version(b::PostgresBackend)::Int64
    return _pg_with_conn(b) do conn
        q = DBInterface.execute(conn, "SELECT val FROM _recollect_meta WHERE key = 'commit_ver'")
        for row in q
            return parse(Int64, String(row.val))
        end
        return Int64(0)
    end
end

function Recollect.backend_with_snapshot(f::Function, b::PostgresBackend)
    pinned = get(task_local_storage(), _PG_SNAPSHOT_CONN_KEY, nothing)
    if pinned !== nothing && pinned[1] === b
        return f(pinned[3])
    end
    return Postgres.with_connection(b.pool) do conn
        DBInterface.execute(conn, "BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;")
        ver = Int64(0)
        for row in DBInterface.execute(conn, "SELECT val FROM _recollect_meta WHERE key = 'commit_ver'")
            ver = parse(Int64, String(row.val))
            break
        end
        prev = get(task_local_storage(), _PG_SNAPSHOT_CONN_KEY, nothing)
        task_local_storage(_PG_SNAPSHOT_CONN_KEY, (b, conn, ver))
        try
            res = f(ver)
            DBInterface.execute(conn, "COMMIT;")
            return res
        catch e
            try DBInterface.execute(conn, "ROLLBACK;") catch end
            rethrow(e)
        finally
            if prev === nothing
                delete!(task_local_storage(), _PG_SNAPSHOT_CONN_KEY)
            else
                task_local_storage(_PG_SNAPSHOT_CONN_KEY, prev)
            end
        end
    end
end

function Recollect.backend_get(b::PostgresBackend, td::Recollect.TableDef, id::String)::Union{Nothing, Dict{String, Any}}
    return _pg_with_conn(b) do conn
        q = DBInterface.execute(conn, "SELECT * FROM \"$(td.name)\" WHERE \"id\" = \$1 LIMIT 1", (id,))
        for row in q
            return _pg_row_to_dict(td, row)
        end
        return nothing
    end
end

function Recollect.backend_get_many(b::PostgresBackend, td::Recollect.TableDef, ids::Vector{String})::Dict{String, Dict{String, Any}}
    out = Dict{String, Dict{String, Any}}()
    isempty(ids) && return out
    return _pg_with_conn(b) do conn
        for i in 1:500:length(ids)
            chunk = ids[i:min(i + 499, length(ids))]
            phs = join(["\$$k" for k in 1:length(chunk)], ", ")
            sql = "SELECT * FROM \"$(td.name)\" WHERE \"id\" IN ($phs)"
            for row in DBInterface.execute(conn, sql, Tuple(chunk))
                d = _pg_row_to_dict(td, row)
                out[String(d["id"])] = d
            end
        end
        return out
    end
end

function _pg_where_for_range(
    td::Recollect.TableDef,
    ix::Recollect.IndexDef,
    eq_vals::Vector{Any},
    rlo,
    rhi,
)::Tuple{String, Vector{Any}}
    col_by_sym = Dict{Symbol, Recollect.ColumnDef}(c.name => c for c in td.columns)
    where_clauses = String[]
    params = Any[]
    for (i, v) in enumerate(eq_vals)
        csym = ix.columns[i]
        cname = String(csym)
        if v === nothing
            push!(where_clauses, "\"$cname\" IS NULL")
        else
            push!(params, v)
            ph = _pg_placeholder(col_by_sym[csym], length(params))
            push!(where_clauses, "\"$cname\" = $ph")
        end
    end
    if rlo !== nothing || rhi !== nothing
        rsym = ix.columns[length(eq_vals) + 1]
        rcol = String(rsym)
        rdef = col_by_sym[rsym]
        if rlo !== nothing
            push!(params, rlo)
            ph = _pg_placeholder(rdef, length(params))
            push!(where_clauses, "\"$rcol\" >= $ph")
        end
        if rhi !== nothing
            push!(params, rhi)
            ph = _pg_placeholder(rdef, length(params))
            push!(where_clauses, "\"$rcol\" < $ph")
        end
    end
    wsql = isempty(where_clauses) ? "" : " WHERE " * join(where_clauses, " AND ")
    return (wsql, params)
end

function Recollect.backend_query(
    b::PostgresBackend,
    td::Recollect.TableDef,
    ix::Recollect.IndexDef,
    eq_vals::Vector{Any},
    rlo,
    rhi,
    order::Symbol,
    limit::Int,
)::Vector{Dict{String, Any}}
    wsql, params = _pg_where_for_range(td, ix, eq_vals, rlo, rhi)
    osql = Recollect._sql_order_clause(ix, order)
    push!(params, limit)
    sql = "SELECT * FROM \"$(td.name)\"$wsql$osql LIMIT \$$(length(params))"
    return _pg_with_conn(b) do conn
        out = Dict{String, Any}[]
        for row in DBInterface.execute(conn, sql, Tuple(params))
            push!(out, _pg_row_to_dict(td, row))
        end
        out
    end
end

function Recollect.backend_paginate(
    b::PostgresBackend,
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
        _pg_placeholder,
    )
    wsql = isempty(where_clauses) ? "" : " WHERE " * join(where_clauses, " AND ")
    osql = Recollect._sql_order_clause(ix, order)
    push!(params, limit)
    sql = "SELECT * FROM \"$(td.name)\"$wsql$osql LIMIT \$$(length(params))"
    return _pg_with_conn(b) do conn
        out = Dict{String, Any}[]
        for row in DBInterface.execute(conn, sql, Tuple(params))
            push!(out, _pg_row_to_dict(td, row))
        end
        out
    end
end

function Recollect.backend_count(
    b::PostgresBackend,
    td::Recollect.TableDef,
    ix::Recollect.IndexDef,
    eq_vals::Vector{Any},
    rlo,
    rhi,
)::Int
    wsql, params = _pg_where_for_range(td, ix, eq_vals, rlo, rhi)
    sql = "SELECT COUNT(*)::bigint AS cnt FROM \"$(td.name)\"$wsql"
    return _pg_with_conn(b) do conn
        for row in DBInterface.execute(conn, sql, Tuple(params))
            return Int(row.cnt)
        end
        return 0
    end
end

function _pg_json_str(v)::String
    v isa JSON.LazyValue && return JSON.parse(v, JSON.JSONText).value
    v isa JSON.JSONText && return v.value
    return String(v)
end

function _decode_pg_changelog_row(schema::Recollect.Schema, ch_row)::Recollect.ChangeRecord
    tname = String(ch_row.table_name)
    td = Base.get(schema.by_name, tname, nothing)
    pre = if ch_row.pre_json === missing
        nothing
    else
        p = JSON.parse(_pg_json_str(ch_row.pre_json))
        td === nothing ? p : Recollect.changelog_dict_to_row(td, p, :postgres)
    end
    post = if ch_row.post_json === missing
        nothing
    else
        p = JSON.parse(_pg_json_str(ch_row.post_json))
        td === nothing ? p : Recollect.changelog_dict_to_row(td, p, :postgres)
    end
    return Recollect.ChangeRecord(Int64(ch_row.seq), tname, String(ch_row.row_id), pre, post)
end

function _prune_pg_changelog!(conn, retention::Int)
    total = 0
    for row in DBInterface.execute(conn, "SELECT COUNT(*)::bigint AS cnt FROM _recollect_changelog")
        total = Int(row.cnt)
        break
    end
    total > retention || return nothing
    cutoff_seq = nothing
    for row in DBInterface.execute(
        conn,
        "SELECT seq FROM _recollect_changelog ORDER BY seq DESC, id DESC LIMIT 1 OFFSET \$1",
        (retention - 1,),
    )
        cutoff_seq = Int64(row.seq)
        break
    end
    cutoff_seq === nothing && return nothing
    max_evicted = nothing
    for row in DBInterface.execute(conn, "SELECT MAX(seq) AS m FROM _recollect_changelog WHERE seq < \$1", (cutoff_seq,))
        max_evicted = row.m === missing ? nothing : Int64(row.m)
        break
    end
    max_evicted === nothing && return nothing
    DBInterface.execute(conn, "DELETE FROM _recollect_changelog WHERE seq < \$1", (cutoff_seq,))
    cur_min = Int64(0)
    for row in DBInterface.execute(conn, "SELECT val FROM _recollect_meta WHERE key = 'min_retained_seq'")
        cur_min = parse(Int64, String(row.val))
        break
    end
    if max_evicted > cur_min
        DBInterface.execute(
            conn,
            "INSERT INTO _recollect_meta (key, val) VALUES ('min_retained_seq', \$1) ON CONFLICT (key) DO UPDATE SET val = EXCLUDED.val",
            (string(max_evicted),),
        )
    end
    return nothing
end

function Recollect.backend_commit_occ(
    b::PostgresBackend,
    schema::Recollect.Schema,
    snapshot_ver::Int64,
    read_set::Recollect.ReadSet,
    write_set::Recollect.WriteSet,
)::Tuple{Int64, Vector{Recollect.ChangeRecord}}
    return Postgres.with_connection(b.pool) do conn
        cur_ver = Int64(0)
        DBInterface.execute(conn, "BEGIN ISOLATION LEVEL SERIALIZABLE;")
        try
            for row in DBInterface.execute(conn, "SELECT val FROM _recollect_meta WHERE key = 'commit_ver' FOR UPDATE")
                cur_ver = parse(Int64, String(row.val))
                break
            end
            min_retained = Int64(0)
            for row in DBInterface.execute(conn, "SELECT val FROM _recollect_meta WHERE key = 'min_retained_seq'")
                min_retained = parse(Int64, String(row.val))
                break
            end
            if cur_ver > snapshot_ver && !isempty(read_set.entries)
                if snapshot_ver < min_retained
                    DBInterface.execute(conn, "ROLLBACK;")
                    throw(Recollect.OccConflictError(snapshot_ver, cur_ver))
                end
                q_cl = DBInterface.execute(
                    conn,
                    "SELECT seq, table_name, row_id, pre_json::text AS pre_json, post_json::text AS post_json FROM _recollect_changelog WHERE seq > \$1",
                    (snapshot_ver,),
                )
                for ch_row in q_cl
                    ch = _decode_pg_changelog_row(schema, ch_row)
                    if Recollect.change_overlaps_read_set(ch, schema, read_set)
                        DBInterface.execute(conn, "ROLLBACK;")
                        throw(Recollect.OccConflictError(snapshot_ver, cur_ver))
                    end
                end
            end
            if isempty(write_set.ops)
                DBInterface.execute(conn, "COMMIT;")
                return (cur_ver, Recollect.ChangeRecord[])
            end
            next_ver = cur_ver + Int64(1)
            changes = Recollect.ChangeRecord[]
            for op in write_set.ops
                td = schema[op.table]
                col_by_name = Dict{String, Recollect.ColumnDef}(String(c.name) => c for c in td.columns)
                pre = nothing
                for r in DBInterface.execute(conn, "SELECT * FROM \"$(td.name)\" WHERE \"id\" = \$1 LIMIT 1", (op.id,))
                    pre = _pg_row_to_dict(td, r)
                    break
                end
                if op.kind === :insert || op.kind === :replace
                    cols = td.columns
                    col_list = join(["\"$(String(c.name))\"" for c in cols], ", ")
                    ph = join([_pg_placeholder(c, i) for (i, c) in enumerate(cols)], ", ")
                    vals = Tuple(_pg_bind_val(Base.get(op.data, String(c.name), nothing)) for c in cols)
                    sql_ins = if op.kind === :insert
                        "INSERT INTO \"$(td.name)\" ($col_list) VALUES ($ph)"
                    else
                        non_id = [String(c.name) for c in cols if c.name !== :id]
                        if isempty(non_id)
                            "INSERT INTO \"$(td.name)\" ($col_list) VALUES ($ph) ON CONFLICT (\"id\") DO NOTHING"
                        else
                            up_sets = join(["\"$c\" = EXCLUDED.\"$c\"" for c in non_id], ", ")
                            "INSERT INTO \"$(td.name)\" ($col_list) VALUES ($ph) ON CONFLICT (\"id\") DO UPDATE SET $up_sets"
                        end
                    end
                    DBInterface.execute(conn, sql_ins, vals)
                    post = copy(op.data)
                    push!(changes, Recollect.ChangeRecord(next_ver, td.name, op.id, pre, post))
                elseif op.kind === :patch
                    pre === nothing && throw(Recollect.RecollectError(:not_found, "Row $(op.id) not found in $(td.name)"; status = 404))
                    ks = sort(collect(keys(op.data)))
                    isempty(ks) && continue
                    sets = join(["\"$k\" = $(_pg_placeholder(col_by_name[k], i))" for (i, k) in enumerate(ks)], ", ")
                    vals = (Any[_pg_bind_val(op.data[k]) for k in ks]..., op.id)
                    DBInterface.execute(conn, "UPDATE \"$(td.name)\" SET $sets WHERE \"id\" = \$$(length(ks) + 1)", vals)
                    post = copy(pre)
                    for (k, v) in op.data; post[k] = v; end
                    push!(changes, Recollect.ChangeRecord(next_ver, td.name, op.id, pre, post))
                elseif op.kind === :delete
                    DBInterface.execute(conn, "DELETE FROM \"$(td.name)\" WHERE \"id\" = \$1", (op.id,))
                    pre !== nothing && push!(changes, Recollect.ChangeRecord(next_ver, td.name, op.id, pre, nothing))
                end
            end
            for ch in changes
                td = schema[ch.table]
                pre_str = ch.pre_row === nothing ? missing : JSON.json(Recollect.row_to_changelog_dict(td, ch.pre_row))
                post_str = ch.post_row === nothing ? missing : JSON.json(Recollect.row_to_changelog_dict(td, ch.post_row))
                DBInterface.execute(
                    conn,
                    "INSERT INTO _recollect_changelog (seq, table_name, row_id, pre_json, post_json) VALUES (\$1, \$2, \$3, \$4::jsonb, \$5::jsonb)",
                    (ch.seq, ch.table, ch.id, pre_str, post_str),
                )
            end
            _prune_pg_changelog!(conn, b.changelog_retention)
            DBInterface.execute(conn, "UPDATE _recollect_meta SET val = \$1 WHERE key = 'commit_ver'", (string(next_ver),))
            DBInterface.execute(conn, "COMMIT;")
            return (next_ver, changes)
        catch e
            try DBInterface.execute(conn, "ROLLBACK;") catch end
            e isa Recollect.RecollectError && rethrow(e)
            e isa Recollect.OccConflictError && rethrow(e)
            _map_pg_error(e, snapshot_ver, cur_ver)
        end
    end
end

function Recollect.backend_changes_since(b::PostgresBackend, since_ver::Int64)::Vector{Recollect.ChangeRecord}
    return _pg_with_conn(b) do conn
        out = Recollect.ChangeRecord[]
        q = DBInterface.execute(
            conn,
            "SELECT seq, table_name, row_id, pre_json::text AS pre_json, post_json::text AS post_json FROM _recollect_changelog WHERE seq > \$1 ORDER BY id ASC",
            (since_ver,),
        )
        for ch_row in q
            pre = ch_row.pre_json === missing ? nothing : JSON.parse(String(ch_row.pre_json))
            post = ch_row.post_json === missing ? nothing : JSON.parse(String(ch_row.post_json))
            push!(out, Recollect.ChangeRecord(Int64(ch_row.seq), String(ch_row.table_name), String(ch_row.row_id), pre, post))
        end
        out
    end
end

end # module RecollectPostgresExt
