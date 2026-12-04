_attrs(kv) = Dict{String, Any}(String(k) => v for (k, v) in pairs(kv))

# Local copy of `url`, a file the provider rewrites in place, for a request ending at `t1`.
# Refetched when the request reaches values that may have changed since the download (`t1` within `revision` of it),
# at most once per `min_age`, so a session iterating over recent days downloads once.
_localize_series(url, t1; revision, update = false, min_age = Hour(1), dir = datadir()) =
    localize(url; dir, update = update === false ? ((_, fetched) -> t1 > fetched - revision && now(UTC) - fetched > min_age) : update)
