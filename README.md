# GOESData

Space environment data of the Geostationary Operational Environmental Satellites (GOES): solar X-ray irradiance, energetic particle fluxes, magnetic field, and NOAA's flare report.

L2 products from [NOAA NCEI](https://www.ngdc.noaa.gov/stp/satellite/goes-r.html): science-quality for XRS and MPS-HI.

## Quickstart

```julia
using Pkg; Pkg.add("GOESData")
using GOESData, Dates

# X-class flares of one day, from NOAA's flare report
t0, t1 = DateTime(2024, 5, 14), DateTime(2024, 5, 15)
flares = getdata(FLARES, t0, t1)
[(; f.peak, f.class, f.active_region) for f in flares if startswith(f.class, "X")]

# The strongest one in the X-ray irradiance: XRS-B (0.1–0.8 nm) of the primary satellite, 1-min averages
xrsb = getdata(XRS[]["xrsb_flux"], t0, t1)
peak, i = findmax(xrsb)
peak, units(xrsb)
times(xrsb)[i], flareclass(peak)
coords(xrsb, "satellite")[i]                       # the primary satellite at that time

# Magnetic field at GOES-18, 3 × time
b = getdata(MAG[satellite = 18]["b_gsm"], t0, t1)
size(b), units(b)
```

See the [example](docs/src/example.md) for a plot of this flare with protons and the magnetic field.

## Datasets

Besides the instruments below, GOESData exports `FLARES`, `flareclass`, `flareflux`, and SpaceDataModel's `getdata`, `getmeta`, `available`, `times`, `coords` and `units`.
Each instrument's datasets are selected by `satellite` and `datatype` (`keys(XRS)` lists them):

```julia
d = getdata(XRS[satellite = 16, datatype = "flx1s"], t0, t1)     # one satellite at 1 s: all variables
keys(d)
size(d["xrsb_flux"])
getdata(XRS[satellite = 16]["xrsb_flux"], t0, t1; mask = false); # keep samples NOAA flags as bad
```

| Instrument | `satellite` | `datatype` | Main variables |
|---|---|---|---|
| `XRS` (X-Ray Sensor) | `"primary"` (default), `"secondary"`, 16–19, 8–15 | `avg1m` (default); `flx1s` (1 s, GOES-R only) | `xrsa_flux` (0.05–0.4 nm), `xrsb_flux` (0.1–0.8 nm) irradiance, W/m² |
| `MPSH` (MPS-HI) | 16–19 | `avg1m` (default), `avg5m` | `AvgDiffElectronFlux` (50 keV–4 MeV), `AvgDiffProtonFlux` (80 keV–12 MeV): channel × telescope × time; `AvgIntElectronFlux` (>2 MeV) |
| `SGPS` (solar and galactic protons) | 16–19 | `avg1m` (default), `avg5m` | `AvgDiffProtonFlux` (1–500 MeV): channel × sensor × time; `AvgIntProtonFlux` (>500 MeV); `AvgDiffAlphaFlux` (2022-04-25 on) |
| `MAG` (magnetometer) | 16–19 | `avg1m` | `b_gsm`, `b_gse`, `b_epn`, `b_eci`, `b_vdh`, `b_brf` (3 × time, nT), `b_total`, `b_quality` |

GOES-16 data end 2025-04-07 and GOES-17 data in 2023; GOES-18 and -19 are current. `MAG`, `MPSH` and `SGPS` need a `satellite`.

- **Variables**: NOAA's names and axis order, time last. Times are sample (averaging interval) starts. Metadata are NOAA's file attributes (`units`, `long_name`, `flag_meanings`, …) plus `source`, `references`, `doi`, `license`, `cadence`, `platform`. Per-channel quantities, such as the energies `DiffProtonEffectiveEnergy` (channel × telescope), are `coords(v, name)`. A variable missing from some product versions is a gap over those days (e.g. SGPS alphas before 2022-04-25).
- **Missing data**: float fill values are `NaN`; integer variables (flags, counts) are raw, their fill value in `_FillValue`. Unpublished days are gaps; a range without any published file throws `SpaceDataModel.NoDataError` (`available(ds, t0, t1)` lists published days), except `XRS` primary/secondary, which return empty variables.
- **Quality**: by default, samples NOAA flags as bad are `NaN` (`mask = false` keeps them):
  - XRS irradiances unless their channel's flag is NOAA's `good_data`: eclipse and bad data; also saturation (GOES 8–12), post-eclipse temperature recovery (GOES 13–15), and in `flx1s` any flag (particle spike, calibration, off-point, …). Interpolated `avg1m` samples are kept.
  - MAG `b_*` where `b_quality` is bad; degraded samples, e.g. arcjet firings, are kept.
  - MPSH and SGPS: none; their averages already exclude invalid 1-s samples, and `*DQF*Sum` count flagged ones.
- **Electron contamination** of GOES-R XRS is removed in `avg1m` `xrs*_flux` (`*_observed` is uncorrected, `*_electrons` the estimate); `electron_correction_flag` marks where it is significant. GOES-R XRS is not corrected for protons during strong SEP events.

## Primary and secondary XRS

`XRS[]` (`satellite = "primary"`) and `XRS[satellite = "secondary"]` stitch `xrsa_flux` and `xrsb_flux` across NCEI's designated primary and secondary XRS satellites (Table 11 of the [GOES 8–15 XRS readme](https://www.ncei.noaa.gov/data/goes-space-environment-monitor/access/science/xrs/GOES_1-15_XRS_Science-Quality_Data_Readme.pdf)): `avg1m` across GOES-8 to -19 (primary from 1995-03; secondary from 1998-07, with gaps in 2008-02–2010-09 and 2010-10–2011-09), and `flx1s` across GOES-R (primary from 2017-02, secondary from 2018-06). Each variable carries the per-sample satellite number in `coords(v, "satellite")`.

- Flagged primary samples (such as daily eclipses of up to 70 min near equinoxes) stay `NaN`; `XRS[satellite = "secondary"]` can fill them.
- NCEI's flare report follows operational designations instead (GOES-10 in 2007-04–2008-02, GOES-15 in 2017-02–2019-12); each `FLARES` row records its source in `r.satellite`.

GOES 8–15 data (`XRS[satellite = 8…15]`) are NCEI's reprocessed science-quality 1-minute averages: true irradiances, as GOES-R's, without the legacy operational scaling (0.7 for XRS-B, 0.85 for XRS-A) — so the 2017-09-06 X9.3 flare is 1.33e-3 W/m² (X13) here. Remaining differences: GOES 8–15 XRS-A is about 0.78 of GOES-16's (NCEI suspects the older calibration); NCEI recommends GOES-13 only for gap filling; GOES 8–12 sit at their minimum irradiance outside flares in parts of 2007–2009. Only 1-minute averages are provided (no 2–3 s data).

Not here: MAG 10 Hz data (CDAWeb `DN_MAGN-L2-HIRES_G08` … `_G19`, same files, via CDAWeb.jl); GOES-R EUVS and SUVI; per-satellite flare summaries (`xrsf-l2-flsum`).

## Flare report

```julia
may = FLARES("2024-05-01", "2024-06-01")
count(f -> startswith(f.class, "X"), may)
flareclass(8.688e-4), flareflux("M1.2")
```

`FLARES` is NCEI's [GOES flare report](https://data.ngdc.noaa.gov/platforms/solar-space-observing-satellites/goes/goes16/l2/docs/GOES_Flare_Report_ReadMe.pdf) (GOES-8 to -19, 1995 on, updated daily): one row per flare, from the primary satellite's science data where it saw the flare.
`getdata(FLARES, t0, t1)` returns a `Vector` of `NamedTuple` rows, the flares whose `start` is in `[t0, t1)`, sorted by `start`.
Times are UTC; absent values are `missing`.

| Field | |
|---|---|
| `start`, `peak`, `stop` | 1-min resolution; `stop` is when the XRS-B flux has fallen halfway from peak to background (`missing`, e.g. when the next flare began first) |
| `class` | NOAA class, e.g. `"X8.6"` |
| `peak_flux` | 1-min XRS-B peak irradiance, W/m², to 4 significant digits |
| `satellite` | GOES number |
| `background_flux` | XRS-B at `start`, W/m² |
| `fluence_to_peak`, `fluence` | XRS-B integrated from `start` to `peak`, to `stop`, J/m² |
| `active_region` | NOAA region number, e.g. 13664 |
| `swpc_lon`, `swpc_lat`, `swpc_location_source` | heliographic Stonyhurst location, degrees, from SWPC event reports, mostly optical observatories (`"HOL"`, `"LEA"`, …) |
| `xrs_lon`, `xrs_lat`, `xrs_hpc_x`, `xrs_hpc_y` | GOES-R XRS location (2017 on, C-class and above): Stonyhurst degrees (on disk only), helioprojective arcsec |
| `sequence` | position in a sequence of flares each starting before the previous ended |
| `saturated` | XRS saturated at the peak (4 flares, 2001–2005): `peak_flux` is a lower bound |

Classes before GOES-16 are those of the science data, not the scaled operational ones (see GOES 8–15 above).

Cached locally; recent data are refreshed automatically, `getdata(...; update = true)` forces a download.

`flareclass(flux)` is the class of a peak XRS-B irradiance in W/m², the mantissa truncated as NOAA does (`4.19e-5` is `"M4.1"`; `2.46e-3` is `"X24.6"`; below 1e-8, `"A0.5"`). `flareflux(class)` is its lower bound in W/m² (`"M1.2"` is `1.2e-5`, `"X"` is `1e-4`). For report rows, `class` is authoritative: NOAA classed the unrounded irradiance, so `flareclass(r.peak_flux)` is 0.1 higher for about 1% of rows.

## References

- [GOES-R Space Weather Examples](https://cires-stp.github.io/goesr-spwx-examples/index.html)
