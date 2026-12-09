<div align="center">

<h1 align="center">
<img src="docs/assets/recollect.svg" width="32" alt="">
&nbsp;Recollect.jl
</h1>

A typed reactive database for Julia. Define your tables, queries, mutations, and live browser subscriptions in Julia, store data locally in SQLite or PostgreSQL, and deploy alongside [Therapy.jl](https://github.com/GroupTherapyOrg/Therapy.jl) and [snapshot.show](https://snapshot.show).

[![CI](https://github.com/GroupTherapyOrg/Recollect.jl/actions/workflows/CI.yml/badge.svg)](https://github.com/GroupTherapyOrg/Recollect.jl/actions/workflows/CI.yml)
[![Docs](https://img.shields.io/badge/docs-live-389826.svg)](https://grouptherapyorg.github.io/Recollect.jl/)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE.md)

</div>

## What Problem This Solves

A static website or a standalone Pluto notebook only needs to display content that was prepared ahead of time. Once an application has users who save data, edit shared lists, leave comments, or track state across browser sessions, the application needs a database. A database stores structured records on disk so the data survives server restarts and stays shared across every visitor.

Most web applications talk to a database using Structured Query Language (SQL), a specialized language for creating tables, filtering rows, and updating values. In a conventional web stack, five separate layers sit between the SQL database on disk and the buttons a user clicks in the browser:

1. **Database tables and migrations**: raw SQL files that create tables, add columns, and build indexes on disk.
2. **An Object-Relational Mapper (ORM)**: a translation library that maps database rows into programming language structs or classes so application code does not assemble raw SQL strings by hand.
3. **An API layer**: HTTP routes on the server (such as `GET /api/tasks` and `POST /api/tasks`) that validate inputs, check who is logged in, call the database, and serialize results to JSON.
4. **Client fetching and caching**: browser code that calls those HTTP endpoints, tracks loading and error states, and handles refreshing stale data after a button click.
5. **Real-time push glue**: a separate WebSocket server or message broker that notifies other open browser tabs when someone else modifies a row.

Keeping all five layers consistent is tedious for human developers and error-prone for coding agents. Adding a single column often requires editing a SQL migration, updating an ORM model, changing an HTTP endpoint, updating client JSON parsing, and wiring up a cache invalidation hook.

## Why Recollect Takes a Different Approach

[Therapy.jl](https://github.com/GroupTherapyOrg/Therapy.jl) simplifies frontend development by combining proven browser ideas (signals from SolidJS, interactive islands from Astro, and WebAssembly) into one Julia workflow. **Recollect.jl** applies that same design principle to the backend database layer. Rather than inventing unfamiliar database theory, Recollect combines proven ideas from Convex (reactive queries and transactional mutations) and Drizzle (declarative schema snapshots) so your tables, server logic, migrations, and browser state all share the same Julia types.

**One Julia struct defines the table, the indexes, and the row type.** You write each table once as a standard Julia struct marked with `@table`. Columns use ordinary Julia types along with typed identifiers (`Id{Task}`), timestamps (`EpochMs`), optional values (`Union{String, Nothing}`), and declared indexes (`@index` and `@unique`). Every range query must name either the primary key (`:pk`) or a declared index, which keeps slow unindexed scans out of production.

**Three explicit function tiers separate reading data, changing data, and calling external services.** Every backend function belongs to one of three macros:

- **`@query`** fetches data from the database without modifying anything. Recollect records the exact rows and index ranges that each `@query` touched.
- **`@mutation`** modifies rows inside a serializable transaction using optimistic concurrency control. If two users edit overlapping rows at the same moment, the database rejects the conflicting commit and retries the function automatically so no update is silently overwritten.
- **`@action`** runs outside a database transaction so your code can call external HTTP APIs, run scientific models, or call language models, and then invoke a `@mutation` to save the result.

Every function requires authentication by default (`auth = :required`), so public endpoints must opt in explicitly with `auth = :public`.

**Migrations stay declarative and transparent.** Recollect compares your current `@table` structs with the previous schema snapshot and builds a structured migration plan. Safe additive changes compile directly to `STRICT` SQLite and PostgreSQL SQL statements, while destructive changes are flagged before execution. During development, Recollect serves plain JSON at `/_recollect/status`, `/_recollect/schema`, and `/_recollect/plan` so both developers and coding agents can inspect the database state directly.

**The core package stays small and avoids lock-in.** Core `Recollect.jl` depends only on Julia standard libraries, `JSON.jl`, and `StructUtils.jl`. It pulls in no HTTP server and no compiled binary artifacts (`_jll` packages), so it loads quickly alongside Pluto and `Snapshot.jl`. Storage engines and framework integrations load as optional Julia package extensions for `SQLite.jl`, `Postgres.jl`, `Therapy.jl`, and `WasmTarget.jl`.

## How a Reactive Database Connects to Therapy.jl Signals

In [Therapy.jl](https://github.com/GroupTherapyOrg/Therapy.jl), a **signal** is a reactive value inside a single browser tab. When a user clicks a button and updates a signal, Therapy updates only the exact HTML elements that depend on that signal without redrawing the whole page.

A **reactive database** extends that exact same idea across the network and into persistent storage. Instead of fetching JSON once on page load and manually refreshing after every edit, a browser component subscribes directly to a `@query` over a persistent WebSocket connection (`/_recollect/ws`).

When you combine Recollect and Therapy, `use_query` returns ordinary Therapy signals (`data_sig`, `loading_sig`, and `err_sig`), and `use_mutation` returns a typed handle for triggering writes:

1. A browser tab subscribes to `list_tasks(only_open = true)`. Recollect runs the query once, sends the initial `Vector{Task}` to `data_sig`, and records the exact index range the query inspected.
2. Another user in a different browser tab invokes `toggle_task` to mark a task done.
3. When the `@mutation` commits, Recollect checks both the row before the change and the row after the change. Because the task moved from `done = false` to `done = true`, Recollect identifies every active subscription whose recorded index range overlaps that row.
4. Recollect re-runs each affected query once per change and pushes the updated rows over WebSocket to every matching browser tab.
5. In the browser, `data_sig` receives the updated `Vector{Task}`, and Therapy's signal system updates only the changed elements in the page.

You never write REST endpoints, polling loops, manual cache invalidation rules, or custom WebSocket broadcast logic. Signals handle reactivity inside the browser, and Recollect extends reactivity all the way to the database on disk.

## Live Browser Example

A working task tracker lives in [examples/task_tracker](examples/task_tracker). It pairs a 53-line schema and function module ([src/schema.jl](examples/task_tracker/src/schema.jl)) and a 30-line server entrypoint ([app.jl](examples/task_tracker/app.jl)) with a live inspector page ([src/routes/index.jl](examples/task_tracker/src/routes/index.jl)). The inspector displays live WebSocket frames (`ModifyQuerySet`, `Transition`, `Mutation`, and `MutationResponse`), the compiled SQLite and PostgreSQL table definitions, and the `/_recollect/status` payload when `RECOLLECT_DEV_MODE=1` is set.

![Live Recollect.jl and Therapy.jl Task Tracker running in Chromium with real WebSocket wire frames](docs/assets/demo-task-tracker.png)

Here is the entire schema and backend logic from [examples/task_tracker/src/schema.jl](examples/task_tracker/src/schema.jl):

```julia
using Recollect

@table struct Task
    id::Id{Task}
    title::String
    done::Bool = false
    notes::Union{String, Nothing} = nothing
    created_at::EpochMs = now_utc_ms()

    @index by_created (created_at)
    @index by_done (done, created_at)
end

const SCHEMA = Recollect.Schema(Task)

@query auth = :public function list_tasks(ctx::QueryCtx; only_open::Bool = false)::Vector{Task}
    if only_open
        return query(ctx, Task, :by_done; eq = (false,), order = :desc, limit = 100)
    end
    return query(ctx, Task, :by_created; order = :desc, limit = 100)
end

@mutation auth = :public function add_task(
    ctx::MutationCtx,
    title::String;
    notes::Union{String, Nothing} = nothing,
)::Task
    clean_title = strip(title)
    require(!isempty(clean_title), :invalid_title, "Task title cannot be empty")
    return insert!(ctx, Task; title = String(clean_title), done = false, notes = notes)
end

@mutation auth = :public function toggle_task(ctx::MutationCtx, id::Id{Task})::Task
    task = get!(ctx, Task, id)
    return patch!(ctx, task; done = !task.done)
end
```

To run the example locally and test live synchronization across browser tabs:

```bash
julia --project=examples/task_tracker -e 'using Pkg; Pkg.instantiate()'
RECOLLECT_DEV_MODE=1 julia --project=examples/task_tracker examples/task_tracker/app.jl
```

Open `http://127.0.0.1:8090` in two browser tabs side by side. Switch the second tab to **Open only**, then add or check off a task in the first tab. Both tabs update immediately over `/_recollect/ws`, and the wire inspector prints each frame as it arrives.

## Production Backends and Hosting

**Local and self-hosted storage.** Add `SQLite.jl` to persist data to a single local file in Write-Ahead Logging (WAL) mode with `STRICT` tables, foreign key enforcement, incremental `_recollect_migrations` history, and bounded `_recollect_changelog` retention. Add `Postgres.jl` from `JuliaDatabases` to connect to any PostgreSQL instance with `SERIALIZABLE` optimistic concurrency commits, `REPEATABLE READ` snapshots, `JSONB`, `TIMESTAMPTZ`, and `BYTEA` support, and incremental `migrate!` tracking. Today, PostgreSQL broadcasts changes across sockets inside a single server process via `SyncBroker`, while multi-process `LISTEN`/`NOTIFY` fan-out is planned for a future release.

**Hosted edge deployment with snapshot.show.** When `WasmTarget.jl` is loaded, `Recollect.compile_edge_bundle` compiles pure Julia `@query` and `@mutation` functions alongside your `@table` schema and migration plan into a portable `recollect.bundle.json` and `.wasm` artifact. On [snapshot.show](https://snapshot.show), declarative Recollect schemas and queries run on an isolated origin backed by a dedicated SQLite Durable Object for each project, providing persistent Julia web apps without manual server setup.

## Related Packages

- [WasmTarget.jl](https://github.com/GroupTherapyOrg/WasmTarget.jl): Julia to WebAssembly (WasmGC) compiler
- [Therapy.jl](https://github.com/GroupTherapyOrg/Therapy.jl): Server-rendered HTML and WebAssembly island web framework
- [WasmMakie.jl](https://github.com/GroupTherapyOrg/WasmMakie.jl): Interactive 2D and 3D Makie plotting in WebAssembly
- [Snapshot.jl](https://github.com/GroupTherapyOrg/Snapshot.jl): Standalone reactive Pluto.jl notebooks compiled to WebAssembly
