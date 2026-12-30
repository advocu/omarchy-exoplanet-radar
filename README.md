# Exoplanet Radar

A bar widget for Omarchy that tracks confirmed exoplanets from the official NASA Exoplanet Archive (`pscomppars`).

![Exoplanet Radar preview](preview.png)

## What it shows

- **Bar icon:** A single monochrome icon, a solid host world with a tilted orbit and a small orbiting planet, drawn in your theme's bar colour. It fills the full bar height and is centred in the bar. It shows no count and no dot; the confirmed planet count is in the panel header.
- **Hologram mode (on by default):** The panel opens in the Asteroid Radar-style hologram look: cyan text and glow (`#3fd8ff` on dark themes, a darker cyan on light themes), faint scanlines, an occasional shine sweep or flicker, and a glowing orbit map. The `HOLO` pill in the top-right corner shows whether it is on. Click the `HOLO` pill or press `g` (`G`) to switch it off or on; your choice is remembered. Set `hologram` to `false` in settings to start without it.
- **Orbit map:** A moving vector diagram of the selected planet's host star, its water (Goldilocks) zone band, and its orbit drawn from real archive values. Every planet uses the same unified radar style. When a straight (linear) scale would squash the orbit or the water zone, the map switches to a `log scale`, shown as a small caption. If the archive lacks the star data needed to work out the water zone, the map shows a dashed `water zone data unavailable` note instead of a band. Orbit motion is **stylized** (every planet takes the same 48 seconds for one full loop, whatever its real orbital period, so you can see it move smoothly) and pauses automatically after 20 seconds of idle time or when you close the panel.
- **Spacious layout:** The panel opens at **760 × 900** (Omarchy shrinks it to fit smaller screens). On wide panels the orbit map sits on the left and the scorecard beside it on the right, which leaves room for **17–18 planet rows** in the table without scrolling. On narrow panels (under 660 px wide) the map and scorecard stack as before.
- **Scorecard:** Next to the map, a plain-English scorecard sums up the selected planet in three rows: `Water zone` (is it in the zone where liquid water could exist, with a `HOT | ZONE | COLD` bar showing where it sits), `Surface` (likely rocky, in between, or gas/ice) and `Temp` (temperature in °C first, with Kelvin in brackets).
- **Three pages** (always opens on page 1):
  1. **Latest** — newest discovery publications first, with a `NEW` tag for planets added after the bundled snapshot.
  2. **Goldilocks** — planets with a `YES` or `MAYBE` Goldilocks badge, closest first.
  3. **Closest** — nearest exoplanets to Earth in light-years (ly).

  Each page shows columns that differ from planet to planet. On wide panels (660 px or wider) every page shows seven columns. On narrow panels (under 660 px wide) the last column is hidden, leaving six:
  - **Latest:** `planet` · `star system` · `distance` · `size` · `year` · `mass` · `published` (narrow drops `published`)
  - **Goldilocks:** `planet` · `star system` · `distance` · `size` · `year` · `sunlight` · `temp` (narrow drops `temp`)
  - **Closest:** `planet` · `star system` · `distance` · `size` · `year` · `mass` · `temp` (narrow drops `temp`)

  What the new columns mean:
  - **size** — how wide the planet is compared with Earth.
  - **year** — how long one orbit takes (the planet's year length), shown in hours (`h`), days (`d`) or years (`yr`).
  - **mass** — how heavy the planet is. A mark in front tells you how sure that mass is: `≥` means a minimum mass (`Msini`, the lightest the planet can be), `~` means the mass was estimated from the planet's size (`M-R`), and no mark means the mass was measured directly.
  - **sunlight** — how much starlight the planet receives compared with Earth.
  - **temp** — the planet's temperature in °C.
  - **published** — the month the discovery was published.

  The table keeps units short so the columns fit: `× E` means "times Earth" (for size, mass or sunlight), and `× J` means "times Jupiter" (used for the mass of gas giants at or above 317.8 times Earth's mass). Press `Enter` on a planet to see the full units and whether its mass was measured, a minimum, or estimated from size.

  **Sort:** press `s` to reorder the current page. `s` only cycles columns that are visible on that page and width:
  - **Latest** (wide or narrow): `default` → `distance ↑` → `size ↓` → `year ↑` → `mass ↓` → back to `default`
  - **Goldilocks**, wide: `default` → `distance ↑` → `size ↓` → `year ↑` → `sunlight ↓` → `temp ↓` → back to `default`
  - **Closest**, wide: `default` → `distance ↑` → `size ↓` → `year ↑` → `mass ↓` → `temp ↓` → back to `default`
  - **Narrow** (under 660 px): Goldilocks and Closest drop `temp`, so the cycle ends after `sunlight ↓` or `mass ↓`. If the panel becomes narrow while sorted by `temp`, the sort returns to `default`.

  Planets with a missing value always go last. The active sort is shown at the right end of the tab row, for example `sort: year ↑`. Switching tabs with `1` / `2` / `3` or a tab click, or closing and reopening the panel, returns to the default order. While `/` search is open, `s` types the letter into the search box instead of sorting.

- **Search:** press `/` to open a search bar above the table, then type part of a planet or star system name (for example `TRAPPIST`). The current page is filtered as you type and shows how many matches there are. While searching, letters and digits go into the search box instead of triggering shortcuts; `↑` / `↓` still move through the matches and `Enter` opens details.
- **What's new:** after a daily refresh that finds newly listed planets, a one-line strip above the tabs shows them, for example `2 new today: Planet A, Planet B`. It stays hidden when nothing new arrived.
- **Observatory names:** the table no longer has a `facility` column. Press `Enter` on a planet to see the full official discovery facility name in the details.
- **Footer position:** the footer shows where you are in the list, for example `1 / 45` or `1 / 6,429`.

All distances are shown in **light-years (ly)** only. Missing archive fields are shown as `—`, never `0`. Disputed planets (`pl_controv_flag == 1`) are hidden; exact archive and excluded counts are recorded in `DATA-CREDITS.md`.

## What "Goldilocks" means (and does not mean)

For every planet, Exoplanet Radar shows a transparent three-point checklist:

1. **Zone (starlight):** Kopparapu et al. (2013/2014) conservative and optimistic habitable-zone boundaries from stellar temperature and starlight (`pl_insol`, or estimated from equilibrium temperature when `pl_insol` is missing).
2. **Rocky (size):** Planet radius `≤ 1.6 R⊕` is marked likely rocky (Rogers 2015), `1.6–2.0 R⊕` transitional, and `> 2.0 R⊕` likely gas/ice envelope.
3. **Temperate (temperature):** Equilibrium temperature between `175 K` and `320 K` (assuming no atmosphere).

Badges:
- **YES** — conservative zone + rocky + temperate (or temperature unknown)
- **MAYBE** — conservative or optimistic zone + rocky or transitional, but not all YES checks
- **NO** — outside the optimistic zone or radius `> 2.0 R⊕`
- **?** — zone or size unknown

**Caveat:** "Goldilocks" means a planet *could* hold liquid water on its surface if it has the right atmosphere. It is **not** proof of life or habitability.

## Daily refresh and offline fallback

**Requirement:** daily auto-refresh runs `update_catalog.py`, which needs **Python 3** (standard library only, no extra packages). Omarchy includes Python 3. Without `python3`, the widget still works from the bundled snapshot or the last saved cache, and the header shows the snapshot/cached label.

- **Bundled snapshot:** Ships with a verified offline snapshot (`exoplanets-data-1..4.js`), so the widget opens instantly even with no internet connection.
- **Once-a-day update:** Shortly after the shell starts, then once an hour (even while the panel is closed), and whenever you open the panel, the widget checks the cache. If it is missing or older than `refreshHours` (default `24` hours), `update_catalog.py` runs in the background (Python 3 standard library only, no third-party packages). It never blocks drawing. A refresh that hangs is stopped after 90 seconds.
- **Safe cache:** Downloads are capped, validated, and written atomically to `~/.cache/omarchy/exoplanet-radar/catalog.json` (respecting `XDG_CACHE_HOME`). If you are offline or the NASA API fails, the widget keeps your last good cache (or falls back to the bundled snapshot) and shows the status in the header:
  - `NASA Exoplanet Archive · updated 3 h ago`
  - `NASA Exoplanet Archive · updated 2 h ago · refresh failed` (the last refresh failed, but the saved data is still less than a day old)
  - `cached 2 d ago (offline)`
  - `snapshot 22 Dec 2026`

- **Resource limits:** The saved cache is used only if it is at most 16 MiB, has at most 20,000 rows, and has fields of at most 256 characters. Otherwise Exoplanet Radar falls back to the bundled snapshot.

## Keyboard shortcuts & controls

| Input | Action |
|---|---|
| Left-click bar icon | Open / close panel |
| Middle-click bar icon | Force refresh now |
| Click a row | Select that planet |
| Double-click a row | Open / close full details for that planet |
| Click a tab | Switch between Latest, Goldilocks, Closest |
| `1` / `2` / `3` | Switch between Latest, Goldilocks, Closest |
| `↑` / `↓` or `j` / `k` | Select previous / next planet |
| `PageUp` / `PageDown` / `Home` | Jump 10 rows / jump to top |
| `Enter` | Expand / collapse planet details |
| `g` / `G`, or click the `HOLO` pill | Turn hologram mode off or on |
| `r` | Force refresh now |
| `s` | Cycle the sort order of the current page (types `s` while search is open) |
| `/` | Start search (type to filter the current page) |
| `Backspace` | While searching: delete the last search character |
| `Esc` | Clear search first, then close details, then close panel |

## Settings

| Key | Default | Meaning |
|---|---|---|
| `refreshHours` | `24` | Auto-refresh interval in hours (1–168) |
| `showNewBadges` | `true` | Show `NEW` tags for recently added planets |
| `hologram` | `true` | Start in hologram mode (on by default since v1.2.0) |

## Screenshots

The preview image is the Goldilocks page (page 2) in dark hologram mode, with `Proxima Cen b` selected.

![Goldilocks page in dark hologram mode, Proxima Cen b selected](preview.png)

More views:

![Latest page in dark hologram mode](screenshots/02-latest-dark.png)

*Latest (page 1), dark hologram mode.*

![Closest page in dark hologram mode](screenshots/03-closest-dark.png)

*Closest (page 3), dark hologram mode.*

![Goldilocks page in light hologram mode, Proxima Cen b selected](screenshots/04-goldilocks-light.png)

*Goldilocks (page 2), light hologram mode.*

![Proxima Cen b details open on the Goldilocks page](screenshots/05-details-dark.png)

*Full details for `Proxima Cen b`, opened with `Enter` or a double-click.*

![Goldilocks page sorted by year length](screenshots/06-sorted-year-dark.png)

*Goldilocks sorted by year length (`sort: year ↑`), using the `s` key.*

## Install (Omarchy)

Copy this plugin folder into your Omarchy plugins directory (`~/.config/omarchy/plugins/io.github.advocu.exoplanet-radar/`), then enable **Exoplanet Radar** in your Omarchy bar settings and run `omarchy-restart-shell` if needed.

## Remove

Disable **Exoplanet Radar** in your Omarchy bar settings, remove the plugin folder and cache, and restart the shell:

```bash
rm -rf ~/.config/omarchy/plugins/io.github.advocu.exoplanet-radar ~/.cache/omarchy/exoplanet-radar
omarchy-restart-shell
```

## Data credits & license

All planet data comes from the NASA Exoplanet Archive (`pscomppars`). See `DATA-CREDITS.md` for full citations, retrieval date, and exact counts. Licensed under the MIT License (see `LICENSE`). The hologram mode is adapted from Asteroid Radar (MIT); see `THIRD_PARTY.md`.
