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
Test hook (never needed in normal use): EXOPLANET_RADAR_TAP_URL overrides the endpoint
(https only, or http to 127.0.0.1/localhost).
Prints exactly one status line.
"""
import argparse
import csv
import contextlib
import datetime as dt
import fcntl
import io
import json
import math
import os
import sys
import tempfile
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
# v1.4.2 resource limits (marketplace review #19990). Same names and values in Panel.qml and Formatters.js.
# Real snapshot: 4,813,305 bytes, 6,429 rows, longest field 60 chars, 35 keys per row.
MAX_ROWS = 20000
MAX_FIELD_CHARS = 256
MAX_COLUMNS = 128
MAX_KEYS_PER_ROW = 64
MAX_CACHE_BYTES = 16 * 1024 * 1024
MAX_SMALL_JSON_BYTES = 64 * 1024
PC_TO_LY = 3.26156
STRING_COLS = {"pl_name", "hostname", "pl_bmassprov", "st_spectype", "disc_pubdate",
               "disc_facility", "disc_telescope", "discoverymethod"}
INT_COLS = {"sy_pnum", "sy_snum", "disc_year", "pl_controv_flag"}
POSITIVE_COLS = {"pl_rade", "st_teff", "pl_bmasse", "pl_bmassj", "pl_orbper", "pl_orbsmax",
                 "st_rad", "pl_eqt", "sy_pnum", "sy_snum"}  # st_lum is log10, may be negative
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
    # A planet that is clearly disqualified (outside the zone, or too large) is NO
    # even when the other check is unknown; only otherwise does unknown give "?".
    if zone == "outside" or size == "large":
        badge = "NO"
    elif zone == "unknown" or size == "unknown":
        badge = "?"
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


def check_base_url(base):
    """Allow https anywhere; http only to 127.0.0.1 / localhost (local mock tests)."""
    u = urllib.parse.urlparse(base)
    host = (u.hostname or "").lower()
    if u.scheme == "https" and host:
        return base
    if u.scheme == "http" and host in ("127.0.0.1", "localhost"):
        return base
    raise DataError("disallowed endpoint URL scheme %r (only https, or http to localhost)" % u.scheme)


def tap_url():
    base = check_base_url(os.environ.get("EXOPLANET_RADAR_TAP_URL") or TAP_ENDPOINT)
    return base + "?" + urllib.parse.urlencode({"query": QUERY, "format": "csv"})


def atomic_write(path, data_bytes):
    """Write via a unique temp file in the same dir, fsync, then os.replace (atomic)."""
    d = os.path.dirname(os.path.abspath(path))
    tf = tempfile.NamedTemporaryFile(mode="wb", dir=d, prefix=".tmp-", delete=False)
    tmp = tf.name
    try:
        with tf as f:
            f.write(data_bytes)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
        tmp = None
        try:
            dfd = os.open(d, os.O_RDONLY)
            try:
                os.fsync(dfd)
            finally:
                os.close(dfd)
        except OSError:
            pass
    finally:
        if tmp is not None and os.path.exists(tmp):
            try:
                os.remove(tmp)
            except OSError:
                pass


def write_json(path, obj):
    atomic_write(path, (json.dumps(obj, ensure_ascii=False, separators=(",", ":"), allow_nan=False) + "\n").encode("utf-8"))


LOCK_WAIT_S = 120


@contextlib.contextmanager
def refresh_lock(lock_dir):
    """Exclusive fcntl lock so two refreshes never write the same cache at once."""
    os.makedirs(lock_dir, exist_ok=True)
    f = open(os.path.join(lock_dir, ".refresh.lock"), "a+")
    try:
        deadline = time.monotonic() + LOCK_WAIT_S
        while True:
            try:
                fcntl.flock(f.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if time.monotonic() > deadline:
                    raise DataError("another refresh is still running (lock busy)")
                time.sleep(0.2)
        yield
    finally:
        try:
            fcntl.flock(f.fileno(), fcntl.LOCK_UN)
        except OSError:
            pass
        f.close()


def read_json(path, max_bytes=None):
    """Load JSON, or None. With max_bytes, read at most max_bytes+1 bytes from one handle
    and reject if more than max_bytes were read (no separate size check before the read)."""
    try:
        with open(path, "rb") as f:
            if max_bytes is None:
                data = f.read()
            else:
                data = f.read(max_bytes + 1)
                if len(data) > max_bytes:
                    return None
        return json.loads(data.decode("utf-8"))
    except Exception:
        return None


def catalog_json_bytes(cat):
    """Exact bytes write_json would store for this catalog."""
    return (json.dumps(cat, ensure_ascii=False, separators=(",", ":"), allow_nan=False) + "\n").encode("utf-8")


def check_catalog_bounds(cat):
    """Raise DataError if a built catalog exceeds the row, key, or field limits."""
    planets = cat.get("planets") if isinstance(cat, dict) else None
    if not isinstance(planets, list):
        raise DataError("catalog has no planets list")
    if len(planets) > MAX_ROWS:
        raise DataError("catalog has %d rows (> %d)" % (len(planets), MAX_ROWS))
    for i, row in enumerate(planets):
        if not isinstance(row, dict):
            continue
        if len(row) > MAX_KEYS_PER_ROW:
            raise DataError("catalog row %d has %d keys (> %d)" % (i, len(row), MAX_KEYS_PER_ROW))
        for k, v in row.items():
            if isinstance(k, str) and len(k) > MAX_FIELD_CHARS:
                raise DataError("catalog row %d has a key longer than %d chars" % (i, MAX_FIELD_CHARS))
            if isinstance(v, str) and len(v) > MAX_FIELD_CHARS:
                raise DataError("catalog row %d field %s longer than %d chars" % (i, k, MAX_FIELD_CHARS))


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
            val = int(v)
        else:
            val = float(v)
    except ValueError:
        raise DataError("row %d: bad number in %s: %r" % (rowno, col, v[:40]))
    if isinstance(val, float) and not math.isfinite(val):
        return None  # NaN / Infinity are not real measurements
    if col in POSITIVE_COLS and val <= 0:
        return None  # impossible physical value -> unknown
    if col == "sy_dist" and val < 0:
        return None
    if col == "pl_insol" and val < 0:
        return None  # 0 is a real archive value (e.g. wide-orbit imaged planets)
    return val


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
    if len(header) > MAX_COLUMNS:
        raise DataError("too many CSV columns: %d (> %d)" % (len(header), MAX_COLUMNS))
    for h in header:
        if len(h) > MAX_FIELD_CHARS:
            raise DataError("CSV header field longer than %d chars" % MAX_FIELD_CHARS)
    missing = [c for c in COLUMNS if c not in header]
    if missing:
        raise DataError("missing columns: " + ",".join(missing))
    idx = {c: header.index(c) for c in COLUMNS}
    rows, names = [], set()
    try:
        for n, rec in enumerate(reader, start=2):
            if not rec:
                continue
            if len(rows) > MAX_ROWS:
                raise DataError("more than %d CSV rows" % MAX_ROWS)
            if len(rec) > MAX_COLUMNS:
                raise DataError("row %d: too many fields (%d > %d)" % (n, len(rec), MAX_COLUMNS))
            for v in rec:
                if len(v) > MAX_FIELD_CHARS:
                    raise DataError("row %d: field longer than %d chars" % (n, MAX_FIELD_CHARS))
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
    except csv.Error as ex:
        raise DataError("malformed CSV: %s" % ex)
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
        if prev_seen is not None and not prev_snapshot_date and baseline is None:
            # cache written by an older version without snapshotDate: recover it from the shards
            baseline = find_baseline()
            _, _, base_snapshot_date = previous_state(baseline)
            snapshot_date = base_snapshot_date
        if not snapshot_date:
            snapshot_date = today  # never null
    known = prev_seen if prev_seen is not None else base_seen
    # NEW = first seen after the bundled snapshot. Prefer membership in the bundled
    # baseline (stable across refreshes, even on the snapshot day); otherwise fall back
    # to the previous cache's own "new" flag.
    prev_new = {}
    if isinstance(prev, dict) and isinstance(prev.get("planets"), list):
        prev_new = {p["pl_name"]: bool(p.get("new")) for p in prev["planets"] if isinstance(p, dict) and p.get("pl_name")}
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
            if base_seen is not None:
                p["new"] = name not in base_seen
            else:
                p["new"] = bool(prev_new.get(name)) or bool(snapshot_date and p["firstSeen"] > snapshot_date)
        else:
            p["firstSeen"] = today
            p["new"] = True
        planets.append(p)
    if len(rows) > MAX_ROWS:
        raise DataError("more than %d archive rows" % MAX_ROWS)
    if len(planets) > MAX_ROWS:
        raise DataError("more than %d kept rows" % MAX_ROWS)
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
        "pages": {"latest": order_latest(planets), "goldilocks": order_goldilocks(planets),
                  "closest": order_closest(planets)},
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
ZERO_CHANGES = {"newCount": 0, "newNames": [], "removedCount": 0,
                "goldilocksYesDelta": 0, "goldilocksMaybeDelta": 0, "comparedTo": "none"}
CHANGES_NAMES_CAP = 5


def compute_changes(cat, ref, compared_to):
    """Daily change summary vs a reference catalogue (previous cache or bundled baseline).

    newCount     kept planets in this refresh whose pl_name is not in the reference
    newNames     up to 5 of those names, disc_pubdate desc, then pl_name asc
    removedCount reference planets whose pl_name is no longer in this refresh
    goldilocksYesDelta / goldilocksMaybeDelta
                 this refresh's YES / MAYBE count minus the reference's count
    comparedTo   "previous-cache", "snapshot-baseline" or "none"
    """
    if not isinstance(ref, dict) or not isinstance(ref.get("planets"), list):
        return dict(ZERO_CHANGES)
    ref_names = {p["pl_name"] for p in ref["planets"] if isinstance(p, dict) and p.get("pl_name")}
    planets = cat["planets"]
    now_names = {p["pl_name"] for p in planets}
    added = [p for p in planets if p["pl_name"] not in ref_names]
    added.sort(key=lambda p: p["pl_name"])
    added.sort(key=lambda p: p.get("disc_pubdate") or "", reverse=True)
    ref_gl = (ref.get("counts") or {}).get("goldilocks")
    if not isinstance(ref_gl, dict):
        ref_gl = {"YES": 0, "MAYBE": 0}
        for p in ref["planets"]:
            if isinstance(p, dict) and p.get("goldilocks") in ("YES", "MAYBE"):
                ref_gl[p["goldilocks"]] += 1
    gl = cat["counts"]["goldilocks"]
    return {
        "newCount": len(added),
        "newNames": [p["pl_name"] for p in added[:CHANGES_NAMES_CAP]],
        "removedCount": len(ref_names - now_names),
        "goldilocksYesDelta": gl["YES"] - int(ref_gl.get("YES", 0)),
        "goldilocksMaybeDelta": gl["MAYBE"] - int(ref_gl.get("MAYBE", 0)),
        "comparedTo": compared_to,
    }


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


def _js_vars(text):
    """Parse 'var name = <json>;' statements from a generated .pragma library shard."""
    body = text.split("\n", 2)[2] if text.startswith(".pragma library") else text
    dec = json.JSONDecoder()
    vals = {}
    starts = []
    if body.startswith("var "):
        starts.append(0)
    pos = 0
    while True:
        k = body.find("\nvar ", pos)
        if k < 0:
            break
        starts.append(k + 1)
        pos = k + 1
    for st in starts:
        eq = body.index(" = ", st)
        name = body[st + 4:eq].strip()
        vals[name] = dec.raw_decode(body, eq + 3)[0]
    return vals


def read_shard_baseline(shard_dir):
    """Baseline from shipped exoplanets-data-*.js: dict shaped like a catalog, or None."""
    files = []
    k = 1
    while os.path.exists(os.path.join(shard_dir, "exoplanets-data-%d.js" % k)):
        files.append(os.path.join(shard_dir, "exoplanets-data-%d.js" % k))
        k += 1
    if not files:
        return None
    try:
        meta = cols = None
        rows, shard_count = [], None
        for n, path in enumerate(files, start=1):
            with open(path, encoding="utf-8") as f:
                v = _js_vars(f.read())
            if v.get("shardIndex") != n or v.get("rowOffset") != len(rows):
                return None
            shard_count = v.get("shardCount")
            if n == 1:
                meta, cols = v["meta"], v["columns"]
            rows.extend(v["rows"])
        if shard_count != len(files) or not meta or not cols:
            return None
        ni, fi = cols.index("pl_name"), cols.index("firstSeen")
        planets = [{"pl_name": r[ni], "firstSeen": r[fi]} for r in rows]
        if meta.get("counts", {}).get("kept") not in (None, len(planets)):
            return None
        return {"planets": planets, "counts": meta.get("counts") or {},
                "snapshotDate": meta.get("snapshotDate"), "baselineSource": "shards"}
    except Exception:
        return None


def find_baseline():
    """NEW baseline for a first cache: snapshot/catalog.json (dev tree) or the bundled
    exoplanets-data-*.js shards next to this script (installed plugin)."""
    here = os.path.dirname(os.path.abspath(__file__))
    parent = os.path.dirname(here)
    for c in (os.path.join(here, "snapshot", "catalog.json"),
              os.path.join(parent, "snapshot", "catalog.json")):
        if os.path.exists(c):
            b = read_json(c, MAX_CACHE_BYTES)
            if isinstance(b, dict) and isinstance(b.get("planets"), list):
                return b
    for d in (here, os.path.join(here, "snapshot"), os.path.join(parent, "snapshot")):
        b = read_shard_baseline(d)
        if b:
            return b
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

    try:
        with refresh_lock(status_dir):
            return _run(a, cache_dir, snapshot_mode, status_dir, status_path,
                        snap_path if snapshot_mode else None)
    except DataError as ex:
        print("ERROR " + str(ex)[:200])
        return 1
    except OSError as ex:
        print("ERROR lock failed: %s" % ex)
        return 1


def _run(a, cache_dir, snapshot_mode, status_dir, status_path, snap_path):
    cat_path = os.path.join(cache_dir, "catalog.json")
    prev = read_json(cat_path, MAX_CACHE_BYTES) if not snapshot_mode else None
    prev_ok = isinstance(prev, dict) and isinstance(prev.get("planets"), list)
    started = now_utc()
    prev_status = read_json(status_path, MAX_SMALL_JSON_BYTES)
    last_changes = prev_status.get("changes") if isinstance(prev_status, dict) else None
    if not isinstance(last_changes, dict):
        last_changes = dict(ZERO_CHANGES)

    def status(ok, result, **kw):
        s = {"ok": ok, "result": result, "checkedAt": iso_utc(now_utc()), "checkedAtIst": iso_ist(now_utc()),
             "source": SOURCE, "endpoint": TAP_ENDPOINT}
        if prev_ok:
            s["catalogFetchedAt"] = prev.get("fetchedAt")
        s.update(kw)
        s.setdefault("changes", dict(last_changes))  # skipped / error keep the last summary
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
        if not snapshot_mode:
            baseline = find_baseline()
            if not prev_ok and prev_total is None:
                _, prev_total, _ = previous_state(baseline)
        validate_counts(rows, prev_total)
        ref_baseline = baseline
        if not snapshot_mode and prev_ok and ref_baseline is None:
            ref_baseline = find_baseline()
        cat = build_catalog(rows, started, prev=prev if prev_ok else None,
                            snapshot_mode=snapshot_mode, baseline=baseline)
        c = cat["counts"]
        if c["kept"] == 0:
            raise DataError("no planets kept")
        check_catalog_bounds(cat)
        payload = catalog_json_bytes(cat)
        if len(payload) > MAX_CACHE_BYTES:
            raise DataError("catalog is %d bytes (> %d); keeping the last good cache" % (len(payload), MAX_CACHE_BYTES))
        out = snap_path if snapshot_mode else cat_path
        atomic_write(out, payload)
        catalog_bytes = len(payload)
    except Exception as ex:
        reason = str(ex) or type(ex).__name__
        status(False, "error", error=reason[:300], keptPreviousCache=prev_ok)
        print("ERROR " + reason.replace("\n", " ")[:200])
        return 1

    if snapshot_mode:
        changes = dict(ZERO_CHANGES)
        changes["comparedTo"] = "snapshot"
    elif prev_ok:
        changes = compute_changes(cat, prev, "previous-cache")
    elif ref_baseline is not None:
        changes = compute_changes(cat, ref_baseline, "snapshot-baseline")
    else:
        changes = dict(ZERO_CHANGES)
    status(True, "snapshot" if snapshot_mode else "updated", counts=c, fetchedAt=cat["fetchedAt"],
           bytes=info["bytes"], catalogBytes=catalog_bytes, forced=bool(a.force), changes=changes)
    stamp = started.astimezone(IST).strftime("%H:%M IST")
    if snapshot_mode:
        print("OK snapshot %d planets (%d archive, %d disputed hidden) %s" % (c["kept"], c["archiveTotal"], c["disputedExcluded"], stamp))
    else:
        print("OK %d planets, %d new %s" % (c["kept"], c["newCount"], stamp))
    return 0


if __name__ == "__main__":
    sys.exit(main())
