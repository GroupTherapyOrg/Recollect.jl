# Recall.jl

`Recall.jl` is a strongly typed, reactive database framework for Julia designed around Convex-style optimistic concurrency control (OCC), Drizzle-style snapshot-diff migrations, index-by-construction queries, and optional weak-dependency extensions for `SQLite.jl`, `Postgres.jl`, `Therapy.jl`, and `WasmTarget.jl`.

## Core Concepts

### 1. Declarative Tables and Indexes (`@table`)

Define each table as a Julia struct annotated with `@table`. The first field must be `id::Id{MyTable}`.

```julia
using Recall

@enum Role::Int32 ROLE_MEMBER=0 ROLE_ADMIN=1

@table struct User
    id::Id{User}
    email::String
    role::Role = ROLE_MEMBER
    @unique by_email (email,)
end

@table struct Task
    id::Id{Task}
    owner_id::Id{User}
    title::String
    done::Bool = false
    priority::Int32 = Int32(0)
    notes::Union{String, Nothing} = nothing
    created_at::EpochMs = now_utc_ms()

    @index by_owner (owner_id, created_at)
    @index by_owner_done (owner_id, done, created_at)
end

const SCHEMA = Recall.Schema(User, Task)
```

Supported column types are `Id{T}` (with automatic foreign-key tracking), `EpochMs`, `Int32`, `Int64`, `Float64` (finite values enforced), `Bool`, `String`, `@enum`, `JSONValue{T}`, `Vector{UInt8}`, and `Union{..., Nothing}`.

### 2. Queries, Mutations, and Actions

Database functions are separated into three tiers and default to `auth = :required`:

- `@query`: read-only, deterministic snapshot reads tracked by an OCC `ReadSet`.
- `@mutation`: transactional reads and buffered writes (`insert!`, `patch!`, `replace!`, `delete!`) committed atomically with bounded OCC retries.
- `@action`: external side-effect tier that delegates DB work via `run_query` and `run_mutation`.

Specify `auth = :public` for unauthenticated endpoints or `auth = :internal` for server-only functions blocked on external HTTP RPC and WebSockets.

### 3. Query Primitives and Keyset Pagination

- `Base.get(ctx, T, id)` and `Base.get!(ctx, T, id)`
- `get_many(ctx, T, ids)` for batched primary-key reads
- `query(ctx, T, :index; eq=(), range=nothing, order=:asc, limit=100)`
- `Base.first(ctx, T, :index; ...)` and `exists(ctx, T, :index; ...)`
- `Base.count(ctx, T, :index; ...)`
- `paginate(ctx, T, :index; eq=(), cursor=nothing, order=:asc, limit=50)` using SQL tuple keyset predicates with `NULLS FIRST` (`:asc`) and `NULLS LAST` (`:desc`) parity across `MemoryBackend`, `SQLiteBackend`, and `PostgresBackend`.

### 4. Incremental Migrations (`migrate!`)

`Recall.plan(schema; prev_snapshot)` diffs schemas into `:safe_expand`, `:staged_backfill`, or `:destructive` operations. Calling `Recall.migrate!(backend, schema; allow_destructive = false, allow_staged_expand = false)` persists `_recall_migrations` history and the latest `schema_snapshot` across restarts.

### 5. Reactive Sync (`SyncBroker`) and Clients (`RecallClient`)

`SyncBroker` maintains deduplicated query subscriptions keyed by `(query_name, args, kwargs, uid, role, is_owner)` and pushes coalesced `Transition` frames when committed changes overlap any subscription's `ReadSet`. Use `revoke_user!(broker, uid)` to invalidate a user's subscriptions and send `ReauthRequired`.

For remote Julia scripts and notebooks, `RecallClient(base_url; token)` calls `/_recall/rpc` over `Downloads.jl` without pulling `HTTP.jl` into core dependencies.

## Package Extensions

- `RecallSQLiteExt`: `Recall.sqlite_backend(path, schema)` with WAL mode, `STRICT` tables, foreign keys, bounded `_recall_changelog`, and incremental `migrate!`.
- `RecallPostgresExt`: `Recall.postgres_backend(dsn, schema)` with `SERIALIZABLE` OCC commits, `REPEATABLE READ` snapshots, UTC `TIMESTAMPTZ`, `JSONB`, `BYTEA`, and `statement_timeout`.
- `RecallTherapyExt`: `Recall.mount!(app, recall_app)` and `use_query` / `use_mutation` reactive bindings for `Therapy.jl` `@island` components.
- `RecallWasmExt`: `Recall.compile_edge_bundle(schema, entries, out_dir)` producing WasmGC modules and `recall.bundle.json` for `snapshot.show`.
