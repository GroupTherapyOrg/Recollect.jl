# Backends & Extensions route (/backends/)

function BackendsPage()
    sections = [
        ("matrix", "Backend Parity Matrix"),
        ("sqlite", "RecollectSQLiteExt"),
        ("postgres", "RecollectPostgresExt"),
        ("therapy-ext", "RecollectTherapyExt"),
        ("wasm-ext", "RecollectWasmExt & snapshot.show"),
    ]

    return PageWithTOC(
        sections,
        Div(
            :class => "space-y-10",
            Div(
                :class => "space-y-3",
                Span(:class => "rc-badge rc-badge-accent", "Backends & Extensions"),
                H1(:class => "rc-display text-3xl sm:text-4xl", "One contract, four storage targets"),
                P(
                    :class => "rc-lede",
                    "Recollect.jl uses Julia package extensions so core installs stay lightweight with zero binary artifacts or HTTP.jl lock-in, working cleanly alongside Therapy.jl, Snapshot.jl, Pluto, and standalone scripts.",
                ),
            ),
            Section(
                :id => "matrix",
                :class => "space-y-3",
                H2(:class => "rc-h2", "Backend Parity Matrix"),
                Div(
                    :class => "rc-table-wrap",
                    Table(
                        :class => "rc-table",
                        Thead(Tr(Th("Capability"), Th("Memory"), Th("SQLite"), Th("Postgres"), Th("Cloudflare DO"))),
                        Tbody(
                            Tr(Td("Typed @table + FK checks"), Td("Yes"), Td("STRICT + FK"), Td("Typed + FK"), Td("STRICT + FK")),
                            Tr(Td("OCC Transactions"), Td("Yes"), Td("IMMEDIATE + version"), Td("SERIALIZABLE"), Td("Single-threaded DO")),
                            Tr(Td("Tuple Keyset paginate()"), Td("Yes"), Td("Yes"), Td("Yes"), Td("Yes")),
                            Tr(Td("Incremental migrate!"), Td("Yes"), Td("Yes"), Td("Yes"), Td("Schema bundle")),
                            Tr(Td("Bounded Changelog Pruning"), Td("Yes"), Td("Yes"), Td("Yes"), Td("Yes")),
                            Tr(Td("Live WebSocket Sync"), Td("SyncBroker"), Td("SyncBroker"), Td("SyncBroker"), Td("Hibernatable WS")),
                        ),
                    ),
                ),
            ),
            Section(
                :id => "sqlite",
                :class => "space-y-3",
                H2(:class => "rc-h2", "RecollectSQLiteExt"),
                P(
                    :class => "rc-prose",
                    "Activated automatically when ",
                    Code(:class => "rc-code", "SQLite.jl"),
                    " is loaded. Configures WAL mode, ",
                    Code(:class => "rc-code", "PRAGMA foreign_keys = ON"),
                    ", ",
                    Code(:class => "rc-code", "STRICT"),
                    " tables, ",
                    Code(:class => "rc-code", "_recollect_migrations"),
                    ", and bounded ",
                    Code(:class => "rc-code", "_recollect_changelog"),
                    " retention.",
                ),
                CodeBlock("""using SQLite, Recollect

backend = Recollect.sqlite_backend("data/tasks.sqlite", SCHEMA; changelog_max_rows = 10_000)
Recollect.migrate!(backend, SCHEMA)"""),
            ),
            Section(
                :id => "postgres",
                :class => "space-y-3",
                H2(:class => "rc-h2", "RecollectPostgresExt"),
                P(
                    :class => "rc-prose",
                    "Activated automatically when ",
                    Code(:class => "rc-code", "Postgres.jl"),
                    " is loaded. Runs queries under ",
                    Code(:class => "rc-code", "REPEATABLE READ"),
                    ", commits mutations under ",
                    Code(:class => "rc-code", "SERIALIZABLE"),
                    " with automatic retry on serialization failures, maps ",
                    Code(:class => "rc-code", "EpochMs"),
                    " to UTC ",
                    Code(:class => "rc-code", "TIMESTAMPTZ"),
                    ", ",
                    Code(:class => "rc-code", "JSONValue{T}"),
                    " to ",
                    Code(:class => "rc-code", "JSONB"),
                    ", and ",
                    Code(:class => "rc-code", "Vector{UInt8}"),
                    " to ",
                    Code(:class => "rc-code", "BYTEA"),
                    ".",
                ),
                CodeBlock("""using Postgres, Recollect

backend = Recollect.postgres_backend(ENV["DATABASE_URL"], SCHEMA; statement_timeout_ms = 10_000)
Recollect.migrate!(backend, SCHEMA)"""),
            ),
            Section(
                :id => "therapy-ext",
                :class => "space-y-3",
                H2(:class => "rc-h2", "RecollectTherapyExt"),
                P(
                    :class => "rc-prose",
                    "Activated when ",
                    Code(:class => "rc-code", "Therapy.jl"),
                    " is loaded. Mounts ",
                    Code(:class => "rc-code", "/_recollect/rpc"),
                    " and ",
                    Code(:class => "rc-code", "/_recollect/ws"),
                    " on your Therapy app and registers a ",
                    Code(:class => "rc-code", "Therapy.HostExtension"),
                    " so compiled WasmGC islands subscribe directly to reactive ",
                    Code(:class => "rc-code", "use_query"),
                    " signals and invoke ",
                    Code(:class => "rc-code", "use_mutation"),
                    " handles.",
                ),
            ),
            Section(
                :id => "wasm-ext",
                :class => "space-y-3",
                H2(:class => "rc-h2", "RecollectWasmExt & snapshot.show"),
                P(
                    :class => "rc-prose",
                    "Activated when ",
                    Code(:class => "rc-code", "WasmTarget.jl"),
                    " is loaded. ",
                    Code(:class => "rc-code", "Recollect.compile_edge_bundle"),
                    " emits ",
                    Code(:class => "rc-code", "recollect.bundle.json"),
                    " (schema DDL, safe migration ops, and verified metadata) alongside WasmGC modules for deployment to dedicated per-repo Cloudflare Durable Object origins on ",
                    A(:href => "https://snapshot.show", :target => "_blank", :rel => "noopener noreferrer", :class => "rc-link", "snapshot.show"),
                    ".",
                ),
                CodeBlock("""using WasmTarget, Recollect

Recollect.compile_edge_bundle(SCHEMA, entries, "dist/_recollect"; allow_destructive = false)"""),
            ),
        ),
    )
end

BackendsPage
