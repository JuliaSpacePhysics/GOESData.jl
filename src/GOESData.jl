module GOESData
using SpaceDataModel: getdata, getmeta, available, times, coords, units
export getdata, getmeta, available, times, coords, units
using Dates
using SpaceDataModel: SpaceDataModel, DataSource, DataVariable, Dataset, Registry, FilePattern, remotefiles, localize, resolve_url, parse_datetime, datadir
using NCDatasets: NCDatasets, NCDataset, dimnames
include("utils.jl")

export XRS, MPSH, SGPS, MAG, FLARES, flareclass, flareflux

const NGDC = "https://data.ngdc.noaa.gov/platforms/solar-space-observing-satellites/goes"
const GOESR_IDS = 16:19

# Samples of variable `v` are bad where its flag variable `flag(v, names)` (`nothing`: none) has the CF flag `meaning`
# (`good = false`) or lacks it (`good = true`).
struct Quality{F}
    flag::F
    meaning::String
    good::Bool
end

# Daily NetCDF files of one satellite's product, named by `patterns[i]` from its start time on.
struct L2Files{Q} <: DataSource
    patterns::Vector{Pair{DateTime, FilePattern}}
    quality::Q
    metadata::Dict{String, Any}
end
L2Files(pattern::AbstractString, metadata; kw...) = L2Files([typemin(DateTime) => pattern], metadata; kw...)
L2Files(patterns::AbstractVector, metadata; quality = nothing) = L2Files(Pair{DateTime, FilePattern}[from => FilePattern(p) for (from, p) in patterns], quality, _attrs(metadata))

# The parts `(a, b, x)` of `[t0, t1)` under each `from => x` of `schedule`, which holds until the next `from`.
function _segments(schedule, t0, t1)
    t0, t1 = _datetime(t0), _datetime(t1)
    parts = [(max(from, t0), min(i < length(schedule) ? first(schedule[i + 1]) : typemax(DateTime), t1), x) for (i, (from, x)) in enumerate(schedule)]
    return filter(((a, b, _),) -> a < b, parts)
end
_datetime(t::AbstractString) = parse_datetime(t)
_datetime(t) = DateTime(t)

function _files(s::L2Files, t0, t1; update = false, kw...)
    urls = reduce(vcat, (remotefiles(p, a, b; kw...) for (a, b, p) in _segments(s.patterns, t0, t1)); init = String[])
    return isempty(urls) ? String[] : localize(urls; update)
end

function SpaceDataModel.getdata(s::L2Files, t0::DateTime, t1::DateTime; mask = true, kw...)
    paths = _files(s, t0, t1; kw...)
    isempty(paths) && throw(ArgumentError("no $(s.metadata["title"]) files published over $t0 .. $t1; `available(ds, t0, t1)` lists the days published"))
    return L2Data(s, paths, t0, t1; mask)
end

SpaceDataModel.available(s::L2Files, t0, t1; kw...) =
    reduce(vcat, (SpaceDataModel.available(p, a, b; kw...) for (a, b, p) in _segments(s.patterns, t0, t1)); init = DateTime[])

# Variables by name, read when indexed, so a request for one reads only it, and no file stays open.
# Subtypes define `keys` (a `Vector{String}`) and `_read(d, name)`.
abstract type LazyVariables <: AbstractDict{String, DataVariable} end

Base.length(d::LazyVariables) = length(keys(d))
Base.haskey(d::LazyVariables, k::AbstractString) = k in keys(d)
Base.get(d::LazyVariables, k::AbstractString, default) = haskey(d, k) ? d[k] : default
Base.getindex(d::LazyVariables, k::AbstractString) = haskey(d, k) ? _read(d, String(k)) : throw(KeyError(k))
function Base.iterate(d::LazyVariables, i = 1)
    i > length(d) && return nothing
    k = keys(d)[i]
    return k => d[k], i + 1
end

struct L2Data <: LazyVariables
    source::L2Files
    paths::Vector{String}
    t0::DateTime
    t1::DateTime
    mask::Bool
    names::Vector{String}
end

# Product versions within a range can differ in variables; files of one version (name but date) share them.
function L2Data(s::L2Files, paths, t0, t1; mask = true)
    names = String[]
    for path in unique(p -> replace(basename(p), r"_d\d{8}_" => "_"), paths)
        NCDataset(path) do ds
            t = _timevar(ds)
            union!(names, (k for k in keys(ds) if k != t))
        end
    end
    return L2Data(s, paths, t0, t1, mask, names)
end

Base.keys(d::L2Data) = d.names

# Fill values become NaN for floats; integer variables (flags, counts) keep their raw values.
_decode(v, I) = _nan(v[I...])
_decode(v::NCDatasets.CFVariable{<:Union{Integer, Missing}}, I) = v.var[I...]
_nan(x) = x
_nan(x::AbstractArray{T}) where {T} = (S = nonmissingtype(T); S <: AbstractFloat ? S[coalesce(y, S(NaN)) for y in x] : x)

# Sample times are `time`, or in SGPS v1-v2 files `L2_SciData_TimeStamp`: found by their CF units "seconds since …".
function _timevar(ds)
    haskey(ds, "time") && return "time"
    k = findfirst(k -> contains(string(get(ds[k].attrib, "units", "")), " since "), keys(ds))
    isnothing(k) && throw(ArgumentError("$(NCDatasets.path(ds)) has no time variable"))
    return keys(ds)[k]
end

# Indices of the file's samples in `[t0, t1)` later than `last`. A flx1s file can start just before
# midnight, so a range ending at midnight misses that sample.
function _samples(t, t0, t1, last)
    idx = findall(x -> !ismissing(x) && t0 <= x < t1 && (isnothing(last) || x > last), t)
    return idx, isempty(idx) ? last : t[idx[end]]
end

# Layout and attributes come from the first file holding `name`; files without it (other product versions) are gaps.
function _read(d::L2Data, name)
    D, metadata, dims, coords, none = NCDataset(d.paths[findfirst(p -> NCDataset(ds -> haskey(ds, name), p), d.paths)]) do ds
        v = ds[name]
        tdim = only(dimnames(ds[_timevar(ds)]))
        D = findfirst(==(tdim), dimnames(v))
        D, merge(d.source.metadata, Dict{String, Any}(v.attrib)), _dimcoords(ds, v, tdim), _auxcoords(ds, v, tdim),
            isnothing(D) ? _whole(v) : _decode(v, ntuple(i -> i == D ? (1:0) : Colon(), ndims(v)))
    end
    isnothing(D) && return DataVariable(none; name, metadata)
    q = d.source.quality
    times = DateTime[]
    chunks = AbstractArray[none]
    prev = nothing
    for path in d.paths
        NCDataset(path) do ds
            haskey(ds, name) || return
            t = ds[_timevar(ds)][:]
            idx, prev = _samples(t, d.t0, d.t1, prev)
            isempty(idx) && return
            v = ds[name]
            r = first(idx):idx[end]
            x = _decode(v, ntuple(i -> i == D ? r : Colon(), ndims(v)))
            flag = d.mask && !isnothing(q) ? q.flag(name, keys(ds)) : nothing
            isnothing(flag) || _mask!(x, D, _isbad(q, ds[flag], r))
            push!(chunks, selectdim(x, D, idx .- (first(r) - 1)))
            append!(times, t[idx])
        end
    end
    return DataVariable(_catdim(chunks, D); time = D => times, dims, coords, name, metadata)
end

# `cat(chunks...; dims = D)` recurses over its arguments and overflows the stack at a few thousand daily files.
function _catdim(chunks, D)
    c = first(chunks)
    n = sum(x -> size(x, D), chunks)
    out = similar(c, mapreduce(eltype, promote_type, chunks), ntuple(i -> i == D ? n : size(c, i), ndims(c)))
    i = 0
    for x in chunks
        k = size(x, D)
        selectdim(out, D, (i + 1):(i + k)) .= x
        i += k
    end
    return out
end

function _isbad(q::Quality, flag, r)
    a = flag.attrib
    i = findfirst(==(q.meaning), split(a["flag_meanings"]))
    isnothing(i) && throw(ArgumentError("$(NCDatasets.name(flag)) has no flag meaning $(q.meaning)"))
    value = a["flag_values"][i]
    m = haskey(a, "flag_masks") ? a["flag_masks"][i] : ~zero(value)
    return [(x & m == value) != q.good for x in flag.var[r]]
end

_mask!(x::AbstractArray{<:AbstractFloat}, D, bad) = (selectdim(x, D, bad) .= NaN; x)
_mask!(x, D, bad) = x

# CF coordinate variables (1-D, named as their dimension) of the non-time dimensions.
function _dimcoords(ds, v, tdim)
    return [i => _named(ds, dim) for (i, dim) in enumerate(dimnames(v)) if dim != tdim && haskey(ds, dim) && dimnames(ds[dim]) == (dim,)]
end

# Variables spanning exactly the non-time dimensions of `v`, e.g. the energies of each channel and telescope.
function _auxcoords(ds, v, tdim)
    vdims = dimnames(v)
    rest = filter(!=(tdim), vdims)
    isempty(rest) && return []
    return [Tuple(findfirst(==(dim), vdims) for dim in dimnames(ds[k])) => _named(ds, k)
        for k in keys(ds) if !(k in vdims) && !(tdim in dimnames(ds[k])) && Set(dimnames(ds[k])) == Set(rest)]
end

_whole(v) = ndims(v) == 0 ? fill(_decode(v, ())) : _decode(v, ntuple(_ -> Colon(), ndims(v)))
_named(ds, k) = (v = ds[k]; DataVariable(_whole(v); name = k, metadata = Dict{String, Any}(v.attrib)))

const CADENCE = Dict("avg1m" => "PT1M", "avg5m" => "PT5M", "flx1s" => "PT1S")
const LICENSE = "These data may be redistributed and used without restriction."

# XRS irradiances (`xrsb_flux`, `xrsb2_flux_observed`, …) by their channel's flag: `xrsb_flag` (`xrsb_flags` in the 1-s and GOES 8-12 files).
function _xrsflag(name, names)
    m = match(r"^(xrs[ab]\d?)_flux", name)
    isnothing(m) && return nothing
    return something((k for k in (m[1] * "_flag", m[1] * "_flags") if k in names)..., nothing)
end

# NOAA's `good_data` excludes eclipses, bad data, saturation (GOES 8-12) and post-eclipse temperature recovery (GOES 13-15); it keeps interpolated samples.
const XRS_QUALITY = Quality(_xrsflag, "good_data", true)
# `b_quality` summarizes the field's quality in every frame: good, degraded or bad.
const MAG_QUALITY = Quality((name, names) -> startswith(name, "b_") && name != "b_quality" && "b_quality" in names ? "b_quality" : nothing, "bad", false)

# Every GOES-R L2 product shares one layout. The instrument abbreviation repeats in the directory and
# the file name; science-quality products carry a `_science` directory suffix and the `sci_` prefix.
# `prefixes(datatype)` lists `from => prefix`: the file name prefix from each time on.
function _goesr(instrument, stem, datatypes; science = true, prefixes = Returns([typemin(DateTime) => science ? "sci" : "dn"]), quality = nothing, metadata)
    rows = Dataset[]
    for id in GOESR_IDS, datatype in datatypes
        dir = science ? "$stem-l2-$(datatype)_science" : "$stem-l2-$datatype"
        patterns = [from => "$NGDC/goes$id/l2/data/$dir/{t:yyyy}/{t:mm}/$(prefix)_$stem-l2-$(datatype)_g$(id)_d{t:yyyymmdd}_v{version}.nc" for (from, prefix) in prefixes(datatype)]
        meta = merge(_attrs(metadata), Dict("title" => "GOES-$id $instrument $datatype", "platform" => "GOES-$id", "cadence" => CADENCE[datatype]))
        source = L2Files(patterns, meta; quality)
        push!(rows, Dataset("GOES-$id $instrument $datatype", source; selectors = (; satellite = id, datatype), metadata = meta))
    end
    return rows
end

const XRS_METADATA = (;
    source = "https://www.ncei.noaa.gov/products/goes-r-extreme-ultraviolet-xray-irradiance",
    references = "Machol, J. L., et al. (2026). GOES-R Series X-Ray Sensor (XRS): 2. On-orbit measurements and calibrations. Journal of Geophysical Research: Space Physics, 131, e2026JA035181. https://doi.org/10.1029/2026JA035181",
    license = LICENSE,
)

const LEGACY_IDS = 8:15
const LEGACY_METADATA = (;
    source = "https://www.ncei.noaa.gov/products/goes-1-15/space-weather-instruments",
    references = "Mothersbaugh, J., Machol, J., & Zetterlund, E. (2025). README for science-quality GOES 8-15 XRS data. NOAA NCEI. https://www.ncei.noaa.gov/data/goes-space-environment-monitor/access/science/xrs/GOES_1-15_XRS_Science-Quality_Data_Readme.pdf",
    license = LICENSE,
)

# NCEI's reprocessed GOES 8-15 XRS 1-minute averages follow the GOES-R avg1m layout, with fewer variables.
function _legacy_xrs(id)
    g = lpad(id, 2, '0')
    pattern = "https://www.ncei.noaa.gov/data/goes-space-environment-monitor/access/science/xrs/goes$g/xrsf-l2-avg1m_science/{t:yyyy}/{t:mm}/sci_xrsf-l2-avg1m_g$(g)_d{t:yyyymmdd}_v{version}.nc"
    meta = merge(_attrs(LEGACY_METADATA), Dict("title" => "GOES-$id XRS avg1m", "platform" => "GOES-$id", "cadence" => "PT1M"))
    return Dataset("GOES-$id XRS avg1m", L2Files(pattern, meta; quality = XRS_QUALITY); selectors = (; satellite = id, datatype = "avg1m"), metadata = meta)
end

# NCEI's primary and secondary XRS satellites from 1995-03 on, for science-quality data (GOES 8-19):
# Table 11 of the GOES 8-15 XRS readme (28 October 2025), matching Figure 1 of the GOES-R XRS L2 User's Guide.
# The GOES Flare Report readme (June 2026, Table 5) uses operational designations instead (GOES-10 in
# 2007-04..2008-02, GOES-15 until 2019-12-09).
const XRS_SCHEDULE = Pair{DateTime, Tuple{Int, Union{Int, Nothing}}}[
    DateTime(1995, 3, 1) => (8, 7),
    DateTime(1998, 7, 27) => (8, 10),
    DateTime(2003, 4, 8, 15) => (10, 12),
    DateTime(2003, 5, 15, 15) => (12, 10),
    DateTime(2006, 6, 28) => (12, 11),
    DateTime(2007, 1, 1) => (10, 11),
    DateTime(2007, 4, 12) => (11, 10),
    DateTime(2008, 2, 10, 16, 30) => (10, nothing),
    DateTime(2009, 12, 1) => (14, nothing),
    DateTime(2010, 9, 1) => (14, 15),
    DateTime(2010, 10, 28) => (15, nothing),
    DateTime(2011, 9, 1) => (15, 14),
    DateTime(2012, 10, 23, 16) => (14, 15),
    DateTime(2012, 11, 19, 16, 31) => (15, 14),
    DateTime(2015, 1, 26, 16, 1) => (15, 13),
    DateTime(2015, 5, 21, 18) => (14, 13),
    DateTime(2015, 6, 9, 16, 25) => (15, 13),
    DateTime(2016, 5, 3, 13) => (13, 14),
    DateTime(2016, 5, 12, 17, 30) => (14, 13),
    DateTime(2016, 5, 16, 17) => (14, 15),
    DateTime(2016, 6, 9, 17, 30) => (15, 13),
    DateTime(2017, 2, 7) => (16, 15),
    DateTime(2018, 6, 1) => (16, 17),
    DateTime(2023, 1, 10) => (16, 18),
    DateTime(2025, 4, 7) => (18, 19),
]

function _project_schedule(schedule, f, sources)
    out = Pair{DateTime, Union{Int, Nothing}}[]
    for (t, v) in schedule
        x = f(v)
        x = (!isnothing(x) && haskey(sources, x)) ? x : nothing
        isempty(out) && isnothing(x) && continue
        (isempty(out) || last(out[end]) != x) && push!(out, t => x)
    end
    return out
end

struct ScheduledXRS <: DataSource
    sources::Dict{Int, L2Files}
    schedule::Vector{Pair{DateTime, Union{Int, Nothing}}}
    role::String
    metadata::Dict{String, Any}
end

function SpaceDataModel.getdata(s::ScheduledXRS, t0::DateTime, t1::DateTime; mask = true, kw...)
    parts = Tuple{L2Data, Int}[]
    for (a, b, id) in _segments(s.schedule, t0, t1)
        isnothing(id) && continue
        src = s.sources[id]
        paths = _files(src, a, b; kw...)
        isempty(paths) || push!(parts, (L2Data(src, paths, a, b; mask), id))
    end
    return ScheduledData(s, parts)
end

function SpaceDataModel.available(s::ScheduledXRS, t0, t1; kw...)
    days = DateTime[]
    for (a, b, id) in _segments(s.schedule, t0, t1)
        isnothing(id) && continue
        append!(days, SpaceDataModel.available(s.sources[id], a, b; kw...))
    end
    return unique!(days)
end

struct ScheduledData <: LazyVariables
    source::ScheduledXRS
    parts::Vector{Tuple{L2Data, Int}}
end

Base.keys(::ScheduledData) = ["xrsa_flux", "xrsb_flux"]

function _read(d::ScheduledData, name)
    vars = [(part[name], id) for (part, id) in d.parts]
    data = reduce(vcat, (parent(v) for (v, _) in vars); init = Float32[])
    time = reduce(vcat, (SpaceDataModel.times(v) for (v, _) in vars); init = DateTime[])
    satellite = reduce(vcat, (fill(id, length(v)) for (v, id) in vars); init = Int[])
    channel = name == "xrsa_flux" ? "XRS-A (0.05-0.4 nm)" : "XRS-B (0.1-0.8 nm)"
    metadata = merge(d.source.metadata, Dict{String, Any}("units" => "W/m2", "long_name" => "$channel irradiance of the $(d.source.role) GOES satellite"))
    sat = DataVariable(satellite; name = "satellite", metadata = Dict{String, Any}("long_name" => "GOES satellite number"))
    return DataVariable(data; time, coords = (1 => sat,), name, metadata)
end

const _XRS_ROWS = vcat(map(_legacy_xrs, LEGACY_IDS), _goesr("XRS", "xrsf", ("avg1m", "flx1s"); quality = XRS_QUALITY, metadata = XRS_METADATA))
function _scheduled_xrs(role, f, datatype)
    sources = Dict(parse(Int, ds.selectors.satellite) => ds.source for ds in _XRS_ROWS if ds.selectors.datatype == datatype)
    schedule = _project_schedule(XRS_SCHEDULE, f, sources)
    meta = _attrs((;
        title = "XRS $datatype of the $role GOES satellite",
        source = datatype == "avg1m" ? LEGACY_METADATA.source * "; " * XRS_METADATA.source : XRS_METADATA.source,
        references = datatype == "avg1m" ? LEGACY_METADATA.references * "; " * XRS_METADATA.references : XRS_METADATA.references,
        license = LICENSE,
        cadence = CADENCE[datatype],
    ))
    return Dataset("XRS $role $datatype", ScheduledXRS(sources, schedule, role, meta); selectors = (; satellite = role, datatype), metadata = meta)
end

const _XRS_ROLES = [
    _scheduled_xrs(role, f, datatype)
    for (role, f) in ("primary" => first, "secondary" => last)
    for datatype in ("avg1m", "flx1s")
]

const XRS = Registry("XRS", [_XRS_ROLES; _XRS_ROWS]; defaults = (; satellite = "primary", datatype = "avg1m"))

const MPSH = Registry(
    "MPSH", _goesr("MPS-HI", "mpsh", ("avg1m", "avg5m"); metadata = (;
        source = "https://www.ncei.noaa.gov/products/goes-r-space-environment-in-situ", doi = "10.25921/WC4V-EW90", license = LICENSE,
        references = "Kress, B. T., Rodriguez, J. V., & Codrescu, S. (2018). GOES-R Series Space Environment In-Situ Suite (SEISS) Level 2 Products [Dataset]. NOAA NCEI. https://doi.org/10.25921/WC4V-EW90",
    )); defaults = (; datatype = "avg1m")
)

# NCEI's SGPS directories hold `dn_` avg1m files (v1-v2) until 2022-04-30 and `sci_` files (v3) from 2022-04-25;
# avg5m files are all `sci_` (v1-v3). The versions differ in variables and time variable.
const SGPS_PREFIXES = Dict("avg1m" => [typemin(DateTime) => "dn", DateTime(2022, 4, 25) => "sci"], "avg5m" => [typemin(DateTime) => "sci"])

const SGPS = Registry(
    "SGPS", _goesr("SGPS", "sgps", ("avg1m", "avg5m"); science = false, prefixes = dt -> SGPS_PREFIXES[dt], metadata = (;
        source = "https://www.ncei.noaa.gov/products/goes-r-space-environment-in-situ", doi = "10.25921/WC4V-EW90", license = LICENSE,
        references = "Kress, B. T., et al. (2021). Observations from NOAA's newest solar proton sensor. Space Weather, 19, e2021SW002750. https://doi.org/10.1029/2021SW002750",
    )); defaults = (; datatype = "avg1m")
)

const MAG = Registry(
    "MAG", _goesr("MAG", "magn", ("avg1m",); science = false, quality = MAG_QUALITY, metadata = (;
        source = "https://www.ncei.noaa.gov/products/goes-r-magnetometer", doi = "10.25921/H2TQ-PC59", license = LICENSE,
        references = "Loto'aniu, P. T. M., Califf, S., Codrescu, S., & Singer, H. J. (2018). GOES-R Series Magnetometer (MAG) Level 2 Products [Dataset]. NOAA NCEI. https://doi.org/10.25921/H2TQ-PC59",
    )); defaults = (; datatype = "avg1m")
)

include("goesflares.jl")

end
