using Therapy
using Recollect

include(joinpath(@__DIR__, "src", "schema.jl"))

function create_task_tracker_app()
    backend = Recollect.MemoryBackend(SCHEMA)
    recollect_app = Recollect.RecollectApp(backend, SCHEMA; target = :edge)
    seed_demo_tasks!(recollect_app)

    app = App(
        routes_dir = joinpath(@__DIR__, "src", "routes"),
        title = "Recollect.jl Task Tracker",
        base_path = get(ENV, "SNAPSHOT_BASE_PATH", ""),
    )
    dev_mode = lowercase(get(ENV, "RECOLLECT_DEV_MODE", "false")) in ("1", "true", "yes")
    Recollect.mount!(app, recollect_app; dev_mode = dev_mode)
    return app, recollect_app
end

if abspath(PROGRAM_FILE) == @__FILE__
    port = parse(Int, get(ENV, "PORT", "8090"))
    host = get(ENV, "HOST", "127.0.0.1")
    app, _ = create_task_tracker_app()
    if length(ARGS) >= 1 && ARGS[1] == "build"
        Therapy.build(app)
    else
        println("Recollect.jl Task Tracker running at http://$(host):$(port)")
        Therapy.serve(app; host = host, port = port)
    end
end
