function flareclass(flux::Real)
    flux > 0 || throw(ArgumentError("flare class of a non-positive irradiance $flux"))
    e = clamp(floor(Int, log10(flux)), -8, -4)
    # Rounding to 12 digits first keeps e.g. 4.1e-5 / 1e-5 = 4.0999… from truncating to 4.0
    m = floor(Int, round(10flux / exp10(e); sigdigits = 12))
    return string("ABCMX"[e + 9], m ÷ 10, '.', m % 10)
end

function flareflux(class::AbstractString)
    m = match(r"^\s*([ABCMX])\s*(\d+(?:\.\d*)?)?\s*$"i, class)
    isnothing(m) && throw(ArgumentError("not a GOES flare class: $(repr(class))"))
    e = findfirst(uppercase(m[1][1]), "ABCMX") - 9
    return parse(Float64, string(something(m[2], "1"), "e", e))
end

const FLARE_REPORT = "$NGDC/multi/l2/data/xrsf-l2-flrpt_science/csv"
# The ReadMe documents daily updates and occasional SWPC location corrections but no revision lag; 60 days is unmeasured.
# Versions are renamed files, so a new version is fetched regardless.
const FLARE_REVISION = Day(60)

# NCEI's GOES flare report: one CSV file per year of flare peaks, rewritten daily for the current year.
struct FlareReport <: DataSource
    pattern::FilePattern
    metadata::Dict{String, Any}
end

const FLARES = FlareReport(
    FilePattern("$FLARE_REPORT/sci_xrsf-l2-flrpt_geo_y{t:yyyy}_v{version}.csv"; cadence = Year(1)), _attrs((;
        source = "https://data.ngdc.noaa.gov/platforms/solar-space-observing-satellites/goes/multi/l2/data/xrsf-l2-flrpt_science/",
        references = "Lucas, E., & Machol, J. (2026). GOES Flare Report ReadMe. NOAA NCEI. https://data.ngdc.noaa.gov/platforms/solar-space-observing-satellites/goes/goes16/l2/docs/GOES_Flare_Report_ReadMe.pdf",
        license = LICENSE,
    ))
)

const FlareRow = NamedTuple{
    (
        :start, :peak, :stop, :class, :peak_flux, :satellite, :background_flux, :fluence_to_peak, :fluence, :active_region,
        :swpc_lon, :swpc_lat, :swpc_location_source, :xrs_lon, :xrs_lat, :xrs_hpc_x, :xrs_hpc_y, :sequence, :saturated,
    ),
    Tuple{
        DateTime, DateTime, Union{Missing, DateTime}, String, Float64, Int, Union{Missing, Float64}, Union{Missing, Float64}, Union{Missing, Float64}, Union{Missing, Int},
        Union{Missing, Float64}, Union{Missing, Float64}, Union{Missing, String}, Union{Missing, Float64}, Union{Missing, Float64}, Union{Missing, Float64}, Union{Missing, Float64}, Union{Missing, Int}, Bool,
    },
}

const _CSVTIME = dateformat"yyyy-mm-dd HH:MM:SS"

# SWPC writes NOAA region numbers modulo 10000 since AR 10000, numbered 2002-06-14 (Solar Region Summary of 2002-06-15);
# regions 99xx numbered before flared until 2002-06-23.
const AR_WRAP = DateTime(2002, 6, 14)
_region(::Missing, t) = missing
_region(ar, t) = ar >= 10000 || t < AR_WRAP || (ar >= 9000 && t < AR_WRAP + Month(1)) ? ar : ar + 10000

_csvtime(s) = DateTime(s, _CSVTIME)
_opt(f, s) = isempty(s) ? missing : f(s)

function _parse_flares(path)
    return open(path) do io
        header = split(rstrip(readline(io)), ',')
        col(name) = @something(findfirst(==(name), header), throw(ArgumentError("$path has no column $name")))
        c = map(col, (;
            peak = "time", start = "start_time", stop = "end_time", flux = "xrsb_irrad", class = "flare_class", satellite = "xrsb_irrad_source",
            background = "background_irrad", fluence_to_peak = "integrated_irrad_peak", fluence = "integrated_irrad_end", ar = "active_region",
            swpc_lon = "flare_loc_swpc_hgs_lon", swpc_lat = "flare_loc_swpc_hgs_lat", swpc_source = "flare_loc_swpc_source",
            xrs_lon = "flare_loc_xrs_hgs_lon", xrs_lat = "flare_loc_xrs_hgs_lat", xrs_x = "flare_loc_xrs_hpc_x", xrs_y = "flare_loc_xrs_hpc_y",
            sequence = "sequential_flare_num", saturated = "peak_saturated",
        ))
        float = s -> parse(Float64, s)
        int = s -> parse(Int, s)
        rows = FlareRow[]
        for line in eachline(io)
            f = split(rstrip(line), ',')
            length(f) == length(header) || continue
            start = _csvtime(f[c.start])
            push!(rows, FlareRow((
                start, _csvtime(f[c.peak]), _opt(_csvtime, f[c.stop]), String(f[c.class]), float(f[c.flux]),
                int(chopprefix(f[c.satellite], "GOES-")), _opt(float, f[c.background]), _opt(float, f[c.fluence_to_peak]), _opt(float, f[c.fluence]),
                _region(_opt(int, f[c.ar]), start), _opt(float, f[c.swpc_lon]), _opt(float, f[c.swpc_lat]), _opt(String, f[c.swpc_source]),
                _opt(float, f[c.xrs_lon]), _opt(float, f[c.xrs_lat]), _opt(float, f[c.xrs_x]), _opt(float, f[c.xrs_y]),
                _opt(int, f[c.sequence]), f[c.saturated] == "1",
            )))
        end
        rows
    end
end

# A flare is filed under the year of its peak, which follows its start by hours.
function SpaceDataModel.getdata(f::FlareReport, t0::DateTime, t1::DateTime; update = nothing, refresh = false, dir = datadir())
    rows = FlareRow[]
    for y in year(t0):year(t1 + Day(1))
        url = resolve_url(f.pattern(DateTime(y); version = "*"); refresh, dir)
        isnothing(url) && continue
        stop = min(t1 + Day(1), DateTime(y + 1)) + FLARE_REVISION
        policy = something(update, (_, fetched) -> fetched < stop && fetched + Hour(1) < now(UTC))
        path = localize(url; dir, update = policy)
        append!(rows, Iterators.filter(r -> t0 <= r.start < t1, _parse_flares(path)))
    end
    return sort!(rows; by = r -> r.start)
end
