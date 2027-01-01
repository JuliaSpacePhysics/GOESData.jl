using GOESData
using JuliaSpacePhysicsDocs

build_docs(
    GOESData;
    pages = [
        "Home" => "index.md",
        "Example: X8.6 flare" => "example.md",
    ],
    evaluate = typemax(Int),
)
