# GOESData

Space environment data of the Geostationary Operational Environmental Satellites (GOES).
Exports `XRS`, `MPSH`, `SGPS`, `MAG`, and SpaceDataModel's `getdata`, `getmeta`, `available`, `times`, `coords`, `units`.

L2 products from [NOAA NCEI](https://www.ngdc.noaa.gov/stp/satellite/goes-r.html): science-quality for XRS and MPS-HI. Each instrument's datasets are selected by `satellite` and `datatype` (`keys(XRS)` lists them):

```julia
using GOESData, Dates

t0, t1 = DateTime(2024, 5, 14), DateTime(2024, 5, 15)
d = getdata(XRS[satellite = 16, datatype = "flx1s"], t0, t1)     # one satellite: all variables, by name
keys(d), d["xrsa_flux"]
getdata(MAG[satellite = 18]["b_gsm"], t0, t1)                    # 3 × ntimes, nT
getdata(XRS[satellite = 16]["xrsb_flux"], t0, t1; mask = false)  # keep samples NOAA flags as bad
```

| Instrument | `satellite` | `datatype` | Main variables |
|---|---|---|---|
| `XRS` (X-Ray Sensor) | 16–19 | `avg1m` (default); `flx1s` (1 s) | `xrsa_flux` (0.05–0.4 nm), `xrsb_flux` (0.1–0.8 nm) irradiance, W/m² |
| `MPSH` (MPS-HI) | 16–19 | `avg1m` (default), `avg5m` | `AvgDiffElectronFlux` (50 keV–4 MeV), `AvgDiffProtonFlux` (80 keV–12 MeV): channel × telescope × time; `AvgIntElectronFlux` (>2 MeV) |
| `SGPS` (solar and galactic protons) | 16–19 | `avg1m` (default), `avg5m` | `AvgDiffProtonFlux` (1–500 MeV): channel × sensor × time; `AvgIntProtonFlux` (>500 MeV); `AvgDiffAlphaFlux` (2022-04-25 on) |
| `MAG` (magnetometer) | 16–19 | `avg1m` | `b_gsm`, `b_gse`, `b_epn`, `b_eci`, `b_vdh`, `b_brf` (3 × time, nT), `b_total`, `b_quality` |

GOES-16 data end 2025-04-07 and GOES-17 data in 2023; GOES-18 and -19 are current. Every dataset needs a `satellite`.

- **Variables**: NOAA's names and axis order, time last. Times are sample (averaging interval) starts. Metadata are NOAA's file attributes (`units`, `long_name`, `flag_meanings`, …) plus `source`, `references`, `doi`, `license`, `cadence`, `platform`. Per-channel quantities, such as the energies `DiffProtonEffectiveEnergy` (channel × telescope), are `coords(v, name)`. A variable missing from some product versions is a gap over those days (e.g. SGPS alphas before 2022-04-25).
- **Missing data**: float fill values are `NaN`; integer variables (flags, counts) are raw, their fill value in `_FillValue`. Unpublished days are gaps; a range without any published file throws `ArgumentError` (`available(ds, t0, t1)` lists published days).
- **Quality**: by default, samples NOAA flags as bad are `NaN` (`mask = false` keeps them):
  - XRS irradiances (`xrsb_flux`, `xrsb2_flux_observed`, …) unless their channel's flag (`xrsb_flag`, or `xrsb_flags`) is NOAA's `good_data`: eclipse and bad data for GOES-R `avg1m` (interpolated samples are kept); any flag for `flx1s` (eclipse, particle spike, calibration, off-point, …).
  - MAG `b_*` where `b_quality` is bad; degraded samples, e.g. arcjet firings, are kept.
  - MPSH and SGPS: none; their averages already exclude invalid 1-s samples, and `*DQF*Sum` count flagged ones.
- **Electron contamination** of GOES-R XRS is removed in `avg1m` `xrs*_flux` (`*_observed` is uncorrected, `*_electrons` the estimate); `electron_correction_flag` marks where it is significant. GOES-R XRS is not corrected for protons during strong SEP events.

Not here: MAG 10 Hz data (CDAWeb `DN_MAGN-L2-HIRES_G08` … `_G19`, same files, via CDAWeb.jl); GOES-R EUVS and SUVI; per-satellite flare summaries (`xrsf-l2-flsum`).

## References

- [GOES-R Space Weather Examples](https://cires-stp.github.io/goesr-spwx-examples/index.html)
