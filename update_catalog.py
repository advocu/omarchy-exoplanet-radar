#!/usr/bin/env python3
"""Exoplanet Radar daily catalogue refresh (python3 stdlib only, self-contained).

Pulls confirmed exoplanets from the NASA Exoplanet Archive table pscomppars,
hides disputed planets (pl_controv_flag == 1), converts distances to light-years,
computes the Goldilocks checklist, marks NEW planets and writes catalog.json
atomically into the cache dir. status.json is written on every run. On any error
the previous good catalog.json is kept.

Usage:
  update_catalog.py                 refresh if catalog.json is older than 24 h
  update_catalog.py --force         refresh now
  update_catalog.py --snapshot [P]  fetch and write a snapshot catalog JSON to P
                                    (default: <repo>/snapshot/catalog.json)
  options: --cache-dir DIR, --max-age-hours H

Cache dir: $XDG_CACHE_HOME/omarchy/exoplanet-radar/ (default ~/.cache/omarchy/exoplanet-radar/).
Test hooks (never needed in normal use): EXOPLANET_RADAR_TAP_URL overrides the endpoint.
Prints exactly one status line.
"""
import argparse
import csv
import datetime as dt
import io
import json
import math
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

SCHEMA_VERSION = 1
PLUGIN = "Exoplanet Radar"
SOURCE = "NASA Exoplanet Archive"
TABLE = "pscomppars"
TAP_ENDPOINT = "https://exoplanetarchive.ipac.caltech.edu/TAP/sync"
COLUMNS = [
    "pl_name", "hostname", "sy_dist", "sy_pnum", "sy_snum", "pl_rade", "pl_bmasse", "pl_bmassj",
    "pl_bmassprov", "pl_orbper", "pl_orbsmax", "pl_orbeccen", "pl_eqt", "pl_insol", "st_teff",
    "st_lum", "st_rad", "st_spectype", "disc_year", "disc_pubdate", "disc_facility",
    "disc_telescope", "discoverymethod", "pl_controv_flag",
]
QUERY = "select " + ", ".join(COLUMNS) + " from pscomppars"
TIMEOUT_S = 30
MAX_BYTES = 8 * 1024 * 1024
ATTEMPTS = 2  # first try + one retry
MIN_ARCHIVE_ROWS = 6000
MAX_DROP = 0.10
DEFAULT_MAX_AGE_H = 24
PC_TO_LY = 3.26156
STRING_COLS = {"pl_name", "hostname", "pl_bmassprov", "st_spectype", "disc_pubdate",
               "disc_facility", "disc_telescope", "discoverymethod"}
INT_COLS = {"sy_pnum", "sy_snum", "disc_year", "pl_controv_flag"}
IST = dt.timezone(dt.timedelta(hours=5, minutes=30), "IST")

# ---------------------------------------------------------------- Goldilocks (blueprint section 8)
KOPPARAPU = {
    "recent_venus":       (1.776, 2.136e-4, 2.533e-8, -1.332e-11, -3.097e-15),
    "runaway_greenhouse": (1.107, 1.332e-4, 1.580e-8, -8.308e-12, -1.931e-15),
    "maximum_greenhouse": (0.356, 6.171e-5, 1.698e-9, -3.198e-12, -5.575e-16),
    "early_mars":         (0.320, 5.547e-5, 1.681e-9, -3.207e-12, -5.447e-16),
}
TEFF_MIN, TEFF_MAX = 2600.0, 7200.0


def _s_eff(limit, teff):
    s, a, b, c, d = KOPPARAPU[limit]
    t = teff - 5780.0
    return s + a * t + b * t * t + c * t ** 3 + d * t ** 4


def goldilocks(pl_insol=None, pl_eqt=None, pl_rade=None, st_teff=None):
    if pl_insol is not None:
        s, src = pl_insol, "insol"
    elif pl_eqt is not None and pl_eqt > 0:
        s, src = (pl_eqt / 255.0) ** 4, "eqt"
    else:
        s, src = None, None
    approx = False
    zone = "unknown"
    if s is not None and st_teff is not None:
        used = min(max(st_teff, TEFF_MIN), TEFF_MAX)
        approx = used != st_teff
        lim = {k: _s_eff(k, used) for k in KOPPARAPU}
        if lim["maximum_greenhouse"] <= s <= lim["runaway_greenhouse"]:
            zone = "conservative"
        elif lim["early_mars"] <= s <= lim["recent_venus"]:
            zone = "optimistic"
        else:
            zone = "outside"
    if pl_rade is None:
        size = "unknown"
    elif pl_rade <= 1.6:
        size = "rocky"
    elif pl_rade <= 2.0:
        size = "transitional"
    else:
        size = "large"
    if pl_eqt is None:
        temp = "unknown"
    else:
        temp = "temperate" if 175.0 <= pl_eqt <= 320.0 else "not temperate"
    if zone == "unknown" or size == "unknown":
        badge = "?"
    elif zone == "outside" or size == "large":
        badge = "NO"
    elif zone == "conservative" and size == "rocky" and temp in ("temperate", "unknown"):
        badge = "YES"
    else:
        badge = "MAYBE"
    return {"insolUsed": s, "insolSource": src, "estimated": src == "eqt", "approx": approx,
            "zone": zone, "size": size, "temp": temp, "badge": badge}


def planet_class(pl_rade):
    if pl_rade is None:
        return None
    if pl_rade < 1.25:
        return "Earth-sized"
    if pl_rade <= 2.0:
        return "Super-Earth"
    if pl_rade <= 6.0:
        return "Sub-Neptune/Neptune"
    return "Gas Giant"


# ---------------------------------------------------------------- helpers
class DataError(Exception):
    pass


def now_utc():
    return dt.datetime.now(dt.timezone.utc)


def iso_utc(t):
    return t.astimezone(dt.timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")


def iso_ist(t):
    return t.astimezone(IST).isoformat(timespec="seconds")


def default_cache_dir():
    base = os.environ.get("XDG_CACHE_HOME") or os.path.join(os.path.expanduser("~"), ".cache")
    return os.path.join(base, "omarchy", "exoplanet-radar")


def tap_url():
    base = os.environ.get("EXOPLANET_RADAR_TAP_URL") or TAP_ENDPOINT
    return base + "?" + urllib.parse.urlencode({"query": QUERY, "format": "csv"})


def atomic_write(path, data_bytes):
    tmp = path + ".tmp"
    try:
        with open(tmp, "wb") as f:
            f.write(data_bytes)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            try:
                os.remove(tmp)
            except OSError:
                pass


def write_json(path, obj):
    atomic_write(path, (json.dumps(obj, ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8"))


def read_json(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return None


# ---------------------------------------------------------------- fetch
class _NoRedirects(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise urllib.error.HTTPError(req.full_url, code, "redirect rejected (HTTP %s)" % code, headers, fp)


def fetch_csv(url=None, timeout=TIMEOUT_S, max_bytes=MAX_BYTES, attempts=ATTEMPTS, log=None):
    """GET the TAP CSV. Returns (bytes, info dict). Raises DataError after all attempts fail."""
    url = url or tap_url()
    opener = urllib.request.build_opener(_NoRedirects)
    errors = []
    for k in range(attempts):
        t0 = time.monotonic()
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "ExoplanetRadar/1.0 (python urllib)"})
            with opener.open(req, timeout=timeout) as resp:
                status = resp.getcode()
                if status != 200:
                    raise DataError("HTTP %s" % status)
                declared = resp.headers.get("Content-Length")
                chunks, total = [], 0
                while True:
                    chunk = resp.read(65536)
                    if not chunk:
                        break
                    total += len(chunk)
                    if total > max_bytes:
                        raise DataError("reply larger than %d bytes cap" % max_bytes)
                    chunks.append(chunk)
                data = b"".join(chunks)
                if declared is not None and declared.isdigit() and int(declared) != len(data):
                    raise DataError("truncated reply: %d of %s bytes" % (len(data), declared))
            info = {"url": url, "status": status, "bytes": len(data), "attempt": k + 1,
                    "seconds": round(time.monotonic() - t0, 2)}
            if log:
                log("fetch ok " + json.dumps(info))
            return data, info
        except urllib.error.HTTPError as ex:
            errors.append("HTTP %s %s" % (ex.code, ex.reason if ex.code < 300 or ex.code >= 400 else "redirect rejected"))
        except (urllib.error.URLError, OSError, TimeoutError) as ex:
            errors.append("%s: %s" % (type(ex).__name__, getattr(ex, "reason", ex)))
        except DataError as ex:
            errors.append(str(ex))
        if log:
            log("fetch attempt %d/%d failed: %s" % (k + 1, attempts, errors[-1]))
        if k + 1 < attempts:
            time.sleep(1.0)
    raise DataError("fetch failed: " + "; ".join(errors))


# ---------------------------------------------------------------- parse + validate
def _num(col, v, rowno):
    if v is None or v.strip() == "":
        return None
    try:
        if col in INT_COLS:
            return int(v)
        return float(v)
    except ValueError:
        raise DataError("row %d: bad number in %s: %r" % (rowno, col, v[:40]))


def parse_csv(data):
    """Parse and validate the archive CSV. Returns list of dicts (all confirmed rows)."""
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        raise DataError("reply is not UTF-8")
    if not text.endswith("\n"):
        raise DataError("truncated reply: no final newline")
    reader = csv.reader(io.StringIO(text))
    try:
        header = next(reader)
    except StopIteration:
        raise DataError("empty reply")
    header = [h.strip() for h in header]
    missing = [c for c in COLUMNS if c not in header]
    if missing:
        raise DataError("missing columns: " + ",".join(missing))
    idx = {c: header.index(c) for c in COLUMNS}
    rows, names = [], set()
    for n, rec in enumerate(reader, start=2):
        if not rec:
            continue
        if len(rec) != len(header):
            raise DataError("row %d: truncated or malformed (%d of %d fields)" % (n, len(rec), len(header)))
        row = {}
        for c in COLUMNS:
            v = rec[idx[c]]
            row[c] = (v.strip() or None) if c in STRING_COLS else _num(c, v, n)
        if not row["pl_name"] or not row["hostname"]:
            raise DataError("row %d: empty pl_name or hostname" % n)
        if row["pl_name"] in names:
            raise DataError("duplicate pl_name: " + row["pl_name"])
        if row["pl_controv_flag"] not in (0, 1):
            raise DataError("row %d: unexpected pl_controv_flag %r" % (n, row["pl_controv_flag"]))
        names.add(row["pl_name"])
        rows.append(row)
    return rows


def validate_counts(rows, prev_archive_total):
    if len(rows) < MIN_ARCHIVE_ROWS:
        raise DataError("only %d archive rows (< %d)" % (len(rows), MIN_ARCHIVE_ROWS))
    if prev_archive_total and len(rows) < prev_archive_total * (1 - MAX_DROP):
        raise DataError("archive rows %d more than 10%% below previous %d" % (len(rows), prev_archive_total))


# ---------------------------------------------------------------- build catalogue
def previous_state(prev):
    """Return (names->firstSeen, archiveTotal, snapshotDate) from a previous catalog dict."""
    if not isinstance(prev, dict) or not isinstance(prev.get("planets"), list):
        return None, None, None
    seen = {}
    for p in prev["planets"]:
        if isinstance(p, dict) and p.get("pl_name"):
            seen[p["pl_name"]] = p.get("firstSeen")
    counts = prev.get("counts") or {}
    return seen, counts.get("archiveTotal"), prev.get("snapshotDate")


def build_catalog(rows, fetched_at, prev=None, snapshot_mode=False, baseline=None):
    """rows: all archive rows. prev: previous cache (or None). baseline: snapshot catalog used
    when there is no previous cache. Returns the catalog dict."""
    kept_rows = [r for r in rows if r["pl_controv_flag"] != 1]
    disputed = len(rows) - len(kept_rows)
    prev_seen, _, prev_snapshot_date = previous_state(prev)
    base_seen, _, base_snapshot_date = previous_state(baseline)
    today = fetched_at.astimezone(IST).date().isoformat()
    if snapshot_mode:
        snapshot_date = today
    else:
        snapshot_date = prev_snapshot_date or base_snapshot_date
    known = prev_seen if prev_seen is not None else base_seen
    planets = []
    for r in kept_rows:
        p = {c: r[c] for c in COLUMNS if c != "pl_controv_flag"}
        p["distLy"] = None if r["sy_dist"] is None else round(r["sy_dist"] * PC_TO_LY, 6)
        g = goldilocks(r["pl_insol"], r["pl_eqt"], r["pl_rade"], r["st_teff"])
        p["goldilocks"] = g["badge"]
        p["hzZone"] = g["zone"]
        p["sizeClass"] = g["size"]
        p["tempClass"] = g["temp"]
        p["insolUsed"] = None if g["insolUsed"] is None else round(g["insolUsed"], 6)
        p["insolSource"] = g["insolSource"]
        p["insolEstimated"] = g["estimated"]
        p["teffApprox"] = g["approx"]
        p["planetClass"] = planet_class(r["pl_rade"])
        name = r["pl_name"]
        if snapshot_mode:
            p["firstSeen"] = today
            p["new"] = False
        elif known is None:
            p["firstSeen"] = snapshot_date or today
            p["new"] = False
        elif name in known:
            p["firstSeen"] = known[name] or snapshot_date or today
            p["new"] = bool(snapshot_date and p["firstSeen"] > snapshot_date)
        else:
            p["firstSeen"] = today
            p["new"] = True
        planets.append(p)
    planets.sort(key=lambda p: p["pl_name"])
    cat = {
        "schemaVersion": SCHEMA_VERSION,
        "plugin": PLUGIN,
        "source": SOURCE,
        "table": TABLE,
        "endpoint": TAP_ENDPOINT,
        "query": QUERY,
        "kind": "snapshot" if snapshot_mode else "cache",
        "fetchedAt": iso_utc(fetched_at),
        "fetchedAtIst": iso_ist(fetched_at),
        "snapshotDate": snapshot_date,
        "units": {"sy_dist": "pc", "distLy": "ly", "pcToLy": PC_TO_LY},
        "disputedPolicy": "hidden (pl_controv_flag == 1 excluded)",
        "counts": count_planets(planets, len(rows), disputed),
        "planets": planets,
    }
    return cat


def count_planets(planets, archive_total, disputed):
    gl = {"YES": 0, "MAYBE": 0, "NO": 0, "?": 0}
    for p in planets:
        gl[p["goldilocks"]] += 1
    with_d = sum(1 for p in planets if p["distLy"] is not None)
    return {
        "archiveTotal": archive_total,
        "disputedExcluded": disputed,
        "kept": len(planets),
        "goldilocks": gl,
        "withDistance": with_d,
        "nullDistance": len(planets) - with_d,
        "newCount": sum(1 for p in planets if p.get("new")),
    }


# ---------------------------------------------------------------- page orders
def _dist_key(p):
    return (p["distLy"] is None, p["distLy"] if p["distLy"] is not None else 0.0, p["pl_name"])


def order_latest(planets):
    idx = list(range(len(planets)))
    idx.sort(key=lambda i: planets[i]["pl_name"])
    idx.sort(key=lambda i: planets[i].get("firstSeen") or "", reverse=True)
    idx.sort(key=lambda i: planets[i].get("disc_pubdate") or "", reverse=True)
    return idx


def order_goldilocks(planets):
    rank = {"YES": 0, "MAYBE": 1}
    idx = [i for i, p in enumerate(planets) if p["goldilocks"] in rank]
    idx.sort(key=lambda i: (rank[planets[i]["goldilocks"]],) + _dist_key(planets[i]))
    return idx


def order_closest(planets):
    idx = [i for i, p in enumerate(planets) if p["distLy"] is not None]
    idx.sort(key=lambda i: (planets[i]["distLy"], planets[i]["pl_name"]))
    return idx


# ---------------------------------------------------------------- main
def cache_age_hours(path, cat):
    t = None
    if isinstance(cat, dict) and cat.get("fetchedAt"):
        try:
            t = dt.datetime.fromisoformat(cat["fetchedAt"].replace("Z", "+00:00"))
        except Exception:
            t = None
    if t is None:
        try:
            t = dt.datetime.fromtimestamp(os.path.getmtime(path), dt.timezone.utc)
        except OSError:
            return None
    return (now_utc() - t).total_seconds() / 3600.0


def find_snapshot(explicit):
    if explicit:
        return explicit
    here = os.path.dirname(os.path.abspath(__file__))
    for c in (os.path.join(here, "snapshot", "catalog.json"),
              os.path.join(os.path.dirname(here), "snapshot", "catalog.json")):
        if os.path.exists(c):
            return c
    return None


def main(argv=None):
    ap = argparse.ArgumentParser(description="Exoplanet Radar catalogue refresh")
    ap.add_argument("--force", action="store_true", help="refresh even if the cache is younger than 24 h")
    ap.add_argument("--snapshot", nargs="?", const="", default=None, metavar="PATH",
                    help="fetch and write a snapshot catalog JSON (no cache change)")
    ap.add_argument("--cache-dir", default=None)
    ap.add_argument("--max-age-hours", type=float, default=DEFAULT_MAX_AGE_H)
    a = ap.parse_args(argv)

    cache_dir = a.cache_dir or default_cache_dir()
    snapshot_mode = a.snapshot is not None
    if snapshot_mode:
        here = os.path.dirname(os.path.abspath(__file__))
        snap_path = a.snapshot or os.path.join(os.path.dirname(here), "snapshot", "catalog.json")
        status_dir = os.path.dirname(os.path.abspath(snap_path))
        status_path = os.path.join(status_dir, "snapshot-status.json")
    else:
        status_dir = cache_dir
        status_path = os.path.join(cache_dir, "status.json")
    try:
        os.makedirs(status_dir, exist_ok=True)
    except OSError as ex:
        print("ERROR cannot create %s: %s" % (status_dir, ex))
        return 1

    cat_path = os.path.join(cache_dir, "catalog.json")
    prev = read_json(cat_path) if not snapshot_mode else None
    prev_ok = isinstance(prev, dict) and isinstance(prev.get("planets"), list)
    started = now_utc()

    def status(ok, result, **kw):
        s = {"ok": ok, "result": result, "checkedAt": iso_utc(now_utc()), "checkedAtIst": iso_ist(now_utc()),
             "source": SOURCE, "endpoint": TAP_ENDPOINT}
        if prev_ok:
            s["catalogFetchedAt"] = prev.get("fetchedAt")
        s.update(kw)
        try:
            write_json(status_path, s)
        except OSError:
            pass

    if not snapshot_mode and prev_ok and not a.force:
        age = cache_age_hours(cat_path, prev)
        if age is not None and age < a.max_age_hours:
            status(True, "skipped", counts=prev.get("counts"), ageHours=round(age, 2))
            print("OK skipped age %.1fh < %gh" % (age, a.max_age_hours))
            return 0

    try:
        data, info = fetch_csv()
        rows = parse_csv(data)
        _, prev_total, _ = previous_state(prev if prev_ok else None)
        baseline = None
        if not snapshot_mode and not prev_ok:
            sp = find_snapshot(None)
            baseline = read_json(sp) if sp else None
            if prev_total is None:
                _, prev_total, _ = previous_state(baseline)
        validate_counts(rows, prev_total)
        cat = build_catalog(rows, started, prev=prev if prev_ok else None,
                            snapshot_mode=snapshot_mode, baseline=baseline)
        c = cat["counts"]
        if c["kept"] == 0:
            raise DataError("no planets kept")
        out = snap_path if snapshot_mode else cat_path
        write_json(out, cat)
    except Exception as ex:
        reason = str(ex) or type(ex).__name__
        status(False, "error", error=reason[:300], keptPreviousCache=prev_ok)
        print("ERROR " + reason.replace("\n", " ")[:200])
        return 1

    status(True, "snapshot" if snapshot_mode else "updated", counts=c, fetchedAt=cat["fetchedAt"],
           bytes=info["bytes"], forced=bool(a.force))
    stamp = started.astimezone(IST).strftime("%H:%M IST")
    if snapshot_mode:
        print("OK snapshot %d planets (%d archive, %d disputed hidden) %s" % (c["kept"], c["archiveTotal"], c["disputedExcluded"], stamp))
    else:
        print("OK %d planets, %d new %s" % (c["kept"], c["newCount"], stamp))
    return 0


if __name__ == "__main__":
    sys.exit(main())
