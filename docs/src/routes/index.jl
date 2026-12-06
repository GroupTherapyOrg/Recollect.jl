# Recollect.jl docs landing route (/)

function Index()
    return Div(
        :class => "space-y-14",
        Section(
            :class => "space-y-6 pt-2",
            Div(
                :class => "inline-flex items-center gap-2",
                Span(:class => "rc-badge rc-badge-accent", "Reactive Julia Database"),
                Span(:class => "rc-badge", "Zero Core JLLs"),
                Span(:class => "rc-badge", "OCC + WebSockets"),
            ),
            H1(
                :class => "rc-display text-4xl sm:text-5xl max-w-3xl",
                "Typed reactive databases for Julia, from SQLite to Postgres to the edge.",
            ),
            P(
                :class => "rc-lede max-w-2xl",
                "Recollect.jl brings Convex-style optimistic concurrency control, index-by-construction queries, snapshot-diff migrations, and live WebSocket subscriptions to native Julia structs. Write your schema and database functions once, test in memory, and deploy to SQLite, Postgres, or Cloudflare Durable Objects.",
            ),
            Div(
                :class => "flex flex-wrap items-center gap-3 pt-1",
                NavLink(
                    docs_href("/getting-started/"),
                    "Get Started";
                    class = "rc-btn rc-btn-primary",
                    active_class = "",
                ),
                NavLink(
                    docs_href("/guide/"),
                    "Read the Guide";
                    class = "rc-btn",
                    active_class = "",
                ),
                A(
                    :href => "https://snapshot.show/demos/recollect",
                    :target => "_blank",
                    :rel => "noopener noreferrer",
                    :class => "rc-btn",
                    "Live Task Tracker Demo ↗",
                ),
            ),
        ),
        Section(
            :class => "space-y-4",
            SyncPlayground(),
        ),
        Section(
            :class => "grid grid-cols-1 md:grid-cols-2 gap-5",
            Div(
                :class => "rc-card p-6 space-y-2",
                Span(:class => "rc-badge rc-badge-accent", "@table + @index"),
                H2(:class => "rc-h3 pt-1", "Schema as Julia structs"),
                P(
                    :class => "rc-prose m-0",
                    "Declare tables with ",
                    Code(:class => "rc-code", "@table"),
                    ", typed ",
                    Code(:class => "rc-code", "Id{T}"),
                    " foreign keys, ",
                    Code(:class => "rc-code", "@enum"),
                    ", ",
                    Code(:class => "rc-code", "JSONValue{T}"),
                    ", ",
                    Code(:class => "rc-code", "Vector{UInt8}"),
                    ", and explicit ",
                    Code(:class => "rc-code", "@index"),
                    " / ",
                    Code(:class => "rc-code", "@unique"),
                    " declarations. Every query targets a declared index.",
                ),
            ),
            Div(
                :class => "rc-card p-6 space-y-2",
                Span(:class => "rc-badge rc-badge-accent", "@query / @mutation / @action"),
                H2(:class => "rc-h3 pt-1", "Serializable OCC & live sync"),
                P(
                    :class => "rc-prose m-0",
                    "Queries run on repeatable snapshots with tracked ",
                    Code(:class => "rc-code", "ReadSet"),
                    "s. Mutations buffer writes and retry conflicts automatically. ",
                    Code(:class => "rc-code", "SyncBroker"),
                    " pushes coalesced ",
                    Code(:class => "rc-code", "Transition"),
                    " frames only to affected subscriptions.",
                ),
            ),
            Div(
                :class => "rc-card p-6 space-y-2",
                Span(:class => "rc-badge rc-badge-accent", "migrate!"),
                H2(:class => "rc-h3 pt-1", "Snapshot-diff migrations"),
                P(
                    :class => "rc-prose m-0",
                    Code(:class => "rc-code", "Recollect.plan"),
                    " classifies schema changes into ",
                    Code(:class => "rc-code", ":safe_expand"),
                    ", ",
                    Code(:class => "rc-code", ":staged_backfill"),
                    ", and ",
                    Code(:class => "rc-code", ":destructive"),
                    ". ",
                    Code(:class => "rc-code", "migrate!"),
                    " fails closed on unsafe ops and persists ",
                    Code(:class => "rc-code", "_recollect_migrations"),
                    " across restarts.",
                ),
            ),
            Div(
                :class => "rc-card p-6 space-y-2",
                Span(:class => "rc-badge rc-badge-accent", "Zero Core JLLs"),
                H2(:class => "rc-h3 pt-1", "Pluggable backends & Therapy islands"),
                P(
                    :class => "rc-prose m-0",
                    "Core Recollect.jl has zero binary artifacts and zero HTTP.jl lock-in. Load ",
                    Code(:class => "rc-code", "SQLite"),
                    ", ",
                    Code(:class => "rc-code", "Postgres"),
                    ", ",
                    Code(:class => "rc-code", "Therapy"),
                    ", or ",
                    Code(:class => "rc-code", "WasmTarget"),
                    " only where needed.",
                ),
            ),
        ),
        Section(
            :class => "space-y-4",
            H2(:class => "rc-h2", "One Schema, Every Layer"),
            CodeBlock("""using Recollect

@table struct Task
    id::Id{Task}
    owner_id::Id{User}
    title::String
    done::Bool = false
    created_at::EpochMs = now_utc_ms()

    @index by_owner (owner_id, created_at)
    @index by_owner_done (owner_id, done, created_at)
end

@query function list_tasks(ctx::QueryCtx; only_open::Bool = false)
    if only_open
        return query(ctx, Task, :by_owner_done; eq = (Id{User}(ctx.auth.uid), false), order = :desc)
    end
    return query(ctx, Task, :by_owner; eq = (Id{User}(ctx.auth.uid),), order = :desc)
end

@mutation function add_task(ctx::MutationCtx, title::String)
    return insert!(ctx, Task(id = new_id(Task), owner_id = Id{User}(ctx.auth.uid), title = title))
end"""),
        ),
        Section(
            :class => "rc-card overflow-hidden",
            Div(
                :class => "p-6 flex flex-col sm:flex-row sm:items-center justify-between gap-4 border-b border-[var(--hairline)]",
                Div(
                    :class => "space-y-1",
                    H2(:class => "rc-h3 m-0", "Live Cloudflare DO SQLite Demo on snapshot.show"),
                    P(
                        :class => "rc-prose text-sm m-0",
                        "Try a compiled Therapy.jl WasmGC island synced over WebSockets to a live Cloudflare Durable Object SQLite store.",
                    ),
                ),
                A(
                    :href => "https://snapshot.show/demos/recollect",
                    :target => "_blank",
                    :rel => "noopener noreferrer",
                    :class => "rc-btn rc-btn-primary shrink-0",
                    "Open Live Demo ↗",
                ),
            ),
            Div(
                :class => "bg-[var(--stage-bg)] p-4",
                Img(
                    :src => docs_href("/assets/demo-task-tracker.png"),
                    :alt => "Recollect.jl live task tracker demo synced with Cloudflare SQLite Durable Object",
                    :class => "w-full rounded-lg border border-[var(--hairline)]",
                ),
            ),
        ),
    )
end

Index
