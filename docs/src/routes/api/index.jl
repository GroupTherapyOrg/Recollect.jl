# API Reference route (/api/)

function ApiPage()
    sections = [
        ("schema-api", "Schema & Types"),
        ("udf-api", "Macros & Execution"),
        ("query-api", "Query & Mutation Primitives"),
        ("migration-api", "Migrations"),
        ("sync-api", "Sync, Auth & Client"),
    ]

    return PageWithTOC(
        sections,
        Div(
            :class => "space-y-10",
            Div(
                :class => "space-y-3",
                Span(:class => "rc-badge rc-badge-accent", "API Reference"),
                H1(:class => "rc-display text-3xl sm:text-4xl", "Public API"),
                P(
                    :class => "rc-lede",
                    "Complete reference for Recollect.jl v0.1.0 core exports and package extensions.",
                ),
            ),
            Section(
                :id => "schema-api",
                :class => "space-y-3",
                H2(:class => "rc-h2", "Schema & Types"),
                Div(
                    :class => "rc-table-wrap",
                    Table(
                        :class => "rc-table",
                        Thead(Tr(Th("Symbol"), Th("Description"))),
                        Tbody(
                            Tr(Td(Code(:class => "rc-code", "@table struct T ... end")), Td("Declares a Recollect table with typed columns, defaults, @index, and @unique declarations.")),
                            Tr(Td(Code(:class => "rc-code", "Recollect.Schema(T1, T2, ...)")), Td("Validates tables, foreign keys, and indexes into an immutable Schema object.")),
                            Tr(Td(Code(:class => "rc-code", "Id{T} / new_id(T)")), Td("Typed 26-char Crockford Base32 ULIDv7 identifier and monotonic generator.")),
                            Tr(Td(Code(:class => "rc-code", "EpochMs / now_utc_ms()")), Td("UTC millisecond timestamp value type and clock helper.")),
                            Tr(Td(Code(:class => "rc-code", "JSONValue{T}")), Td("Typed structured JSON column wrapper.")),
                            Tr(Td(Code(:class => "rc-code", "RecollectError(code, msg)")), Td("Structured error carrying a symbolic machine code (e.g. :not_found, :forbidden, :conflict, :non_finite_float).")),
                        ),
                    ),
                ),
            ),
            Section(
                :id => "udf-api",
                :class => "space-y-3",
                H2(:class => "rc-h2", "Macros & Execution"),
                Div(
                    :class => "rc-table-wrap",
                    Table(
                        :class => "rc-table",
                        Thead(Tr(Th("Symbol"), Th("Description"))),
                        Tbody(
                            Tr(Td(Code(:class => "rc-code", "@query [auth=...] fn(ctx::QueryCtx, ...)")), Td("Declares a read-only reactive query with tracked ReadSet.")),
                            Tr(Td(Code(:class => "rc-code", "@mutation [auth=...] fn(ctx::MutationCtx, ...)")), Td("Declares an atomic OCC transactional mutation with automatic conflict retries.")),
                            Tr(Td(Code(:class => "rc-code", "@action [auth=...] fn(ctx::ActionCtx, ...)")), Td("Declares a side-effecting action delegating DB work to run_query / run_mutation.")),
                            Tr(Td(Code(:class => "rc-code", "run_query / run_mutation / run_action")), Td("Executes a registered Recollect function against a backend with AuthContext and optional SyncBroker notification.")),
                        ),
                    ),
                ),
            ),
            Section(
                :id => "query-api",
                :class => "space-y-3",
                H2(:class => "rc-h2", "Query & Mutation Primitives"),
                Div(
                    :class => "rc-table-wrap",
                    Table(
                        :class => "rc-table",
                        Thead(Tr(Th("Symbol"), Th("Description"))),
                        Tbody(
                            Tr(Td(Code(:class => "rc-code", "get(ctx, T, id) / get!(ctx, T, id)")), Td("Primary-key point lookup returning Union{T, Nothing} or throwing :not_found.")),
                            Tr(Td(Code(:class => "rc-code", "get_many(ctx, T, ids)")), Td("Batched primary-key read preserving input order.")),
                            Tr(Td(Code(:class => "rc-code", "query(ctx, T, :idx; eq, range, order, limit)")), Td("Index-backed range query with tracked ReadSet.")),
                            Tr(Td(Code(:class => "rc-code", "paginate(ctx, T, :idx; eq, cursor, order, limit)")), Td("SQL tuple keyset pagination returning PageResult(items, next_cursor, has_more).")),
                            Tr(Td(Code(:class => "rc-code", "first / exists / count")), Td("Index-backed single-row, existence, and count helpers.")),
                            Tr(Td(Code(:class => "rc-code", "insert! / patch! / replace! / delete!")), Td("Buffered transactional write operations inside @mutation.")),
                        ),
                    ),
                ),
            ),
            Section(
                :id => "migration-api",
                :class => "space-y-3",
                H2(:class => "rc-h2", "Migrations"),
                Div(
                    :class => "rc-table-wrap",
                    Table(
                        :class => "rc-table",
                        Thead(Tr(Th("Symbol"), Th("Description"))),
                        Tbody(
                            Tr(Td(Code(:class => "rc-code", "Recollect.plan(schema; prev_snapshot)")), Td("Diffs schemas and classifies operations into :safe_expand, :staged_backfill, or :destructive.")),
                            Tr(Td(Code(:class => "rc-code", "Recollect.migrate!(backend, schema; ...)")), Td("Applies safe migrations, records _recollect_migrations, and persists schema_snapshot.")),
                            Tr(Td(Code(:class => "rc-code", "Recollect.schema_snapshot(schema)")), Td("Produces a canonical deterministic schema snapshot dictionary.")),
                            Tr(Td(Code(:class => "rc-code", "Recollect.compile_edge_bundle(...)")), Td("Emits recollect.bundle.json and WasmGC modules via RecollectWasmExt.")),
                        ),
                    ),
                ),
            ),
            Section(
                :id => "sync-api",
                :class => "space-y-3",
                H2(:class => "rc-h2", "Sync, Auth & Client"),
                Div(
                    :class => "rc-table-wrap",
                    Table(
                        :class => "rc-table",
                        Thead(Tr(Th("Symbol"), Th("Description"))),
                        Tbody(
                            Tr(Td(Code(:class => "rc-code", "SyncBroker(backend, schema)")), Td("Deduplicated subscription manager with per-client locked WS sends and Transition coalescing.")),
                            Tr(Td(Code(:class => "rc-code", "AuthContext(; uid, email, role, expires_at)")), Td("Caller identity checked against auth=:required/:public/:internal and token expiry.")),
                            Tr(Td(Code(:class => "rc-code", "revoke_user!(broker, uid)")), Td("Invalidates active subscriptions for uid and sends ReauthRequired.")),
                            Tr(Td(Code(:class => "rc-code", "RecollectApp / Recollect.mount!(app, recollect_app)")), Td("Mounts RPC, WebSockets, and HostExtension on Therapy.jl apps via RecollectTherapyExt.")),
                            Tr(Td(Code(:class => "rc-code", "RecollectClient(base_url; token)")), Td("Zero-HTTP.jl remote Julia client over Downloads.jl (rpc_query, rpc_mutation, rpc_action).")),
                        ),
                    ),
                ),
            ),
        ),
    )
end

ApiPage
