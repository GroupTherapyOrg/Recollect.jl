using Documenter
using Recall

DocMeta.setdocmeta!(Recall, :DocTestSetup, :(using Recall); recursive = true)

makedocs(
    sitename = "Recall.jl",
    modules = [Recall],
    format = Documenter.HTML(
        prettyurls = get(ENV, "CI", nothing) == "true",
    ),
    pages = [
        "Home" => "index.md",
    ],
    checkdocs = :none,
)
