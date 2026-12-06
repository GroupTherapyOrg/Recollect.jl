# Shared parameterized backend conformance test suite (Memory == SQLite == Postgres).

@enum ConfPriority::Int32 PRIO_LOW=0 PRIO_MED=1 PRIO_HIGH=2

struct ConfMeta
    tags::Vector{String}
    score::Int64
end
Base.:(==)(a::ConfMeta, b::ConfMeta) = a.tags == b.tags && a.score == b.score

@table struct ConfOwner
    id::Id{ConfOwner}
    handle::String
    active::Bool = true
    @unique by_handle (handle,)
end

@table struct ConfRecord
    id::Id{ConfRecord}
    owner_id::Id{ConfOwner}
    title::String
    flag::Bool = false
    count_i32::Int32 = Int32(0)
    count_i64::Int64 = Int64(0)
    weight::Float64 = 0.0
    prio::ConfPriority = PRIO_MED
    happened_at::EpochMs = EpochMs(0)
    payload::Union{Vector{UInt8}, Nothing} = nothing
    meta::Union{JSONValue{ConfMeta}, Nothing} = nothing
    opt_label::Union{String, Nothing} = nothing
    opt_rank::Union{Int32, Nothing} = nothing

    @index by_owner_title (owner_id, title)
    @index by_owner_rank (owner_id, opt_rank)
    @index by_owner_ts (owner_id, happened_at)
end

const CONF_SCHEMA = Recollect.Schema(ConfOwner, ConfRecord)

@mutation auth = :public function conf_add_owner(ctx::MutationCtx, handle::String)::ConfOwner
    return insert!(ctx, ConfOwner; handle = handle)
end

@mutation auth = :public function conf_del_owner(ctx::MutationCtx, id::Id{ConfOwner})::Nothing
    return delete!(ctx, ConfOwner, id)
end

@mutation auth = :public function conf_add_record(
    ctx::MutationCtx,
    owner_id::Id{ConfOwner},
    title::String;
    flag::Bool = false,
    count_i32::Int32 = Int32(0),
    count_i64::Int64 = Int64(0),
    weight::Float64 = 1.5,
    prio::ConfPriority = PRIO_MED,
    happened_at::EpochMs = EpochMs(1700000000123),
    payload::Union{Vector{UInt8}, Nothing} = nothing,
    meta::Union{JSONValue{ConfMeta}, Nothing} = nothing,
    opt_label::Union{String, Nothing} = nothing,
    opt_rank::Union{Int32, Nothing} = nothing,
)::ConfRecord
    return insert!(
        ctx,
        ConfRecord;
        owner_id = owner_id,
        title = title,
        flag = flag,
        count_i32 = count_i32,
        count_i64 = count_i64,
        weight = weight,
        prio = prio,
        happened_at = happened_at,
        payload = payload,
        meta = meta,
        opt_label = opt_label,
        opt_rank = opt_rank,
    )
end

@mutation auth = :public function conf_patch_record(
    ctx::MutationCtx,
    id::Id{ConfRecord};
    title::Union{String, Nothing} = nothing,
    flag::Union{Bool, Nothing} = nothing,
    happened_at::Union{EpochMs, Nothing} = nothing,
    payload::Union{Vector{UInt8}, Nothing} = nothing,
)::ConfRecord
    r = get!(ctx, ConfRecord, id)
    if title !== nothing
        r = patch!(ctx, r; title = title)
    end
    if flag !== nothing
        r = patch!(ctx, r; flag = flag)
    end
    if happened_at !== nothing
        r = patch!(ctx, r; happened_at = happened_at)
    end
    if payload !== nothing
        r = patch!(ctx, r; payload = payload)
    end
    return r
end

@mutation auth = :public function conf_replace_record(ctx::MutationCtx, row::ConfRecord)::ConfRecord
    return replace!(ctx, row)
end

@mutation auth = :public function conf_delete_record(ctx::MutationCtx, id::Id{ConfRecord})::Nothing
    return delete!(ctx, ConfRecord, id)
end

@mutation auth = :public function conf_ryow_under_limit(ctx::MutationCtx, owner_id::Id{ConfOwner}, del_ids::Vector{Id{ConfRecord}})::Vector{ConfRecord}
    for did in del_ids
        delete!(ctx, ConfRecord, did)
    end
    return query(ctx, ConfRecord, :by_owner_title; eq = (owner_id,), order = :asc, limit = 2)
end

@query auth = :public function conf_list_by_title(ctx::QueryCtx, owner_id::Id{ConfOwner}; order::Symbol = :asc, limit::Int = 100)::Vector{ConfRecord}
    return query(ctx, ConfRecord, :by_owner_title; eq = (owner_id,), order = order, limit = limit)
end

@query auth = :public function conf_list_by_ts(ctx::QueryCtx, owner_id::Id{ConfOwner}; order::Symbol = :asc, limit::Int = 100)::Vector{ConfRecord}
    return query(ctx, ConfRecord, :by_owner_ts; eq = (owner_id,), order = order, limit = limit)
end

@query auth = :public function conf_helpers_check(ctx::QueryCtx, owner_id::Id{ConfOwner}, ids::Vector{Id{ConfRecord}})
    n = count(ctx, ConfRecord, :by_owner_title; eq = (owner_id,))
    ex = exists(ctx, ConfRecord, :by_owner_title; eq = (owner_id,))
    fst = first(ctx, ConfRecord, :by_owner_title; eq = (owner_id,), order = :asc)
    many = get_many(ctx, ConfRecord, ids)
    return (n = n, ex = ex, fst = fst, many = many)
end

@mutation auth = :public function conf_ryow_count_check(ctx::MutationCtx, owner_id::Id{ConfOwner}, del_id::Id{ConfRecord})::Tuple{Int, Bool}
    c0 = count(ctx, ConfRecord, :by_owner_title; eq = (owner_id,))
    insert!(ctx, ConfRecord; owner_id = owner_id, title = "zzz-temp")
    delete!(ctx, ConfRecord, del_id)
    c1 = count(ctx, ConfRecord, :by_owner_title; eq = (owner_id,))
    ex_del = exists(ctx, ConfRecord, del_id)
    # Keep total consistent after check
    return (c1 - c0, ex_del)
end

@action auth = :public function conf_action_add(ctx::ActionCtx, owner_id::Id{ConfOwner}, title::String)::ConfRecord
    return run_mutation(ctx, conf_add_record, owner_id, title)
end

function run_backend_conformance_tests(make_backend::Function, name::AbstractString)
    @testset "Conformance Suite: $name" begin
        @testset "All column types roundtrip + helpers" begin
            b = make_backend(CONF_SCHEMA; changelog_retention = 2048)
            o1 = run_mutation(b, CONF_SCHEMA, conf_add_owner, "alice_$(new_id(ConfOwner).val)").result
            o2 = run_mutation(b, CONF_SCHEMA, conf_add_owner, "bob_$(new_id(ConfOwner).val)").result

            bytes_v = UInt8[0x00, 0x01, 0x7f, 0xff, 0x42]
            ts_v = EpochMs(Int64(1700000000789))
            meta_v = JSONValue(ConfMeta(["julia", "db"], Int64(9007199254740993)))
            r1 = run_mutation(
                b, CONF_SCHEMA, conf_add_record, o1.id, "alpha";
                flag = true,
                count_i32 = Int32(-42),
                count_i64 = Int64(9007199254740995),
                weight = 3.25,
                prio = PRIO_HIGH,
                happened_at = ts_v,
                payload = bytes_v,
                meta = meta_v,
                opt_label = "present",
                opt_rank = Int32(10),
            ).result

            r2 = run_mutation(
                b, CONF_SCHEMA, conf_add_record, o1.id, "beta";
                flag = false,
                count_i32 = Int32(7),
                count_i64 = Int64(-9),
                weight = -0.5,
                prio = PRIO_LOW,
                happened_at = EpochMs(Int64(1700000000000)),
                payload = nothing,
                meta = nothing,
                opt_label = nothing,
                opt_rank = nothing,
            ).result

            fetched = Recollect.backend_with_snapshot(b) do ver
                ctx = QueryCtx(b, CONF_SCHEMA, nothing, ver, now_utc_ms(), ReadSet(), 0, 5000)
                get(ctx, ConfRecord, r1.id)
            end
            @test fetched !== nothing
            @test fetched.id == r1.id
            @test fetched.owner_id == o1.id
            @test fetched.title == "alpha"
            @test fetched.flag === true
            @test fetched.count_i32 === Int32(-42)
            @test fetched.count_i64 === Int64(9007199254740995)
            @test fetched.weight === 3.25
            @test fetched.prio === PRIO_HIGH
            @test fetched.happened_at == ts_v
            @test fetched.payload == bytes_v
            @test fetched.meta == meta_v
            @test fetched.opt_label == "present"
            @test fetched.opt_rank === Int32(10)

            missing_id = new_id(ConfRecord)
            helpers = run_query(b, CONF_SCHEMA, conf_helpers_check, o1.id, [r2.id, missing_id, r1.id]).result
            @test helpers.n == 2
            @test helpers.ex === true
            @test helpers.fst !== nothing && helpers.fst.id == r1.id
            @test length(helpers.many) == 3
            @test helpers.many[1] !== nothing && helpers.many[1].id == r2.id
            @test helpers.many[2] === nothing
            @test helpers.many[3] !== nothing && helpers.many[3].id == r1.id

            # Empty owner helper checks
            empty_h = run_query(b, CONF_SCHEMA, conf_helpers_check, o2.id, Id{ConfRecord}[]).result
            @test empty_h.n == 0
            @test empty_h.ex === false
            @test empty_h.fst === nothing
            @test isempty(empty_h.many)

            # patch!, replace!, delete!, and same-tx read-your-writes
            patched = run_mutation(b, CONF_SCHEMA, conf_patch_record, r1.id; title = "alpha-2", flag = false).result
            @test patched.title == "alpha-2" && patched.flag === false

            replaced_in = ConfRecord(
                r2.id, o1.id, "beta-2", true, Int32(8), Int64(88), 2.5, PRIO_HIGH,
                EpochMs(Int64(1700000001000)), UInt8[0x09, 0x0a], nothing, "lbl", Int32(20),
            )
            replaced = run_mutation(b, CONF_SCHEMA, conf_replace_record, replaced_in).result
            @test replaced.title == "beta-2" && replaced.payload == UInt8[0x09, 0x0a]

            ryow_delta, ex_del = run_mutation(b, CONF_SCHEMA, conf_ryow_count_check, o1.id, r1.id).result
            @test ryow_delta == 0
            @test ex_del === false

            # Read-your-writes under LIMIT after deleting first 2 rows
            r3 = run_mutation(b, CONF_SCHEMA, conf_add_record, o1.id, "gamma").result
            r4 = run_mutation(b, CONF_SCHEMA, conf_add_record, o1.id, "delta").result
            ryow_rows = run_mutation(b, CONF_SCHEMA, conf_ryow_under_limit, o1.id, [r1.id, r2.id]).result
            @test length(ryow_rows) == 2

            run_mutation(b, CONF_SCHEMA, conf_delete_record, r3.id)
            run_mutation(b, CONF_SCHEMA, conf_delete_record, r4.id)
            after_del = Recollect.backend_with_snapshot(b) do ver
                ctx = QueryCtx(b, CONF_SCHEMA, nothing, ver, now_utc_ms(), ReadSet(), 0, 5000)
                get(ctx, ConfRecord, r3.id)
            end
            @test after_del === nothing
        end

        @testset "Foreign keys & @unique constraints" begin
            b = make_backend(CONF_SCHEMA; changelog_retention = 2048)
            o1 = run_mutation(b, CONF_SCHEMA, conf_add_owner, "fk_owner_$(new_id(ConfOwner).val)").result

            # Insert child with nonexistent FK MUST fail with :foreign_key_violation (409)
            bad_owner = new_id(ConfOwner)
            fk_err = try
                run_mutation(b, CONF_SCHEMA, conf_add_record, bad_owner, "orphan")
                nothing
            catch e
                e
            end
            @test fk_err isa RecollectError && fk_err.code === :foreign_key_violation && fk_err.status == 409

            # Unique constraint violation MUST fail with :unique_violation (409)
            uniq_err = try
                run_mutation(b, CONF_SCHEMA, conf_add_owner, o1.handle)
                nothing
            catch e
                e
            end
            @test uniq_err isa RecollectError && uniq_err.code === :unique_violation && uniq_err.status == 409

            # Deleting referenced parent MUST fail with :foreign_key_violation (409)
            child = run_mutation(b, CONF_SCHEMA, conf_add_record, o1.id, "held").result
            del_err = try
                run_mutation(b, CONF_SCHEMA, conf_del_owner, o1.id)
                nothing
            catch e
                e
            end
            @test del_err isa RecollectError && del_err.code === :foreign_key_violation && del_err.status == 409

            # Deleting child then parent succeeds
            run_mutation(b, CONF_SCHEMA, conf_delete_record, child.id)
            run_mutation(b, CONF_SCHEMA, conf_del_owner, o1.id)
        end

        @testset "paginate() >20-row tie groups + Unicode + NULLS FIRST/LAST parity" begin
            b = make_backend(CONF_SCHEMA; changelog_retention = 2048)
            o1 = run_mutation(b, CONF_SCHEMA, conf_add_owner, "pag_owner_$(new_id(ConfOwner).val)").result
            same_ts = EpochMs(Int64(1700000005000))
            same_title = "café-tie-🚀"

            # Insert 25 identical tie rows (exceeds old limit+17 ceiling!)
            expected_ids = String[]
            for _ in 1:25
                rec = run_mutation(b, CONF_SCHEMA, conf_add_record, o1.id, same_title; happened_at = same_ts).result
                push!(expected_ids, rec.id.val)
            end

            for ord in (:asc, :desc)
                seen = String[]
                cur = nothing
                pages = 0
                while true
                    pg = Recollect.backend_with_snapshot(b) do ver
                        ctx = QueryCtx(b, CONF_SCHEMA, nothing, ver, now_utc_ms(), ReadSet(), 0, 5000)
                        paginate(ctx, ConfRecord, :by_owner_title; eq = (o1.id,), cursor = cur, order = ord, limit = 4)
                    end
                    append!(seen, [x.id.val for x in pg.items])
                    pages += 1
                    pages < 20 || error("infinite pagination loop detected")
                    pg.has_more || break
                    @test pg.next_cursor !== nothing
                    cur = pg.next_cursor
                end
                @test length(seen) == 25
                @test length(unique(seen)) == 25
                @test seen == (ord === :asc ? sort(expected_ids) : sort(expected_ids; rev = true))
            end

            # Timestamp tie group pagination on :desc (previously returned nothing upper bound)
            seen_ts = String[]
            cur = nothing
            while true
                pg = Recollect.backend_with_snapshot(b) do ver
                    ctx = QueryCtx(b, CONF_SCHEMA, nothing, ver, now_utc_ms(), ReadSet(), 0, 5000)
                    paginate(ctx, ConfRecord, :by_owner_ts; eq = (o1.id,), cursor = cur, order = :desc, limit = 6)
                end
                append!(seen_ts, [x.id.val for x in pg.items])
                pg.has_more || break
                cur = pg.next_cursor
            end
            @test seen_ts == sort(expected_ids; rev = true)

            # NULLS FIRST (:asc) vs NULLS LAST (:desc) parity across pages
            o_null = run_mutation(b, CONF_SCHEMA, conf_add_owner, "null_owner_$(new_id(ConfOwner).val)").result
            n1 = run_mutation(b, CONF_SCHEMA, conf_add_record, o_null.id, "n1"; opt_rank = nothing).result
            v10 = run_mutation(b, CONF_SCHEMA, conf_add_record, o_null.id, "v10"; opt_rank = Int32(10)).result
            n2 = run_mutation(b, CONF_SCHEMA, conf_add_record, o_null.id, "n2"; opt_rank = nothing).result
            v5 = run_mutation(b, CONF_SCHEMA, conf_add_record, o_null.id, "v5"; opt_rank = Int32(5)).result

            # ASC: NULLS FIRST -> [n1, n2, v5, v10]
            asc_ids = String[]
            cur = nothing
            while true
                pg = Recollect.backend_with_snapshot(b) do ver
                    ctx = QueryCtx(b, CONF_SCHEMA, nothing, ver, now_utc_ms(), ReadSet(), 0, 5000)
                    paginate(ctx, ConfRecord, :by_owner_rank; eq = (o_null.id,), cursor = cur, order = :asc, limit = 1)
                end
                append!(asc_ids, [x.id.val for x in pg.items])
                pg.has_more || break
                cur = pg.next_cursor
            end
            @test asc_ids == [n1.id.val, n2.id.val, v5.id.val, v10.id.val]

            # DESC: NULLS LAST -> [v10, v5, n2, n1]
            desc_ids = String[]
            cur = nothing
            while true
                pg = Recollect.backend_with_snapshot(b) do ver
                    ctx = QueryCtx(b, CONF_SCHEMA, nothing, ver, now_utc_ms(), ReadSet(), 0, 5000)
                    paginate(ctx, ConfRecord, :by_owner_rank; eq = (o_null.id,), cursor = cur, order = :desc, limit = 1)
                end
                append!(desc_ids, [x.id.val for x in pg.items])
                pg.has_more || break
                cur = pg.next_cursor
            end
            @test desc_ids == [v10.id.val, v5.id.val, n2.id.val, n1.id.val]
        end

        @testset "OCC EpochMs/Vector{UInt8}, changelog pruning, & SyncBroker + @action" begin
            b = make_backend(CONF_SCHEMA; changelog_retention = 4)
            o1 = run_mutation(b, CONF_SCHEMA, conf_add_owner, "occ_owner_$(new_id(ConfOwner).val)").result
            o2 = run_mutation(b, CONF_SCHEMA, conf_add_owner, "occ_other_$(new_id(ConfOwner).val)").result

            t_target = EpochMs(Int64(1700000099123))
            rec = run_mutation(b, CONF_SCHEMA, conf_add_record, o1.id, "occ-row"; happened_at = t_target, payload = UInt8[0xaa, 0xbb]).result

            # Snapshot before concurrent EpochMs update: ReadSet ranges over o1's by_owner_ts
            v_snap = Recollect.backend_version(b)
            rs_ts = ReadSet()
            dialect = Recollect.backend_dialect(b)
            push!(rs_ts.entries, ReadEntry(
                "conf_record",
                "by_owner_ts",
                Any[Recollect.lower_value(o1.id, dialect)],
                Recollect.lower_value(EpochMs(Int64(1700000099000)), dialect),
                Recollect.lower_value(EpochMs(Int64(1700000100000)), dialect),
            ))
            # Concurrent commit modifies happened_at inside range -> MUST trigger OccConflictError
            run_mutation(b, CONF_SCHEMA, conf_patch_record, rec.id; happened_at = EpochMs(Int64(1700000099500)))
            ws = WriteSet()
            push!(ws.ops, WriteOp(:patch, "conf_record", rec.id.val, Dict{String, Any}("title" => "stale-write")))
            @test_throws OccConflictError Recollect.backend_commit_occ(b, CONF_SCHEMA, v_snap, rs_ts, ws)

            # Non-overlapping commit on o2 succeeds cleanly
            v_snap2 = Recollect.backend_version(b)
            rs_o2 = ReadSet()
            push!(rs_o2.entries, ReadEntry("conf_record", "by_owner_ts", Any[Recollect.lower_value(o2.id, dialect)], nothing, nothing))
            run_mutation(b, CONF_SCHEMA, conf_patch_record, rec.id; title = "o1-only")
            ws_o2 = WriteSet()
            new_o2_id = new_id(ConfRecord).val
            dummy_row = Recollect._struct_to_storage_dict(
                CONF_SCHEMA[ConfRecord],
                ConfRecord(Id{ConfRecord}(new_o2_id), o2.id, "o2-row", false, Int32(0), Int64(0), 0.0, PRIO_MED, EpochMs(0), nothing, nothing, nothing, nothing),
                dialect,
            )
            push!(ws_o2.ops, WriteOp(:insert, "conf_record", new_o2_id, dummy_row))
            cver, _ = Recollect.backend_commit_occ(b, CONF_SCHEMA, v_snap2, rs_o2, ws_o2)
            @test cver > v_snap2

            # Bounded changelog pruning (retention = 4): commit 6 more records -> watermark advances -> stale snapshot fails closed
            v_old = Recollect.backend_version(b)
            for k in 1:6
                run_mutation(b, CONF_SCHEMA, conf_add_record, o2.id, "prune-$k")
            end
            rs_any = ReadSet()
            push!(rs_any.entries, ReadEntry("conf_record", "by_owner_title", Any[Recollect.lower_value(o1.id, dialect)], nothing, nothing))
            @test_throws OccConflictError Recollect.backend_commit_occ(b, CONF_SCHEMA, v_old, rs_any, WriteSet())

            # SyncBroker + @action broadcast
            app = RecollectApp(b, CONF_SCHEMA)
            pushed = String[]
            register_client!(app.broker, "c_act", f -> push!(pushed, f))
            init_tr = handle_sync_message!(app.broker, "c_act", Dict(
                "type" => "ModifyQuerySet",
                "modifications" => [Dict("type" => "Add", "queryId" => "q1", "udfPath" => "conf_list_by_title", "args" => [o1.id.val], "kwargs" => Dict())],
            ))
            @test init_tr["type"] == "Transition"
            st, body = handle_rpc_request(app, Dict("kind" => "action", "udfPath" => "conf_action_add", "args" => [o1.id.val, "from-action"]))
            @test st == 200 && body["ok"] == true
            @test length(pushed) == 1
            tr_act = JSON.parse(pushed[1])
            @test tr_act["type"] == "Transition"
            @test any(item -> item["title"] == "from-action", tr_act["modifications"][1]["value"])
        end
    end
end
