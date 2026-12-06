# Getting Started route (/getting-started/)

function GettingStartedPage()
    sections = [
        ("install", "Installation"),
        ("define-schema", "Define a Schema"),
        ("functions", "Queries, Mutations & Actions"),
        ("run-locally", "Run Locally (Memory / SQLite)"),
        ("therapy", "Bind to Therapy.jl Islands"),
        ("remote-client", "Remote Julia Client"),
    ]

    return PageWithTOC(
        sections,
        Div(
            :class => "space-y-10",
            Div(
                :class => "space-y-3",
                Span(:class => "rc-badge rc-badge-accent", "Getting Started"),
                H1(:class => "rc-display text-3xl sm:text-4xl", "Up and running in five minutes"),
                P(
                    :class => "rc-lede",
                    "Install Recollect.jl, declare typed tables and indexes, execute transactional queries and mutations, and bind live subscriptions to a Therapy.jl UI.",
                ),
            ),
            Section(
                :id => "install",
                :class => "space-y-3",
                H2(:class => "rc-h2", "Installation"),
                P(
                    :class => "rc-prose",
                    "Recollect.jl targets Julia 1.12+ and keeps core dependencies pure Julia. Add optional backend or UI packages only when you want their extensions.",
                ),
                CodeBlock("""using Pkg
Pkg.add("Recollect")

# Optional extensions loaded automatically when imported:
# Pkg.add("SQLite")     # RecollectSQLiteExt
# Pkg.add("Postgres")   # RecollectPostgresExt
# Pkg.add("Therapy")    # RecollectTherapyExt
# Pkg.add("WasmTarget") # RecollectWasmExt"""),
            ),
            Section(
                :id => "define-schema",
                :class => "space-y-3",
                H2(:class => "rc-h2", "Define a Schema"),
                P(
                    :class => "rc-prose",
                    "Annotate each table struct with ",
                    Code(:class => "rc-code", "@table"),
                    ". The first field must be ",
                    Code(:class => "rc-code", "id::Id{MyTable}"),
                    ". Declare every secondary lookup path with ",
                    Code(:class => "rc-code", "@index"),
                    " or ",
                    Code(:class => "rc-code", "@unique"),
                    ".",
                ),
                CodeBlock("""using Recollect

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

const SCHEMA = Recollect.Schema(User, Task)"""),
            ),
            Section(
                :id => "functions",
                :class => "space-y-3",
                H2(:class => "rc-h2", "Queries, Mutations & Actions"),
                P(
                    :class => "rc-prose",
                    "Every database function is classified into one of three tiers and defaults to ",
                    Code(:class => "rc-code", "auth = :required"),
                    ". Pass ",
                    Code(:class => "rc-code", "auth = :public"),
                    " for unauthenticated reads/writes or ",
                    Code(:class => "rc-code", "auth = :internal"),
                    " for server-only helpers blocked on external RPC and WebSockets.",
                ),
                CodeBlock("""@query function open_tasks(ctx::QueryCtx; limit::Int = 50)
    uid = Id{User}(ctx.auth.uid)
    return paginate(ctx, Task, :by_owner_done; eq = (uid, false), order = :desc, limit = limit)
end

@mutation function complete_task(ctx::MutationCtx, task_id::Id{Task})
    task = get!(ctx, Task, task_id)
    task.owner_id == Id{User}(ctx.auth.uid) || throw(RecollectError(:forbidden, "Not your task"))
    return patch!(ctx, Task, task_id; done = true)
end

@action auth = :internal function sync_external_audit(ctx::ActionCtx, task_id::Id{Task})
    # External HTTP / side effects live in @action and call back into the DB via run_query/run_mutation
    return run_mutation(ctx, complete_task, task_id)
end"""),
            ),
            Section(
                :id => "run-locally",
                :class => "space-y-3",
                H2(:class => "rc-h2", "Run Locally (Memory or SQLite)"),
                P(
                    :class => "rc-prose",
                    "Start with ",
                    Code(:class => "rc-code", "MemoryBackend"),
                    " in unit tests and switch to ",
                    Code(:class => "rc-code", "SQLiteBackend"),
                    " or ",
                    Code(:class => "rc-code", "PostgresBackend"),
                    " without changing a single query or mutation.",
                ),
                CodeBlock("""using SQLite, Recollect

backend = Recollect.sqlite_backend("app.db", SCHEMA)
Recollect.migrate!(backend, SCHEMA)

auth = AuthContext(uid = String(new_id(User)), email = "ada@example.com")
ensure_user!(backend, SCHEMA, auth)

task = run_mutation(backend, SCHEMA, add_task, "Ship v0.1.0"; auth = auth)
page = run_query(backend, SCHEMA, open_tasks; auth = auth)"""),
            ),
            Section(
                :id => "therapy",
                :class => "space-y-3",
                H2(:class => "rc-h2", "Bind to Therapy.jl Islands"),
                P(
                    :class => "rc-prose",
                    "When both ",
                    Code(:class => "rc-code", "Therapy"),
                    " and ",
                    Code(:class => "rc-code", "Recollect"),
                    " are loaded, ",
                    Code(:class => "rc-code", "RecollectTherapyExt"),
                    " wires HTTP RPC, WebSocket sync, and reactive ",
                    Code(:class => "rc-code", "use_query"),
                    " / ",
                    Code(:class => "rc-code", "use_mutation"),
                    " bindings straight into compiled WasmGC islands.",
                ),
                CodeBlock("""using Therapy, Recollect

recollect_app = RecollectApp(backend, SCHEMA)
app = Therapy.App(; title = "Task Tracker")
Recollect.mount!(app, recollect_app)

@island function TaskList()
    tasks = Recollect.use_query(Vector{Task}, list_tasks; only_open = false)
    add! = Recollect.use_mutation(add_task)
    # ... render reactive DOM driven by WasmGC signals ...
end"""),
            ),
            Section(
                :id => "remote-client",
                :class => "space-y-3",
                H2(:class => "rc-h2", "Remote Julia Client"),
                P(
                    :class => "rc-prose",
                    "Call any deployed Recollect server from notebooks, scripts, or CLI tools with ",
                    Code(:class => "rc-code", "RecollectClient"),
                    " (backed by Julia stdlib ",
                    Code(:class => "rc-code", "Downloads.jl"),
                    ").",
                ),
                CodeBlock("""client = RecollectClient("https://tasks.example.com"; token = ENV["RECOLLECT_TOKEN"])
rows = Recollect.rpc_query(client, "list_tasks"; kwargs = Dict("only_open" => true))
Recollect.rpc_mutation(client, "add_task", ["Review benchmarks"])"""),
            ),
        ),
    )
end

GettingStartedPage
