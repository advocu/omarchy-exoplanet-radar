# Data credits: Exoplanet Radar

## Source
Every data field shown by Exoplanet Radar comes from the **NASA Exoplanet Archive**, operated by Caltech/IPAC under contract with NASA. The archive records confirmed exoplanets found by Kepler, K2, TESS, Hubble, JWST, ESA Gaia, ESO, Keck and other facilities, so one daily query covers them all. Unconfirmed candidates are not included: the table used here, `pscomppars`, has one row per confirmed planet.

- Archive: https://exoplanetarchive.ipac.caltech.edu/
- TAP endpoint: `https://exoplanetarchive.ipac.caltech.edu/TAP/sync` (GET, `format=csv`)
- Table: `pscomppars` (composite parameters, one row per confirmed planet)
- Please acknowledge: "This research has made use of the NASA Exoplanet Archive, which is operated by the California Institute of Technology, under contract with the National Aeronautics and Space Administration under the Exoplanet Exploration Program."

Exact query:
```sql
select pl_name, hostname, sy_dist, sy_pnum, sy_snum, pl_rade, pl_bmasse, pl_bmassj, pl_bmassprov,
       pl_orbper, pl_orbsmax, pl_orbeccen, pl_eqt, pl_insol, st_teff, st_lum, st_rad, st_spectype,
       disc_year, disc_pubdate, disc_facility, disc_telescope, discoverymethod, pl_controv_flag
from pscomppars
```

## Retrieval
- Retrieved: 22 Dec 2026, 17:26:31 IST (11:56:31 UTC)
- Raw CSV: 1,553,379 bytes, sha256 `b3d296804d618087433bedf2115bfb0bd7f7d0c729dee5a9a85cceb7ba83f94f`

## Counts (22 Dec 2026)
| count | value |
|---|---|
| Archive total confirmed (`pscomppars` rows) | 6,488 |
| Disputed excluded (`pl_controv_flag == 1`) | 59 |
| Kept, non-disputed (shown in the plugin) | 6,429 |
| Goldilocks YES | 18 |
| Goldilocks MAYBE | 27 |
| Goldilocks NO | 6,278 |
| Goldilocks ? (unknown) | 106 |
| Closest: with distance | 6,401 |
| Closest: null distance (excluded from Closest, counted) | 28 |

Check: 6,488 = 6,429 + 59, and 18 + 27 + 6,278 + 106 = 6,429.

## Fields
| field | meaning | source |
|---|---|---|
| pl_name, hostname | planet and host star name | NASA Exoplanet Archive |
| sy_dist | distance from the Solar System, parsecs (never displayed) | NASA Exoplanet Archive |
| sy_pnum, sy_snum | planets and stars in the system | NASA Exoplanet Archive |
| pl_rade | planet radius, Earth radii | NASA Exoplanet Archive |
| pl_bmasse, pl_bmassj, pl_bmassprov | planet mass (Earth / Jupiter masses) and mass provenance | NASA Exoplanet Archive |
| pl_orbper, pl_orbsmax, pl_orbeccen | orbital period (days), semi-major axis (AU), eccentricity | NASA Exoplanet Archive |
| pl_eqt, pl_insol | equilibrium temperature (K), insolation (Earth = 1) | NASA Exoplanet Archive |
| st_teff, st_lum, st_rad, st_spectype | star temperature (K), log10 luminosity (solar), radius (solar), spectral type | NASA Exoplanet Archive |
| disc_year, disc_pubdate, disc_facility, disc_telescope, discoverymethod | discovery year, publication month (YYYY-MM), facility, telescope, method | NASA Exoplanet Archive |
| pl_controv_flag | disputed flag, used only to hide disputed planets | NASA Exoplanet Archive |

Derived by Exoplanet Radar (no new measurements): `distLy`, `goldilocks`, `hzZone`, `sizeClass`, `tempClass`, `insolUsed`, `insolSource`, `insolEstimated`, `teffApprox`, `planetClass`, `firstSeen`, `new`.
Missing archive values stay null and display as "—", never 0. Non-finite values (NaN, Infinity) and impossible values (such as a radius or star temperature of zero or below, or a negative distance) are treated as missing.

## Units
- 1 pc = 3.26156 ly. Distances are shown in light-years only, never parsecs: one decimal under 100 ly, whole number from 100 ly (a value that rounds to 100.0 is shown as "100 ly").
- Radius in R⊕; mass in M⊕ below 100 M⊕, otherwise MJ (M⊕ / 317.8), marked "min mass" when the provenance is Msini.
- Period in days, or years from 730 days. Orbit size in AU. Temperature in K, with °C (K − 273) in details.
- Publication dates are shown as "Mon YYYY". When the archive gives "YYYY-00" (month unknown), only the year is shown.

## Goldilocks checklist
- Habitable-zone limits: Kopparapu, R. K. et al. 2013, "Habitable Zones Around Main-Sequence Stars: New Estimates", ApJ 765, 131, and Kopparapu, R. K. et al. 2014, "Habitable Zones Around Main-Sequence Stars: Dependence on Planetary Mass", ApJ 787, L29, Table 1 (1 Earth-mass coefficients). S_eff = S_sun + a·T + b·T² + c·T³ + d·T⁴, T = st_teff − 5780.
- Starlight used: `pl_insol`; if missing, estimated as (pl_eqt / 255)⁴ and marked "estimated".
- The fit is valid for 2600–7200 K; `st_teff` outside that range is clamped to the nearest bound and marked "approx" (for example TRAPPIST-1 at 2,566 K).
- Rocky size: `pl_rade` ≤ 1.6 R⊕ likely rocky, 1.6–2.0 transitional, above 2.0 likely gas/ice envelope. The 1.6 R⊕ limit follows Rogers, L. A. 2015, "Most 1.6 Earth-radius Planets are Not Rocky", ApJ 801, 41.
- Temperate: `pl_eqt` 175–320 K. Equilibrium temperature assumes no atmosphere.
- Badges: NO = outside the optimistic zone, or radius > 2.0 R⊕ (even if the other check is unknown); ? = otherwise, when zone or size is unknown; YES = conservative zone + rocky + temperate (or temperature unknown); MAYBE = conservative or optimistic zone + rocky or transitional, but not all YES conditions.

**Caveat:** "Goldilocks" means a planet could have liquid water on its surface if it has the right atmosphere. It is not proof of life, and it is not a statement that the planet is inhabited.

## Dates and "NEW"
`releasedate` is not available in `pscomppars`, and `disc_pubdate` has month precision only. "Latest" is ordered by `disc_pubdate` (newest month first), then `firstSeen` (newest first), then `pl_name`. `firstSeen` is the date Exoplanet Radar first saw the planet name: the snapshot date for bundled planets, or the refresh date for planets that appear later. A planet is tagged NEW when it is not in the bundled snapshot.

## Refresh
`update_catalog.py` (python3 standard library only) refreshes at most once per 24 h unless `--force`, with a 30 s timeout, no redirects, an 8 MiB cap and one retry. It checks the columns, requires at least 6,000 archive rows and no drop of more than 10% from the previous count, writes `catalog.json` atomically, always writes `status.json`, and keeps the previous good cache on any error. Cache: `$XDG_CACHE_HOME/omarchy/exoplanet-radar/` (default `~/.cache/omarchy/exoplanet-radar/`).
