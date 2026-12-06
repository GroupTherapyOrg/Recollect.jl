# Core Guide route (/guide/)

function GuidePage()
    sections = [
        ("types", "Portable Types & Foreign Keys"),
        ("queries", "Index Queries & Keyset Pagination"),
        ("occ", "OCC Transactions & Retries"),
        ("migrations", "Snapshot-Diff Migrations"),
        ("sync", "Reactive SyncBroker & Revocation"),
        ("auth", "Auth Modes & Origin Checks"),
    ]

    return PageWithTOC(
        sections,
        Div(
            :class => "space-y-10",
            Div(
                :class => "space-y-3",
                Span(:class => "rc-badge rc-badge-accent", "Core Guide"),
                H1(:class => "rc-display text-3xl sm:text-4xl", "Architecture & Guarantees"),
                P(
                    :class => "rc-lede",
                    "Every primitive in Recollect.jl obeys the same contract across Memory, SQLite, Postgres, and Cloudflare Durable Object SQLite.",
                ),
            ),
            Section(
                :id => "types",
                :class => "space-y-3",
                H2(:class => "rc-h2", "Portable Types & Foreign Keys"),
                P(
                    :class => "rc-prose",
                    "Recollect.jl restricts table columns to a portable, statically checked universe that maps cleanly to SQLite STRICT tables, Postgres typed columns, JSON wire frames, and WasmGC structs.",
                ),
                Div(
                    :class => "rc-table-wrap",
                    Table(
                        :class => "rc-table",
                        Thead(Tr(Th("Julia Type"), Th("Storage & Semantics"))),
                        Tbody(
                            Tr(Td(Code(:class => "rc-code", "Id{T}")), Td("26-char Crockford Base32 ULIDv7 primary or foreign key. Foreign-key references to other tables are checked on insert/delete across Memory, SQLite, and Postgres.")),
                            Tr(Td(Code(:class => "rc-code", "EpochMs")), Td("Int64 UTC milliseconds since Unix epoch (stored as INTEGER in SQLite, TIMESTAMPTZ in Postgres).")),
                            Tr(Td(Code(:class => "rc-code", "Int32 / Int64 / Float64 / Bool")), Td("Numeric scalars. Non-finite Float64 (NaN, Inf) is rejected fail-closed with RecollectError(:non_finite_float).")),
                            Tr(Td(Code(:class => "rc-code", "String / Vector{UInt8}")), Td("UTF-8 text and raw binary blobs (BLOB / BYTEA, base64-encoded on canonical JSON wire frames).")),
                            Tr(Td(Code(:class => "rc-code", "@enum / JSONValue{T}")), Td("Integer-backed enums and typed structured JSON payloads (TEXT / JSONB).")),
                            Tr(Td(Code(:class => "rc-code", "Union{T, Nothing}")), Td("Explicit nullable columns with SQL NULL parity.")),
                        ),
                    ),
                ),
            ),
            Section(
                :id => "queries",
                :class => "space-y-3",
                H2(:class => "rc-h2", "Index Queries & Keyset Pagination"),
                P(
                    :class => "rc-prose",
                    "Recollect.jl forbids full-table scans in user queries. Every call to ",
                    Code(:class => "rc-code", "query"),
                    ", ",
                    Code(:class => "rc-code", "paginate"),
                    ", ",
                    Code(:class => "rc-code", "count"),
                    ", ",
                    Code(:class => "rc-code", "first"),
                    ", or ",
                    Code(:class => "rc-code", "exists"),
                    " binds to a declared ",
                    Code(:class => "rc-code", "@index"),
                    " or ",
                    Code(:class => "rc-code", "@unique"),
                    ".",
                ),
                P(
                    :class => "rc-prose",
                    Code(:class => "rc-code", "paginate"),
                    " uses true SQL tuple keyset predicates with deterministic ",
                    Code(:class => "rc-code", "NULLS FIRST"),
                    " (",
                    Code(:class => "rc-code", ":asc"),
                    ") and ",
                    Code(:class => "rc-code", "NULLS LAST"),
                    " (",
                    Code(:class => "rc-code", ":desc"),
                    ") ordering, matching across Memory, SQLite, and Postgres without OFFSET drift.",
                ),
                CodeBlock("""# First page
p1 = paginate(ctx, Task, :by_owner; eq = (uid,), order = :desc, limit = 20)
# Next page via opaque keyset cursor
if p1.has_more
    p2 = paginate(ctx, Task, :by_owner; eq = (uid,), order = :desc, limit = 20, cursor = p1.next_cursor)
end

# Lightweight aggregates and batched point lookups
n_open = count(ctx, Task, :by_owner_done; eq = (uid, false))
any_open = exists(ctx, Task, :by_owner_done; eq = (uid, false))
latest = first(ctx, Task, :by_owner; eq = (uid,), order = :desc)
batch = get_many(ctx, Task, [id1, id2, id3])"""),
            ),
            Section(
                :id => "occ",
                :class => "space-y-3",
                H2(:class => "rc-h2", "OCC Transactions & Retries"),
                P(
                    :class => "rc-prose",
                    "Inside a ",
                    Code(:class => "rc-code", "@mutation"),
                    ", reads record ranges and primary keys in a ",
                    Code(:class => "rc-code", "ReadSet"),
                    ", and writes buffer locally until commit. At commit time, the backend validates that no conflicting commit touched the ",
                    Code(:class => "rc-code", "ReadSet"),
                    " (using ",
                    Code(:class => "rc-code", "SERIALIZABLE"),
                    " transactions on Postgres and monotonic commit versions on SQLite/Memory), automatically retrying on conflict up to the configured retry budget.",
                ),
                Div(
                    :class => "rc-note",
                    Strong("Deterministic mutations: "),
                    "Never perform external HTTP calls or non-idempotent side effects inside ",
                    Code(:class => "rc-code", "@mutation"),
                    " because OCC conflicts re-execute the mutation body. Place external I/O in ",
                    Code(:class => "rc-code", "@action"),
                    " and call ",
                    Code(:class => "rc-code", "run_mutation"),
                    ".",
                ),
            ),
            Section(
                :id => "migrations",
                :class => "space-y-3",
                H2(:class => "rc-h2", "Snapshot-Diff Migrations"),
                P(
                    :class => "rc-prose",
                    "Recollect.jl persists the active ",
                    Code(:class => "rc-code", "schema_snapshot"),
                    " and applied migration history in ",
                    Code(:class => "rc-code", "_recollect_migrations"),
                    ". Calling ",
                    Code(:class => "rc-code", "Recollect.migrate!(backend, schema)"),
                    " diffs the new schema against the persisted snapshot and classifies every operation:",
                ),
                Div(
                    :class => "rc-table-wrap",
                    Table(
                        :class => "rc-table",
                        Thead(Tr(Th("Safety Tier"), Th("Operations"), Th("Default Behavior"))),
                        Tbody(
                            Tr(Td(Code(:class => "rc-code", ":safe_expand")), Td("New tables, new indexes, new nullable columns, or non-null columns with typed literal defaults"), Td("Applied automatically")),
                            Tr(Td(Code(:class => "rc-code", ":staged_backfill")), Td("Non-null columns without defaults or type widenings requiring backfill"), Td("Blocked unless allow_staged_expand = true")),
                            Tr(Td(Code(:class => "rc-code", ":destructive")), Td("Dropped tables, dropped columns, or narrowed types"), Td("Blocked unless allow_destructive = true")),
                        ),
                    ),
                ),
                CodeBlock("""plan = Recollect.plan(SCHEMA; prev_snapshot = current_snapshot)
Recollect.migrate!(backend, SCHEMA; allow_destructive = false, allow_staged_expand = false)"""),
            ),
            Section(
                :id => "sync",
                :class => "space-y-3",
                H2(:class => "rc-h2", "Reactive SyncBroker & Revocation"),
                P(
                    :class => "rc-prose",
                    Code(:class => "rc-code", "SyncBroker"),
                    " deduplicates active query subscriptions across clients by ",
                    Code(:class => "rc-code", "(query_name, args, kwargs, uid, role, is_owner)"),
                    ". After every committed mutation or action, it intersects the commit's pre-images and post-images against each subscription's ",
                    Code(:class => "rc-code", "ReadSet"),
                    " and pushes ordered, snapshot-consistent ",
                    Code(:class => "rc-code", "Transition"),
                    " frames over per-client locked WebSockets (chunking reconnect batches to at most 32 modifications per frame).",
                ),
                CodeBlock("""# Immediately terminate a user's live subscriptions on logout or role downgrade
Recollect.revoke_user!(broker, user_uid)  # removes subs and sends ReauthRequired"""),
            ),
            Section(
                :id => "auth",
                :class => "space-y-3",
                H2(:class => "rc-h2", "Auth Modes & Origin Checks"),
                P(
                    :class => "rc-prose",
                    "Every ",
                    Code(:class => "rc-code", "@query"),
                    ", ",
                    Code(:class => "rc-code", "@mutation"),
                    ", and ",
                    Code(:class => "rc-code", "@action"),
                    " enforces ",
                    Code(:class => "rc-code", "auth = :required"),
                    " by default, checks ",
                    Code(:class => "rc-code", "AuthContext.expires_at"),
                    ", rejects ",
                    Code(:class => "rc-code", "auth = :internal"),
                    " on external HTTP/WS endpoints, and validates WebSocket ",
                    Code(:class => "rc-code", "Origin"),
                    " headers (rejecting missing or cross-origin upgrades by default).",
                ),
            ),
        ),
    )
end

GuidePage
