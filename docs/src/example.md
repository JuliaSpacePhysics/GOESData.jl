# Example: X8.6 flare

The X8.6 flare of 2024-05-14 in the primary satellite's X-ray irradiance, with the flares of the NCEI flare report, MPS-HI protons and the magnetic field:

```@example goes
using GOESData, Dates
using CairoMakie

t0, t1 = DateTime(2024, 5, 14, 12), DateTime(2024, 5, 14, 20)
xrsa = getdata(XRS[]["xrsa_flux"], t0, t1)
xrsb = getdata(XRS[]["xrsb_flux"], t0, t1)
flares = filter(f -> f.peak_flux >= flareflux("M1"), FLARES(t0, t1))
protons = getdata(MPSH[satellite = 16]["AvgDiffProtonFlux"], t0, t1)  # channel × telescope × time
b = getdata(MAG[satellite = 18]["b_total"], t0, t1)

f = Figure()
ax1 = Axis(f[1, 1]; yscale = log10, ylabel = "X-ray ($(units(xrsb)))")
lines!(ax1, times(xrsa), parent(xrsa); label = "XRS-A 0.05-0.4 nm")
lines!(ax1, times(xrsb), parent(xrsb); label = "XRS-B 0.1-0.8 nm")
scatter!(ax1, [f.peak for f in flares], [f.peak_flux for f in flares]; color = :black, label = "M/X flares")
Legend(f[1, 2], ax1)
ax2 = Axis(f[2, 1]; yscale = log10, ylabel = "GOES-16 protons")
for ch in 1:3
    lines!(ax2, times(protons), parent(protons)[ch, 1, :]; label = "P$ch, telescope 1")
end
Legend(f[2, 2], ax2)
ax3 = Axis(f[3, 1]; ylabel = "GOES-18 |B| ($(units(b)))")
lines!(ax3, times(b), parent(b))
linkxaxes!(ax1, ax2, ax3)
hidexdecorations!.((ax1, ax2); grid = false)
f
```
