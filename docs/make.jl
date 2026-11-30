using GOESData
using Documenter

# Home is README.md with its code blocks evaluated, so the README stays the one source.
let readme = read(joinpath(pkgdir(GOESData), "README.md"), String)
    readme = replace(readme, "```julia\n" => "```@repl readme\n")
    write(joinpath(@__DIR__, "src", "index.md"), "```@meta\nEditURL = \"../../README.md\"\n```\n\n", readme)
end

# Documenter's `@repl` output is truncated to `displaysize()`, which reads LINES; keep long arrays short.
ENV["LINES"] = "12"

makedocs(;
    modules = [GOESData],
    authors = "Beforerr <zzj956959688@gmail.com> and contributors",
    sitename = "GOESData.jl",
    format = Documenter.HTML(;
        canonical = "https://JuliaSpacePhysics.github.io/GOESData.jl",
    ),
    pages = [
        "Home" => "index.md",
        "Example: X8.6 flare" => "example.md",
    ],
)

deploydocs(;
    repo = "github.com/JuliaSpacePhysics/GOESData.jl",
)
