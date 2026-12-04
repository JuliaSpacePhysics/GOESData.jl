using GOESData
using SpaceDataModel.Testing: test_dataset
using Test
using Aqua
using Dates

@testset "Aqua" begin
    Aqua.test_all(GOESData)
end

@testset "GOES data" begin
    @test_throws ArgumentError MAG[satellite = 15]

    # A midnight endpoint is exclusive
    @test length(getdata(MAG[satellite = 16]["b_total"], Date(2020, 6, 1), Date(2020, 6, 3))) == 2880

    # X8.6 flare of 2024-05-14: peak 8.688e-4 W/m^2 at 16:51 in the NCEI flare report
    t0, t1 = DateTime(2024, 5, 14, 16), DateTime(2024, 5, 14, 18)
    test_dataset(XRS[satellite = 16], "xrsb_flux", t0, t1)
    b = getdata(XRS[satellite = 16]["xrsb_flux"], t0, t1)
    @test times(b)[argmax(b)] == DateTime(2024, 5, 14, 16, 51)
    @test maximum(b) ≈ 8.688e-4 rtol = 1.0e-3
    @test units(b) == "W/m2"

    # Equinox: GOES-16 is in Earth's shadow around 05 UT; NOAA flags eclipse (bit 1) and bad data (bit 2) as not good_data
    d = getdata(XRS[satellite = 16], Date(2020, 3, 20), Date(2020, 3, 21))
    x = d["xrsb_flux"]
    @test isnan.(x) == (d["xrsb_flag"] .& 0x03 .!= 0)
    @test all(t -> Time(4) < Time(t) < Time(6), times(x)[isnan.(x)])
    @test !any(isnan, getdata(XRS[satellite = 16]["xrsb_flux"], Date(2020, 3, 20), Date(2020, 3, 21); mask = false))

    # On 2025-04-07 00:00 primary changed GOES-16 -> GOES-18 and secondary GOES-18 -> GOES-19
    x = getdata(XRS[]["xrsb_flux"], DateTime(2025, 4, 6, 23), DateTime(2025, 4, 7, 1))
    @test coords(x, "satellite") == ifelse.(times(x) .< DateTime(2025, 4, 7), 16, 18) && length(x) == 120
    test_dataset(XRS[], "xrsb_flux", DateTime(2025, 4, 6, 23), DateTime(2025, 4, 7, 1); empty = (DateTime(1980), DateTime(1981)))
    s = getdata(XRS[satellite = "secondary"]["xrsb_flux"], DateTime(2025, 4, 6, 23), DateTime(2025, 4, 7, 1))
    @test coords(s, "satellite") == ifelse.(times(s) .< DateTime(2025, 4, 7), 18, 19) && length(s) == 120
    # 2008-03 has no designated secondary satellite
    test_dataset(XRS[satellite = "secondary"], "xrsb_flux", DateTime(2025, 4, 6, 23), DateTime(2025, 4, 7, 1); empty = (DateTime(2008, 3, 1), DateTime(2008, 3, 2)))
    @test available(XRS[], Date(2025, 4, 6), Date(2025, 4, 8)) == [DateTime(2025, 4, 6), DateTime(2025, 4, 7)]
    @test available(XRS[satellite = "secondary"], Date(2025, 4, 6), Date(2025, 4, 8)) == [DateTime(2025, 4, 6), DateTime(2025, 4, 7)]
    # 1-second primary/secondary XRS (GOES-R only; legacy ranges return empty)
    p1s = getdata(XRS[datatype = "flx1s"]["xrsb_flux"], DateTime(2024, 5, 14, 16, 50), DateTime(2024, 5, 14, 16, 52))
    s1s = getdata(XRS[satellite = "secondary", datatype = "flx1s"]["xrsb_flux"], DateTime(2024, 5, 14, 16, 50), DateTime(2024, 5, 14, 16, 52))
    @test all(==(16), coords(p1s, "satellite")) && all(==(18), coords(s1s, "satellite")) && length(p1s) == 120 && length(s1s) == 120
    @test isempty(getdata(XRS[datatype = "flx1s"]["xrsb_flux"], Date(2015, 1, 1), Date(2015, 1, 2)))

    # X9.3 flare of 2017-09-06 in GOES-15 operational data, which were scaled by 0.7 for XRS-B; science data are not
    @test maximum(getdata(XRS[satellite = 15]["xrsb_flux"], DateTime(2017, 9, 6, 11), DateTime(2017, 9, 6, 13))) ≈ 9.3e-4 / 0.7 rtol = 0.02

    # NCEI flare report: the X8.6 flare of 2024-05-14 from AR 13664
    ev = FLARES(Date(2024, 5, 14), Date(2024, 5, 15))
    @test issorted(ev; by = e -> e.start) && all(e -> Date(2024, 5, 14) <= e.start < Date(2024, 5, 15), ev)
    x = only(filter(e -> e.class == "X8.6", ev))
    @test (x.start, x.peak, x.stop) == (DateTime(2024, 5, 14, 16, 46), DateTime(2024, 5, 14, 16, 51), DateTime(2024, 5, 14, 17, 1))
    @test x.peak_flux == 8.688e-4 && x.satellite == 16 && x.active_region == 13664
    # SWPC's region "0003" of 2002-06-15 is AR 10003; AR 9997, numbered before AR 10000, flared on 2002-06-23
    ar = Dict(r.start => r.active_region for r in FLARES(Date(2002, 6, 15), Date(2002, 6, 24)))
    @test ar[DateTime(2002, 6, 15, 20, 51)] == 10003 && ar[DateTime(2002, 6, 23, 2, 9)] == 9997
    # NOAA truncates: 4.19e-5 W/m^2 is M4.1
    @test flareclass(4.19e-5) == "M4.1" && flareclass(4.1e-5) == "M4.1" && flareclass(x.peak_flux) == "X8.6" && flareclass(2.461e-3) == "X24.6"
    @test flareflux("M1.2") == 1.2e-5 && flareflux("X") == 1.0e-4
    @test_throws ArgumentError flareflux("Q1")

    p = getdata(MPSH[satellite = 16]["AvgDiffProtonFlux"], Date(2020, 6, 1), DateTime(2020, 6, 1, 1))
    @test size(p) == (11, 5, 60) && size(coords(p, "DiffProtonEffectiveEnergy")) == (11, 5)

    # SGPS avg1m: `dn_` files (v1-v2, time `L2_SciData_TimeStamp`) until 2022-04-24, `sci_` (v3, time `time`, alphas) after
    test_dataset(SGPS[satellite = 18], "AvgDiffProtonFlux", DateTime(2024, 5, 11), DateTime(2024, 5, 11, 2))
    test_dataset(SGPS[satellite = 16], "AvgDiffProtonFlux", DateTime(2021, 10, 28, 15), DateTime(2021, 10, 28, 17))
    d = getdata(SGPS[satellite = 16], Date(2022, 4, 24), Date(2022, 4, 26))
    @test size(d["AvgDiffProtonFlux"]) == (13, 2, 2880) && first(times(d["AvgDiffAlphaFlux"])) == DateTime(2022, 4, 25)

    # Concatenating one chunk per daily file of a solar cycle
    chunks = [fill(Float32(i), 2, 3, 1) for i in 1:3000]
    @test GOESData._catdim(chunks, 3) == reshape(repeat(1:3000; inner = 6), 2, 3, 3000)
end
