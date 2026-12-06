#!/usr/bin/env julia
# Recollect.jl Documentation Site
#
# Usage (from Recollect.jl root directory, Julia 1.12 or 1.13):
#   julia --project=docs docs/app.jl dev                 # Development server with HMR
#   julia --project=docs docs/app.jl build               # Build static site to docs/dist
#   julia --project=docs docs/app.jl preview --port 4178 # Serve built docs/dist locally over HTTP
#
# Built with Therapy.jl, WasmTarget.jl, and Recollect.jl.

if !haskey(ENV, "JULIA_PROJECT")
    using Pkg
    Pkg.activate(@__DIR__)
end

using Recollect
using Therapy

cd(@__DIR__)

const IS_BUILD = !isempty(ARGS) && ARGS[1] == "build"
const IS_BUILT_MODE = !isempty(ARGS) && ARGS[1] in ("build", "preview")
ENV["THERAPY_BASE"] = get(ENV, "THERAPY_BASE", IS_BUILT_MODE ? "/Recollect.jl" : "")

function _svg_data_uri(path::AbstractString)::String
    raw = strip(read(path, String))
    compact = replace(raw, r"\s+" => " ")
    encoded = replace(
        compact,
        "%" => "%25",
        "#" => "%23",
        "<" => "%3C",
        ">" => "%3E",
        "\"" => "'",
        " " => "%20",
    )
    return "data:image/svg+xml," * encoded
end

const DOCS_FAVICON = _svg_data_uri(joinpath(@__DIR__, "assets", "recollect.svg"))

const DOCS_HEAD_EXTRA = """<link href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700&display=swap" rel="stylesheet">"""

app = App(
    routes_dir = "src/routes",
    components_dir = "src/components",
    title = "Recollect.jl",
    output_dir = "dist",
    base_path = ENV["THERAPY_BASE"],
    layout = :Layout,
    favicon = DOCS_FAVICON,
    head_extra = DOCS_HEAD_EXTRA,
    prism_languages = ["julia", "bash", "sql", "javascript"],
)

Therapy.run(app)

# Post-build: copy static assets and version the stylesheet URL so browsers
# never pair a cached stylesheet with newly deployed HTML.
if IS_BUILD && isdir(app.output_dir)
    assets_src = joinpath(@__DIR__, "assets")
    assets_dst = joinpath(app.output_dir, "assets")
    if isdir(assets_src)
        mkpath(assets_dst)
        for f in readdir(assets_src)
            src_f = joinpath(assets_src, f)
            isfile(src_f) && cp(src_f, joinpath(assets_dst, f); force = true)
        end
    end
    asset_version = get(ENV, "GITHUB_RUN_ID", get(ENV, "GITHUB_SHA", "local"))
    base = rstrip(ENV["THERAPY_BASE"], '/')
    stylesheet_href = isempty(base) ? "/styles.css" : "$(base)/styles.css"
    versioned_href = "$(stylesheet_href)?v=$(asset_version)"
    for (root, _, files) in walkdir(app.output_dir)
        for f in files
            endswith(f, ".html") || continue
            path = joinpath(root, f)
            content = read(path, String)
            if occursin("href=\"$(stylesheet_href)\"", content)
                content = replace(
                    content,
                    "href=\"$(stylesheet_href)\"" => "href=\"$(versioned_href)\"";
                    count = 1,
                )
                write(path, content)
            end
        end
    end
end
