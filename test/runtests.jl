using Test
using Aqua
using Recollect
using JSON
using Dates
using Base64
using Sockets
using SQLite
using Postgres
using Therapy
using WasmTarget

@enum TestRole::Int32 ROLE_MEMBER=0 ROLE_ADMIN=1

struct TaskMeta
    tags::Vector{String}
    score::Int64
end

@table struct User
    id::Id{User}
    email::String
    name::String
    role::TestRole = ROLE_MEMBER
    created_at::EpochMs = now_utc_ms()
    @unique by_email (email,)
end

@table struct Task
    id::Id{Task}
    owner_id::Id{User}
    title::String
    done::Bool = false
    priority::Int32 = Int32(0)
    notes::Union{String, Nothing} = nothing
    meta::Union{JSONValue{TaskMeta}, Nothing} = nothing
    created_at::EpochMs = now_utc_ms()
    @index by_owner (owner_id, created_at)
    @index by_owner_done (owner_id, done, created_at)
end

const TEST_SCHEMA = Recollect.Schema(User, Task)

@mutation auth = :public function create_test_user(ctx::MutationCtx, id::Id{User}, email::String, name::String)::User
    u = User(id, email, name, ROLE_MEMBER, now_utc_ms())
    return insert!(ctx, User; id = id, email = email, name = name)
end

@query function list_tasks(ctx::QueryCtx; only_open::Bool = false)::Vector{Task}
    u = require_auth(ctx)
    if only_open
        return query(ctx, Task, :by_owner_done; eq = (Id{User}(u.uid), false), order = :desc, limit = 100)
    else
        return query(ctx, Task, :by_owner; eq = (Id{User}(u.uid),), order = :desc, limit = 100)
    end
end

@query function role_aware_tasks(ctx::QueryCtx)::String
    u = require_auth(ctx)
    return "$(u.uid):$(u.role):$(u.is_owner)"
end

@query auth = :public function public_task_count(ctx::QueryCtx, owner_id::Id{User})::Int
    return length(query(ctx, Task, :by_owner; eq = (owner_id,), limit = 1000))
end

@query auth = :internal function internal_secret_count(ctx::QueryCtx)::Int
    return 42
end

@mutation function create_task(ctx::MutationCtx, title::String; priority::Int32 = Int32(0), notes::Union{String, Nothing} = nothing)::Task
    u = require_auth(ctx)
    validate(utf8_len(title) in 1:200, :invalid_title, "Title must be 1..200 codepoints")
    return insert!(ctx, Task; owner_id = Id{User}(u.uid), title = title, priority = priority, notes = notes)
end

@mutation function toggle_task(ctx::MutationCtx, id::Id{Task})::Task
    u = require_auth(ctx)
    task = get!(ctx, Task, id)
    require(String(task.owner_id) == u.uid || u.is_owner, :forbidden)
    return patch!(ctx, task; done = !task.done)
end

@action function summarize_open_tasks(ctx::ActionCtx)::String
    tasks = run_query(ctx, list_tasks; only_open = true)
    return "Open tasks: $(length(tasks))"
end

function ensure_user!(backend, schema, auth::AuthContext)
    uid = Id{User}(auth.uid)
    existing = Recollect.backend_get(backend, schema[User], uid.val)
    existing !== nothing && return uid
    run_mutation(backend, schema, create_test_user, uid, auth.email, isempty(auth.name) ? "User" : auth.name)
    return uid
end

# Incremental migration test schemas (same SQL table name `mig_item` across schema versions)
module MigV1Mod
    using Recollect
    @table struct MigItem
        id::Id{MigItem}
        title::String
    end
end

module MigV2Mod
    using Recollect
    @table struct MigItem
        id::Id{MigItem}
        title::String
        prio::Int32 = Int32(0)
        total::Int64 = Int64(5)
        score::Float64 = 1.25
        created_zero::EpochMs = EpochMs(0)
        dyn_ts::EpochMs = now_utc_ms()
    end
end

module MigV3Mod
    using Recollect
    @table struct MigItem
        id::Id{MigItem}
        title::String
        required_note::String
    end
end

module MigV4Mod
    using Recollect
    @table struct MigItem
        id::Id{MigItem}
    end
end

# Island test types for RecollectTherapyExt
@enum IslandTier::Int32 TIER_FREE=0 TIER_PRO=1

struct IslandMeta
    tags::Vector{String}
    score::Int64
end

@table struct IslandNote
    id::Id{IslandNote}
    title::String
    tier::IslandTier = TIER_FREE
    meta::JSONValue{IslandMeta}
    blob::Vector{UInt8}
    @index by_title (title)
end

@query auth = :public function list_island_notes(ctx::QueryCtx; only_pro::Bool = false)::Vector{IslandNote}
    return IslandNote[]
end

@mutation auth = :public function save_island_note(ctx::MutationCtx, title::String; tier::IslandTier = TIER_FREE)::Nothing
    return nothing
end

@island function TestRecollectIsland()
    only_pro, set_only_pro = create_signal(false)
    notes, loading, err = Recollect.use_query(Vector{IslandNote}, list_island_notes; only_pro = only_pro)
    save_note, pending, mut_err = Recollect.use_mutation(save_island_note)
    Div(
        Span(loading() ? "loading" : "ready"),
        Span(err()),
        Span(mut_err()),
        Button(:on_click => () -> begin
            set_only_pro(!only_pro())
            save_note("hello"; tier = TIER_PRO)
        end, "Go"),
    )
end

include("conformance.jl")

@testset "Recollect.jl Core Suite" begin
    @testset "1. Portable Types & RowStyle" begin
        id1 = new_id(Task; ms = Int64(1700000000000))
        id2 = new_id(Task; ms = Int64(1700000000000))
        @test length(String(id1)) == 26
        @test id1 < id2
        @test id1 != Id{User}(String(id1))

        @test utf8_len("🚀 Julia") == 7
        @test_throws RecollectError check_finite(NaN, :x)
        @test_throws RecollectError check_finite(Inf, :x)
        @test check_finite(3.14, :x) == 3.14

        lo, hi = starts_with_bounds("abc")
        @test lo == "abc" && hi == "abd"

        # Symmetric EpochMs (int + ISO-8601) and Vector{UInt8} (Base64 + JSON int array) lifting
        dt = Dates.DateTime(2026, 12, 4, 15, 30, 45, 123)
        @test lift_value(EpochMs, "2026-12-04T15:30:45.123Z") == EpochMs(dt)
        @test lift_value(EpochMs, "2026-12-04 15:30:45.123+00:00") == EpochMs(dt)
        @test lift_value(Vector{UInt8}, Any[1, 2, 255]) == UInt8[1, 2, 255]
        @test lift_value(Vector{UInt8}, Base64.base64encode(UInt8[4, 5])) == UInt8[4, 5]

        raw_sqlite_row = Dict{String, Any}(
            "id" => String(id1),
            "owner_id" => String(new_id(User)),
            "title" => "Build Recollect",
            "done" => Int64(1),
            "priority" => Int64(5),
            "notes" => missing,
            "meta" => JSON.json(Dict("tags" => ["db", "wasm"], "score" => 99)),
            "created_at" => Int64(1700000000123),
        )
        t = lift_row(Task, raw_sqlite_row)
        @test t.id == id1
        @test t.done === true
        @test t.priority === Int32(5)
        @test t.notes === nothing
        @test t.meta !== nothing && t.meta.value.score == 99
        @test t.created_at == EpochMs(Int64(1700000000123))

        wire = row_to_wire(t)
        @test wire["id"] == String(id1)
        @test wire["created_at"] == Int64(1700000000123)
    end

    @testset "2. Schema, Identifiers & Verification" begin
        @test haskey(TEST_SCHEMA, User)
        @test haskey(TEST_SCHEMA, "task")
        @test length(schema_sha256(TEST_SCHEMA)) == 64
        v = verify(TEST_SCHEMA; target = :edge)
        @test v["ok"] == true
        @test isempty(v["diagnostics"])
        @test_throws ArgumentError Recollect._validate_ident("_recollect_hack", "table")
        @test_throws ArgumentError Recollect._validate_ident("sqlite_master", "table")
        @test_throws ArgumentError Recollect._validate_ident("Bad-Name", "column")
        @test Recollect._camel_to_snake("APIKey") == "api_key"
        @test Recollect._camel_to_snake("UserID") == "user_id"

        # Literal-wrapped defaults compile into default_sql; dynamic calls remain nothing
        td_v2 = table_def(MigV2Mod.MigItem)
        cmap = Dict(c.name => c for c in td_v2.columns)
        @test cmap[:prio].default_expr == "0"
        @test cmap[:total].default_expr == "5"
        @test cmap[:score].default_expr == "1.25"
        @test cmap[:created_zero].default_expr == "0"
        @test cmap[:dyn_ts].default_expr === nothing
    end

    @testset "3. Fail-Closed Auth, Index-by-Construction & Pagination" begin
        backend = MemoryBackend(TEST_SCHEMA)
        u1 = AuthContext(uid = String(new_id(User)), email = "alice@lab.edu")
        u2 = AuthContext(uid = String(new_id(User)), email = "bob@lab.edu")
        ensure_user!(backend, TEST_SCHEMA, u1)
        ensure_user!(backend, TEST_SCHEMA, u2)

        err = try
            run_query(backend, TEST_SCHEMA, list_tasks)
            nothing
        catch e
            e
        end
        @test err isa RecollectError && err.code === :unauthenticated && err.status == 401

        @test run_query(backend, TEST_SCHEMA, public_task_count, Id{User}(u1.uid)).result == 0

        r1 = run_mutation(backend, TEST_SCHEMA, create_task, "Task A"; auth = u1, priority = Int32(1))
        r2 = run_mutation(backend, TEST_SCHEMA, create_task, "Task B"; auth = u1, notes = "important")
        @test length(run_query(backend, TEST_SCHEMA, list_tasks; auth = u1).result) == 2
        @test isempty(run_query(backend, TEST_SCHEMA, list_tasks; auth = u2).result)

        ferr = try
            run_mutation(backend, TEST_SCHEMA, toggle_task, r1.result.id; auth = u2)
            nothing
        catch e
            e
        end
        @test ferr isa RecollectError && ferr.code === :forbidden && ferr.status == 403

        @test run_action(backend, TEST_SCHEMA, summarize_open_tasks; auth = u1) == "Open tasks: 2"

        ctx = QueryCtx(backend, TEST_SCHEMA, u1, Int64(0), now_utc_ms(), ReadSet(), 0, 5000)
        @test_throws RecollectError query(ctx, Task, :nonexistent_idx)
        @test_throws RecollectError query(ctx, Task, :by_owner; eq = (Id{User}(u1.uid),), limit = 1001)

        pg = paginate(ctx, Task, :by_owner; eq = (Id{User}(u1.uid),), limit = 1)
        @test length(pg.items) == 1
        @test pg.has_more == true
        @test pg.next_cursor !== nothing
    end

    @testset "4. Convex OCC, Pre∪Post Reactivity, Dedup & Revocation" begin
        backend = MemoryBackend(TEST_SCHEMA)
        u1 = AuthContext(uid = String(new_id(User)), email = "alice@lab.edu")
        ensure_user!(backend, TEST_SCHEMA, u1)
        t = run_mutation(backend, TEST_SCHEMA, create_task, "Concurrent"; auth = u1).result

        v0 = Recollect.backend_version(backend)
        rs = ReadSet()
        push!(rs.entries, ReadEntry("task", "pk", Any[String(t.id)], nothing, nothing))
        run_mutation(backend, TEST_SCHEMA, toggle_task, t.id; auth = u1)
        ws = WriteSet()
        push!(ws.ops, WriteOp(:patch, "task", String(t.id), Dict{String, Any}("done" => Int64(0))))
        @test_throws OccConflictError Recollect.backend_commit_occ(backend, TEST_SCHEMA, v0, rs, ws)

        broker = SyncBroker(backend, TEST_SCHEMA)
        pushed_frames = String[]
        register_client!(broker, "c1", f -> push!(pushed_frames, f); auth = u1)
        t_open = run_mutation(backend, TEST_SCHEMA, create_task, "Open Task"; auth = u1).result

        init_resp = handle_sync_message!(broker, "c1", Dict(
            "type" => "ModifyQuerySet",
            "modifications" => [Dict("type" => "Add", "queryId" => "q1", "udfPath" => "list_tasks", "args" => Any[], "kwargs" => Dict("only_open" => true))],
        ); auth = u1)
        @test init_resp["type"] == "Transition"
        @test length(init_resp["modifications"][1]["value"]) == 1

        mresp = handle_sync_message!(broker, "c1", Dict(
            "type" => "Mutation",
            "requestId" => 42,
            "udfPath" => "toggle_task",
            "args" => [String(t_open.id)],
            "kwargs" => Dict(),
        ); auth = u1)
        @test mresp["success"] == true
        @test length(pushed_frames) == 1
        tr = JSON.parse(pushed_frames[1])
        @test tr["type"] == "Transition"
        @test isempty(tr["modifications"][1]["value"])

        # Dedup key includes role & is_owner
        fdef_role = get_function_def(default_registry(), :query, :role_aware_tasks)
        sub_member = QuerySubscription("q1", "c1", :role_aware_tasks, Any[], Dict{Symbol, Any}(), AuthContext(uid = u1.uid, role = :member, is_owner = false), ReadSet(), "", 0)
        sub_admin = QuerySubscription("q2", "c2", :role_aware_tasks, Any[], Dict{Symbol, Any}(), AuthContext(uid = u1.uid, role = :admin, is_owner = false), ReadSet(), "", 0)
        sub_owner = QuerySubscription("q3", "c3", :role_aware_tasks, Any[], Dict{Symbol, Any}(), AuthContext(uid = u1.uid, role = :member, is_owner = true), ReadSet(), "", 0)
        @test Recollect._dedup_key(sub_member, fdef_role) != Recollect._dedup_key(sub_admin, fdef_role)
        @test Recollect._dedup_key(sub_member, fdef_role) != Recollect._dedup_key(sub_owner, fdef_role)

        # revoke_user! sends ReauthRequired and clears subscriptions
        empty!(pushed_frames)
        revoked_n = revoke_user!(broker, u1.uid)
        @test revoked_n == 1
        @test length(pushed_frames) == 1
        rev_msg = JSON.parse(pushed_frames[1])
        @test rev_msg["type"] == "ReauthRequired"
        @test isempty(broker.subs["c1"])

        # Expired AuthContext fails closed
        expired_u = AuthContext(uid = u1.uid, expires_at = EpochMs(now_utc_ms().ms - 1000))
        exp_err = try
            run_query(backend, TEST_SCHEMA, list_tasks; auth = expired_u)
            nothing
        catch e
            e
        end
        @test exp_err isa RecollectError && exp_err.code === :auth_expired && exp_err.status == 401
        ws_exp = handle_sync_message!(broker, "c1", Dict("type" => "Ping"); auth = expired_u)
        @test ws_exp["type"] == "ReauthRequired" && ws_exp["reason"] == "token_expired"
    end

    @testset "5. Incremental Snapshot Migrations (SQLite + Memory + Postgres DDL)" begin
        mp_init = Recollect.plan(TEST_SCHEMA)
        @test mp_init.safety === :safe_expand
        sqlite_ddl = compile_migration_sql(mp_init, :sqlite)
        pg_ddl = compile_migration_sql(mp_init, :postgres)
        @test any(s -> occursin("STRICT", s) && occursin("CREATE TABLE", s), sqlite_ddl)
        @test any(s -> occursin("TIMESTAMPTZ", s) && occursin("JSONB", s), pg_ddl)

        # EpochMs(0) default compiles cleanly on both SQLite and Postgres
        mp_v2_from_v1 = Recollect.plan(Recollect.Schema(MigV2Mod.MigItem); prev_snapshot = schema_to_dict(Recollect.Schema(MigV1Mod.MigItem)))
        @test any(op -> op.kind === :add_column && op.payload["column"]["name"] == "created_zero" && op.safety === :safe_expand, mp_v2_from_v1.ops)
        @test any(op -> op.kind === :add_column && op.payload["column"]["name"] == "dyn_ts" && op.safety === :staged_backfill, mp_v2_from_v1.ops)
        @test_throws RecollectError compile_migration_sql(mp_v2_from_v1, :sqlite)
        sq_staged = compile_migration_sql(mp_v2_from_v1, :sqlite; allow_staged_expand = true)
        pg_staged = compile_migration_sql(mp_v2_from_v1, :postgres; allow_staged_expand = true)
        @test any(s -> occursin("\"created_zero\" INTEGER NOT NULL DEFAULT 0", s), sq_staged)
        @test any(s -> occursin("\"created_zero\" TIMESTAMPTZ NOT NULL DEFAULT '1970-01-01T00:00:00.000Z'", s), pg_staged)
        @test any(s -> occursin("\"dyn_ts\" INTEGER", s) && !occursin("NOT NULL", s), sq_staged)

        # Incremental SQLite migrate! across reopen + staged expand -> tighten
        mktempdir() do tmp
            db_path = joinpath(tmp, "mig.sqlite")
            s1 = Recollect.Schema(MigV1Mod.MigItem)
            s2 = Recollect.Schema(MigV2Mod.MigItem)
            s3 = Recollect.Schema(MigV3Mod.MigItem)
            s4 = Recollect.Schema(MigV4Mod.MigItem)

            sb1 = Recollect.sqlite_backend(db_path, s1)
            row1_id = new_id(MigV1Mod.MigItem).val
            r_v1 = Recollect.WriteSet()
            push!(r_v1.ops, WriteOp(:insert, "mig_item", row1_id, Dict{String, Any}("id" => row1_id, "title" => "row1")))
            Recollect.backend_commit_occ(sb1, s1, Int64(0), ReadSet(), r_v1)

            # Adding non-nullable column without constant default MUST fail closed
            st_err = try
                Recollect.migrate!(sb1, s3)
                nothing
            catch e
                e
            end
            @test st_err isa RecollectError && st_err.code === :staged_backfill_required

            # Staged expand adds nullable column safely
            res_exp = Recollect.migrate!(sb1, s3; allow_staged_expand = true)
            @test res_exp["applied"] == true

            # Drop required_note? Keep migrating cleanly by starting a fresh v1 -> v2 DB to test literal defaults
            SQLite.DBInterface.close!(sb1.db)

            db_path2 = joinpath(tmp, "mig2.sqlite")
            sb_a = Recollect.sqlite_backend(db_path2, s1)
            r_a = Recollect.WriteSet()
            push!(r_a.ops, WriteOp(:insert, "mig_item", row1_id, Dict{String, Any}("id" => row1_id, "title" => "row1")))
            Recollect.backend_commit_occ(sb_a, s1, Int64(0), ReadSet(), r_a)
            SQLite.DBInterface.close!(sb_a.db)

            sb2 = Recollect.sqlite_backend(db_path2, s2; allow_staged_expand = true)
            fetched = Recollect.backend_get(sb2, s2[MigV2Mod.MigItem], row1_id)
            @test fetched !== nothing && fetched["prio"] == 0 && fetched["created_zero"] == 0
            # Backfill staged nullable column, then contract (tighten NOT NULL)
            RecollectSQLiteExt = Base.get_extension(Recollect, :RecollectSQLiteExt)
            RecollectSQLiteExt._exec_close!(sb2.db, "UPDATE mig_item SET dyn_ts = 0 WHERE dyn_ts IS NULL")
            tight = Recollect.migrate!(sb2, s2)
            @test tight["applied"] == true
            # Re-running migrate! after contract with identical schema is a no-op
            noop = Recollect.migrate!(sb2, s2)
            @test noop["applied"] == false
            # Dropping column fails closed without allow_destructive = true, then succeeds cleanly (dropping triggers first!)
            @test_throws RecollectError Recollect.migrate!(sb2, s4)
            res_drop = Recollect.migrate!(sb2, s4; allow_destructive = true)
            @test res_drop["applied"] == true
            # Verify _recollect_migrations persisted history rows
            mig_count = SQLite.DBInterface.execute(sb2.db, "SELECT COUNT(*) AS cnt FROM _recollect_migrations")
            cnt_row = first(mig_count)
            @test Int(cnt_row.cnt) >= 4
            SQLite.DBInterface.close!(sb2.db)
        end
    end

    @testset "6. DevServer, HTTP 400 Arity Check, auth=:internal, & Row Caps" begin
        backend = MemoryBackend(TEST_SCHEMA)
        app = RecollectApp(backend, TEST_SCHEMA; max_row_bytes = 256)
        st = status_payload(app)
        @test st["ok"] == true

        u1 = AuthContext(uid = String(new_id(User)), email = "a@b.c")
        ensure_user!(backend, TEST_SCHEMA, u1)
        code, body = handle_rpc_request(app, Dict("kind" => "mutation", "udfPath" => "create_task", "args" => ["Via RPC"]); auth = u1)
        @test code == 200 && body["ok"] == true && body["result"]["title"] == "Via RPC"

        # Wrong arity MUST return HTTP 400 :invalid_args and NEVER poison app.last_error!
        c_bad0, b_bad0 = handle_rpc_request(app, Dict("kind" => "mutation", "udfPath" => "create_task", "args" => Any[]); auth = u1)
        @test c_bad0 == 400 && b_bad0["errorCode"] == "invalid_args"
        c_bad2, b_bad2 = handle_rpc_request(app, Dict("kind" => "mutation", "udfPath" => "create_task", "args" => ["a", "b"]); auth = u1)
        @test c_bad2 == 400 && b_bad2["errorCode"] == "invalid_args"
        @test app.last_error === nothing
        @test status_payload(app)["ok"] == true

        # auth = :internal blocked on RPC and WS, allowed internally
        @test run_query(backend, TEST_SCHEMA, internal_secret_count).result == 42
        c_int, b_int = handle_rpc_request(app, Dict("kind" => "query", "udfPath" => "internal_secret_count", "args" => Any[]); auth = u1)
        @test c_int == 403 && b_int["errorCode"] == "forbidden"
        ws_int = handle_sync_message!(app.broker, "c_int", Dict(
            "type" => "ModifyQuerySet",
            "modifications" => [Dict("type" => "Add", "queryId" => "qi", "udfPath" => "internal_secret_count", "args" => Any[], "kwargs" => Dict())],
        ); auth = u1)
        @test ws_int["modifications"][1]["type"] == "QueryFailed"
        @test ws_int["modifications"][1]["errorCode"] == "forbidden"

        # max_row_bytes cap rejects oversized row with 413
        c_big, b_big = handle_rpc_request(app, Dict("kind" => "mutation", "udfPath" => "create_task", "args" => [repeat("x", 190)], "kwargs" => Dict("notes" => repeat("y", 150))); auth = u1)
        @test c_big == 413 && b_big["errorCode"] == "row_too_large"
    end

    @testset "7. Wave 2 Adversarial Hardening Regressions" begin
        dt = Dates.DateTime(2026, 12, 4, 15, 30, 45, 123)
        em = EpochMs(dt)
        @test Dates.DateTime(em) == dt

        lo, hi = starts_with_bounds("café")
        @test isvalid(String, lo) && isvalid(String, hi)
        @test lo < hi

        sqli_col = Dict{String, Any}(
            "name" => "x",
            "type" => "str",
            "nullable" => false,
            "has_default" => true,
            "default_sql" => "'a'); DROP TABLE task; --",
            "fk_table" => nothing,
        )
        sqli_mp = MigrationPlan("a", "b", [MigrationOp(:add_column, :safe_expand, "task", Dict{String, Any}("column" => sqli_col), "sqli")], :safe_expand, String[])
        @test_throws RecollectError compile_migration_sql(sqli_mp, :sqlite)

        alter_mp = MigrationPlan("a", "b", [MigrationOp(:alter_column_type, :staged_backfill, "task", Dict{String, Any}("from" => Dict("name" => "x", "type" => "str"), "to" => Dict("name" => "x", "type" => "i64")), "alter")], :staged_backfill, String[])
        @test_throws RecollectError compile_migration_sql(alter_mp, :sqlite)

        backend = MemoryBackend(TEST_SCHEMA)
        app = RecollectApp(backend, TEST_SCHEMA)
        u1 = AuthContext(uid = String(new_id(User)), email = "sec@test.io")
        ensure_user!(backend, TEST_SCHEMA, u1)
        code_kw, body_kw = handle_rpc_request(
            app,
            Dict("kind" => "query", "udfPath" => "list_tasks", "kwargs" => Dict("max_rows_read" => 999999));
            auth = u1,
        )
        @test code_kw == 400 && body_kw["errorCode"] == "unknown_kwarg"

        @test_throws RecollectError lift_value(Bool, "garbage")
        @test Recollect._serialize_query_result(Dict("a" => 1)) == Dict{String, Any}("a" => 1)
        @test Recollect._serialize_query_result(em) == em.ms

        for i in 1:5
            run_mutation(backend, TEST_SCHEMA, create_task, "Item $i"; auth = u1)
        end
        res_p1 = Recollect.backend_with_snapshot(backend) do ver
            ctx = QueryCtx(backend, TEST_SCHEMA, u1, ver, now_utc_ms(), ReadSet(), 0, 5000)
            paginate(ctx, Task, :by_owner; eq = (Id{User}(u1.uid),), order = :asc, limit = 2)
        end
        @test length(res_p1.items) == 2 && res_p1.has_more && res_p1.next_cursor !== nothing
        res_p2 = Recollect.backend_with_snapshot(backend) do ver
            ctx = QueryCtx(backend, TEST_SCHEMA, u1, ver, now_utc_ms(), ReadSet(), 0, 5000)
            paginate(ctx, Task, :by_owner; eq = (Id{User}(u1.uid),), cursor = res_p1.next_cursor, order = :asc, limit = 2)
        end
        @test length(res_p2.items) == 2
        @test isempty(intersect([t.id for t in res_p1.items], [t.id for t in res_p2.items]))

        t1 = res_p1.items[1]
        @test_throws RecollectError begin
            mctx = MutationCtx(backend, TEST_SCHEMA, u1, Int64(0), now_utc_ms(), ReadSet(), WriteSet(), Dict{Tuple{String, String}, Union{Nothing, Dict{String, Any}}}(), 0, 100, 100)
            patch!(mctx, t1; nonexistent_col = "x")
        end

        stale_ver = Int64(0)
        backend.min_retained_seq = Int64(5)
        rs = ReadSet()
        push!(rs.entries, ReadEntry("task", "pk", Any[t1.id.val], nothing, nothing))
        ws = WriteSet()
        @test_throws OccConflictError Recollect.backend_commit_occ(backend, TEST_SCHEMA, stale_ver, rs, ws)
    end

    @testset "8. Cross-Backend Conformance (Memory + SQLite [+ Postgres])" begin
        run_backend_conformance_tests((schema; changelog_retention = 2048) -> MemoryBackend(schema; changelog_retention = changelog_retention), "MemoryBackend")
        run_backend_conformance_tests((schema; changelog_retention = 2048) -> Recollect.sqlite_backend(":memory:", schema; changelog_retention = changelog_retention), "SQLiteBackend")
        if haskey(ENV, "RECOLLECT_TEST_PG_DSN") && !isempty(strip(ENV["RECOLLECT_TEST_PG_DSN"]))
            pg_dsn = strip(ENV["RECOLLECT_TEST_PG_DSN"])
            run_backend_conformance_tests((schema; changelog_retention = 2048) -> begin
                b = Recollect.postgres_backend(pg_dsn, schema; changelog_retention = changelog_retention)
                Postgres.with_connection(b.pool) do conn
                    Postgres.DBInterface.execute(conn, "TRUNCATE TABLE conf_record, conf_owner, _recollect_changelog CASCADE;")
                    Postgres.DBInterface.execute(conn, "UPDATE _recollect_meta SET val = '0' WHERE key IN ('commit_ver', 'min_retained_seq');")
                end
                b
            end, "PostgresBackend")
        end
    end

    @testset "9. RecollectClient RPC Lifting & Error Handling" begin
        backend = MemoryBackend(TEST_SCHEMA)
        app = RecollectApp(backend, TEST_SCHEMA)
        u1 = AuthContext(uid = String(new_id(User)), email = "cli@test.io")
        ensure_user!(backend, TEST_SCHEMA, u1)
        t1 = run_mutation(backend, TEST_SCHEMA, create_task, "Client Task 1"; auth = u1).result
        t2 = run_mutation(backend, TEST_SCHEMA, create_task, "Client Task 2"; auth = u1).result

        @query auth = :public function rpc_get_opt(ctx::QueryCtx, id::Id{Task})::Union{Task, Nothing}
            return get(ctx, Task, id)
        end
        @query auth = :public function rpc_page(ctx::QueryCtx, owner_id::Id{User}; cursor::Union{String, Nothing} = nothing)::PageResult{Task}
            return paginate(ctx, Task, :by_owner; eq = (owner_id,), cursor = cursor, order = :asc, limit = 1)
        end
        @query auth = :public function rpc_many(ctx::QueryCtx, ids::Vector{Id{Task}})::Vector{Union{Nothing, Task}}
            return get_many(ctx, Task, ids)
        end

        srv = Sockets.listen(ip"127.0.0.1", 0)
        _, port = Sockets.getsockname(srv)
        srv_running = Ref(true)
        srv_task = @async begin
            while srv_running[]
                sock = try
                    Sockets.accept(srv)
                catch
                    break
                end
                @async try
                    req_line = readline(sock)
                    clen = 0
                    while true
                        ln = readline(sock)
                        isempty(ln) && break
                        parts = split(ln, ":"; limit = 2)
                        if length(parts) == 2 && lowercase(strip(parts[1])) == "content-length"
                            clen = parse(Int, strip(parts[2]))
                        end
                    end
                    raw_body = clen > 0 ? String(read(sock, clen)) : "{}"
                    payload = JSON.parse(raw_body)
                    st, resp_body = handle_rpc_request(app, payload; auth = u1)
                    json_out = JSON.json(resp_body)
                    write(sock, "HTTP/1.1 $st OK\r\nContent-Type: application/json\r\nContent-Length: $(ncodeunits(json_out))\r\nConnection: close\r\n\r\n$json_out")
                catch
                finally
                    try close(sock) catch end
                end
            end
        end

        try
            cli = RecollectClient("http://127.0.0.1:$port")
            # Union{Task, Nothing}: present and missing
            got1 = call_query(cli, :rpc_get_opt, t1.id; return_type = Union{Task, Nothing})
            @test got1 isa Task && got1.id == t1.id
            got_miss = call_query(cli, :rpc_get_opt, new_id(Task); return_type = Union{Task, Nothing})
            @test got_miss === nothing

            # PageResult{Task}
            pg1 = call_query(cli, :rpc_page, Id{User}(u1.uid); return_type = PageResult{Task})
            @test pg1 isa PageResult{Task} && length(pg1.items) == 1 && pg1.has_more && pg1.next_cursor !== nothing
            pg2 = call_query(cli, :rpc_page, Id{User}(u1.uid); cursor = pg1.next_cursor, return_type = PageResult{Task})
            @test pg2 isa PageResult{Task} && length(pg2.items) == 1 && !pg2.has_more && pg2.items[1].id != pg1.items[1].id

            # Vector{Union{Nothing, Task}}
            many_res = call_query(cli, :rpc_many, [t2.id, new_id(Task), t1.id]; return_type = Vector{Union{Nothing, Task}})
            @test length(many_res) == 3 && many_res[1].id == t2.id && many_res[2] === nothing && many_res[3].id == t1.id

            # Action + Arity 400 error propagation
            @test call_action(cli, :summarize_open_tasks; return_type = String) == "Open tasks: 2"
            err_400 = try
                call_mutation(cli, :create_task)
                nothing
            catch e
                e
            end
            @test err_400 isa RecollectError && err_400.code === :invalid_args && err_400.status == 400
        finally
            srv_running[] = false
            try close(srv) catch end
        end
    end

    @testset "10. RecollectWasmExt Edge Bundle & allow_destructive Propagation" begin
        @test Base.get_extension(Recollect, :RecollectWasmExt) !== nothing
        edge_fn(a::Int64, b::Int64)::Int64 = a + b
        mktempdir() do out
            s1 = Recollect.Schema(MigV1Mod.MigItem)
            b1 = Recollect.compile_edge_bundle(s1, [(:edge_fn, edge_fn, (Int64, Int64), "query", "public")], out)
            @test isfile(joinpath(out, "edge_fn.wasm"))
            @test read(joinpath(out, "edge_fn.wasm"))[1:4] == UInt8[0x00, 0x61, 0x73, 0x6d]
            @test b1["format_version"] == 1

            # Destructive migration blocked by default
            s_empty = Recollect.Schema()
            @test_throws RecollectError Recollect.compile_edge_bundle(s_empty, Any[], out; prev_snapshot = schema_to_dict(s1))

            # allow_destructive = true propagates per-op "allow_destructive" => true
            b2 = Recollect.compile_edge_bundle(s_empty, Any[], out; prev_snapshot = schema_to_dict(s1), allow_destructive = true)
            ops = b2["migration"]["ops"]
            @test length(ops) == 1
            @test ops[1]["kind"] == "drop_table"
            @test ops[1]["allow_destructive"] === true
        end
    end

    @testset "11. RecollectTherapyExt WS Chunking, Locking, Origin, & Island Compilation" begin
        ext = Base.get_extension(Recollect, :RecollectTherapyExt)
        @test ext !== nothing

        # Verify client JS invariants: <=32 chunking in flushMods & onopen, stale endVersion drop, jitter + online
        js = ext.recollect_client_js()
        @test occursin("splice(0, 32)", js)
        @test occursin("i += 32", js)
        @test occursin("msg.endVersion < lastSeq", js)
        @test occursin("addEventListener('online'", js)
        @test occursin("Math.random()", js)

        # Verify Origin enforcement (reject empty WS origin by default; allow opt-in allowed_origins)
        req_no_origin = (headers = ["Host" => "127.0.0.1:8090"],)
        @test ext._is_allowed_origin(req_no_origin; allow_empty = false) == false
        @test ext._is_allowed_origin(req_no_origin; allow_empty = true) == true
        req_good = (headers = ["Host" => "127.0.0.1:8090", "Origin" => "http://127.0.0.1:8090"],)
        @test ext._is_allowed_origin(req_good; allow_empty = false) == true
        req_cross = (headers = ["Host" => "127.0.0.1:8090", "Origin" => "https://app.example.com"],)
        @test ext._is_allowed_origin(req_cross; allow_empty = false) == false
        @test ext._is_allowed_origin(req_cross; allow_empty = false, allowed_origins = ["https://app.example.com"]) == true

        # Verify >32 subscription chunked reconnect on SyncBroker + concurrent locked sends
        backend = MemoryBackend(TEST_SCHEMA)
        broker = SyncBroker(backend, TEST_SCHEMA)
        u1 = AuthContext(uid = String(new_id(User)), email = "ws@test.io")
        ensure_user!(backend, TEST_SCHEMA, u1)
        ws_sent = String[]
        register_client!(broker, "c_chunk", f -> push!(ws_sent, f); auth = u1)

        mods_35 = [Dict("type" => "Add", "queryId" => "q$i", "udfPath" => "public_task_count", "args" => [u1.uid], "kwargs" => Dict()) for i in 1:35]
        # >32 in a single frame is rejected
        err_frame = handle_sync_message!(broker, "c_chunk", Dict("type" => "ModifyQuerySet", "modifications" => mods_35); auth = u1)
        @test err_frame["type"] == "Error" && err_frame["errorCode"] == "too_many_modifications"
        # Chunked into <=32 batches succeeds up to 64 subs
        r_a = handle_sync_message!(broker, "c_chunk", Dict("type" => "ModifyQuerySet", "modifications" => mods_35[1:32]); auth = u1)
        r_b = handle_sync_message!(broker, "c_chunk", Dict("type" => "ModifyQuerySet", "modifications" => mods_35[33:35]); auth = u1)
        @test r_a["type"] == "Transition" && r_b["type"] == "Transition"
        @test length(broker.subs["c_chunk"]) == 35

        # Concurrent send_to_client! + broadcast_changes! stay thread-safe under send_locks
        @sync begin
            for i in 1:10
                Threads.@spawn begin
                    Recollect.send_to_client!(broker, "c_chunk", JSON.json(Dict("type" => "Pong", "n" => i)))
                    run_mutation(backend, TEST_SCHEMA, create_task, "Conc $i"; auth = u1)
                end
            end
        end
        @test length(ws_sent) == 10

        # Verify bounded _QUERY_BINDINGS / _MUTATION_BINDINGS (never leaks unboundedly across SSR)
        for _ in 1:2100
            Recollect.use_query(Vector{IslandNote}, list_island_notes)
            Recollect.use_mutation(save_island_note)
        end
        @test length(ext._QUERY_BINDINGS) <= ext._MAX_BINDINGS
        @test length(ext._MUTATION_BINDINGS) <= ext._MAX_BINDINGS

        # Verify pull-cursor codegen for Enum, JSONValue, Vector{UInt8}, PageResult, and reactive hydrate JS
        ex_enum = ext._pull_field_expr(IslandTier, Int32(2), :_r)
        @test occursin("IslandTier", string(ex_enum))
        ex_json = ext._pull_field_expr(JSONValue{IslandMeta}, Int32(3), :_r)
        @test occursin("_rc_j_open", string(ex_json))
        ex_bytes = ext._pull_field_expr(Vector{UInt8}, Int32(4), :_r)
        @test occursin("_rc_pull_bytes", string(ex_bytes))

        # Regression test: Recollect.Id{T}(s) must compile cleanly under WasmTarget without dynamic Type formatting
        function _test_id_ctor(s::String)::Int64
            id = Recollect.Id{Task}(s)
            return Int64(ncodeunits(id.val))
        end
        id_wasm = WasmTarget.compile(_test_id_ctor, (String,); optimize = false)
        @test id_wasm[1:4] == UInt8[0x00, 0x61, 0x73, 0x6d]

        # Regression test: Dates.TimeType subtypes (including Postgres Durations.Timestamp) lift cleanly to EpochMs
        @test Recollect.lift_value(EpochMs, Dates.Date(2026, 12, 5)) == EpochMs(Dates.DateTime(2026, 12, 5))
        @test Recollect.lift_value(EpochMs, Dates.DateTime(2026, 12, 5, 10, 0, 0, 123)).ms == EpochMs(Dates.DateTime(2026, 12, 5, 10, 0, 0, 123)).ms

        # Regression test: destructive table drops emit children before FK parents and CASCADE on Postgres
        prev_fk_snap = Recollect.schema_to_dict(TEST_SCHEMA) # Task has FK owner_id -> User
        empty_schema = Recollect.Schema()
        mp_drop = Recollect.plan(empty_schema; prev_snapshot = prev_fk_snap)
        drop_ops = [op.table for op in mp_drop.ops if op.kind === :drop_table]
        @test findfirst(==("task"), drop_ops) < findfirst(==("user"), drop_ops)
        pg_drop_sql = Recollect.compile_migration_sql(mp_drop, :postgres; allow_destructive = true)
        @test any(s -> s == "DROP TABLE IF EXISTS \"task\" CASCADE;", pg_drop_sql)
        @test any(s -> s == "DROP TABLE IF EXISTS \"user\" CASCADE;", pg_drop_sql)
        @test findfirst(s -> occursin("\"task\"", s), pg_drop_sql) < findfirst(s -> occursin("\"user\"", s), pg_drop_sql)

        # Verify mount! + HostExtension + Therapy.compile_island WasmGC compilation when Therapy HostExtension is active
        rapp = RecollectApp(backend, TEST_SCHEMA)
        tapp = Therapy.App(; title = "Ext Compile Test")
        Recollect.mount!(tapp, rapp)
        if isdefined(Therapy, :HostExtension) && isdefined(Therapy, :compile_island)
            out_isl = Therapy.compile_island(:TestRecollectIsland; optimize_wasm = false)
            @test !isempty(out_isl.wasm_bytes)
            @test out_isl.wasm_bytes[1:4] == UInt8[0x00, 0x61, 0x73, 0x6d]
            @test occursin("window.__recollect.subscribe", out_isl.js)
            @test occursin("only_pro", out_isl.js)
            @test occursin("_rcRefresh", out_isl.js)
        end
    end

    @testset "Action-only Secrets Guardrail" begin
        b = MemoryBackend(TEST_SCHEMA)
        @action auth = :public function _test_action_secret(ctx::ActionCtx)::String
            s = secret(ctx, "RECOLLECT_TEST_API_KEY")
            @test !occursin("live-key-xyz", string(s))
            @test !occursin("live-key-xyz", repr(s))
            res = with_secret(v -> "len=" * string(length(v)), s)
            shred!(s)
            @test is_shredded(s)
            @test_throws RecollectError reveal(s)
            return res
        end
        @query auth = :public function _test_query_secret(ctx::QueryCtx)::String
            s = secret(ctx, "RECOLLECT_TEST_API_KEY")
            return reveal(s)
        end
        @mutation auth = :public function _test_mut_secret(ctx::MutationCtx)::String
            s = secret(ctx, "RECOLLECT_TEST_API_KEY")
            return reveal(s)
        end
        @action auth = :public function _test_missing_sec(ctx::ActionCtx)::String
            return reveal(secret(ctx, "RECOLLECT_MISSING_KEY"))
        end

        withenv("RECOLLECT_TEST_API_KEY" => "live-key-xyz") do
            @test run_action(b, TEST_SCHEMA, _test_action_secret) == "len=12"
            err_q = try; run_query(b, TEST_SCHEMA, _test_query_secret); nothing; catch e; e; end
            @test err_q isa RecollectError && err_q.code === :secret_forbidden_in_tx
            err_m = try; run_mutation(b, TEST_SCHEMA, _test_mut_secret); nothing; catch e; e; end
            @test err_m isa RecollectError && err_m.code === :secret_forbidden_in_tx
        end

        withenv("RECOLLECT_MISSING_KEY" => nothing) do
            err_miss = try; run_action(b, TEST_SCHEMA, _test_missing_sec); nothing; catch e; e; end
            @test err_miss isa RecollectError && err_miss.code === :missing_secret
        end

        # Secrets cannot be persisted into DB columns or serialized over RPC/WebSocket
        sv = SecretValue("TOKEN", "do-not-leak")
        buf = Base.SecretBuffer("do-not-leak-buf")
        @test_throws RecollectError lower_value(sv, :sqlite)
        @test_throws RecollectError lower_value(buf, :postgres)
        @test_throws RecollectError Recollect._serialize_query_result(sv)
        @test_throws RecollectError Recollect._serialize_query_result(Dict("nested" => [sv]))
        @test_throws RecollectError Recollect._serialize_query_result(buf)
        shred!(sv)
        Base.shred!(buf)
    end
end

@testset "Aqua.jl Package Quality" begin
    Aqua.test_all(Recollect)
end
