# Typed schema and reactive database functions for the Recollect Task Tracker example.
# Production apps keep the default `auth = :required`; this public demo opts into
# `auth = :public` so anyone can open two browser tabs and watch live sync immediately.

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
    clean_notes = notes === nothing ? nothing : (isempty(strip(notes)) ? nothing : String(strip(notes)))
    return insert!(ctx, Task; title = String(clean_title), done = false, notes = clean_notes)
end

@mutation auth = :public function toggle_task(ctx::MutationCtx, id::Id{Task})::Task
    task = get!(ctx, Task, id)
    return patch!(ctx, task; done = !task.done)
end

@mutation auth = :public function delete_task(ctx::MutationCtx, id::Id{Task})::Nothing
    return delete!(ctx, Task, id)
end

function seed_demo_tasks!(recollect_app::RecollectApp)
    qr = Recollect.run_query(recollect_app.backend, recollect_app.schema, Recollect.get_function_def(recollect_app.registry, :query, :list_tasks))
    isempty(qr.result) || return nothing
    add_def = Recollect.get_function_def(recollect_app.registry, :mutation, :add_task)
    Recollect.run_mutation(recollect_app.backend, recollect_app.schema, add_def, "Define typed tables with @table struct"; notes = "Compiles to STRICT SQLite and PostgreSQL DDL")
    Recollect.run_mutation(recollect_app.backend, recollect_app.schema, add_def, "Open a second browser tab and toggle this item"; notes = "Pre-image + post-image invalidation pushes updates over /_recollect/ws")
    Recollect.run_mutation(recollect_app.backend, recollect_app.schema, add_def, "Inspect /_recollect/status and live wire frames below"; notes = nothing)
    return nothing
end
