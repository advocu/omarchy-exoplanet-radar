.pragma library
// Formatters.js — QML-side display formatting + data loading for Exoplanet Radar.
// Mirrors scripts/units.py (blueprint section 10) and scripts/goldilocks.py (section 8).
// Distances are shown in light-years only. Null shows an em dash, never 0.

var NULL = "\u2014"
var LY_PER_LEGACY_UNIT = 3.26156
var EARTH_MASSES_PER_JUPITER = 317.8
var MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

// v1.4.2 resource limits (marketplace review #19990). Same names and values as update_catalog.py and Panel.qml.
var MAX_ROWS = 20000
var MAX_FIELD_CHARS = 256
var MAX_COLUMNS = 128
var MAX_KEYS_PER_ROW = 64
var MAX_CACHE_BYTES = 16 * 1024 * 1024
var MAX_SMALL_JSON_BYTES = 64 * 1024

function _boundPlanetStrings(planets) {
    // Truncate over-long strings in place only when a field exceeds MAX_FIELD_CHARS.
    // Valid catalog strings are at most 60 chars, so this leaves real data unchanged.
    for (var i = 0; i < planets.length; i++) {
        var row = planets[i]
        if (!row || typeof row !== "object") continue
        var keys = Object.keys(row)
        for (var k = 0; k < keys.length; k++) {
            var v = row[keys[k]]
            if (typeof v === "string" && v.length > MAX_FIELD_CHARS) row[keys[k]] = v.slice(0, MAX_FIELD_CHARS)
        }
    }
}

function isNull(v) {
    return typeof v !== "number" || !isFinite(v)   // null, undefined, NaN, +/-Infinity, and any non-number (strings, objects, booleans)
}

function _group(intPart) {
    return intPart.replace(/\B(?=(\d{3})+(?!\d))/g, ",")
}

// Python-style fixed formatting with thousands separators.
// Rounds half to even on the exact binary value of the double, like Python's format().
// (JS toFixed rounds halves away from zero, e.g. 62.25 -> "62.3" vs Python "62.2".)
// Big integers are decimal strings; no BigInt (not available in the QML JS engine).
function _mulStrSmall(s, m) {
    var out = "", carry = 0
    for (var i = s.length - 1; i >= 0; i--) {
        var t = Number(s.charAt(i)) * m + carry
        out = String(t % 10) + out
        carry = Math.floor(t / 10)
    }
    while (carry > 0) { out = String(carry % 10) + out; carry = Math.floor(carry / 10) }
    return out.replace(/^0+(?=\d)/, "")
}
function _addStr(a, b) {
    var out = "", carry = 0, i = a.length - 1, j = b.length - 1
    while (i >= 0 || j >= 0 || carry) {
        var t = (i >= 0 ? Number(a.charAt(i)) : 0) + (j >= 0 ? Number(b.charAt(j)) : 0) + carry
        out = String(t % 10) + out
        carry = Math.floor(t / 10); i--; j--
    }
    return out.replace(/^0+(?=\d)/, "")
}
function _addOne(s) {
    var a = s.split(""), i = a.length - 1
    while (i >= 0 && a[i] === "9") { a[i] = "0"; i-- }
    if (i < 0) return "1" + a.join("")
    a[i] = String(Number(a[i]) + 1)
    return a.join("")
}
function _cmpStr(a, b) {
    a = a.replace(/^0+(?=\d)/, ""); b = b.replace(/^0+(?=\d)/, "")
    if (a.length !== b.length) return a.length < b.length ? -1 : 1
    return a < b ? -1 : a > b ? 1 : 0
}
// returns { q: floor(s / 2^k) as string, rem: s mod 2^k as string }
function _divmodPow2(s, k) {
    if (k <= 0) return { q: s, rem: "0" }
    if (k > 20) {  // chunk so rem * 10 stays an exact integer (< 2^53)
        var qr = _divmodPow2(s, k - 20), lo = _divmodPow2(qr.q, 20)
        return { q: lo.q, rem: _addStr(_mulStrSmall(lo.rem, Math.pow(2, k - 20)), qr.rem) }
    }
    var q = "", rem = 0
    var div = Math.pow(2, k)
    for (var i = 0; i < s.length; i++) {
        var cur = rem * 10 + Number(s.charAt(i))
        q += String(Math.floor(cur / div))
        rem = cur % div
    }
    return { q: q.replace(/^0+(?=\d)/, ""), rem: String(rem) }
}

function fixed(v, decimals) {
    var neg = v < 0
    var x = Math.abs(v)
    var n
    if (x === 0) n = "0"
    else {
        var buf = new ArrayBuffer(8), dv = new DataView(buf)
        dv.setFloat64(0, x)
        var hi = dv.getUint32(0), lo = dv.getUint32(4)
        var exp = (hi >>> 20) & 0x7ff
        var mant = (hi & 0xfffff) * 4294967296 + lo
        var e2
        if (exp === 0) e2 = -1074
        else { mant += 4503599627370496; e2 = exp - 1075 }
        // x * 10^decimals = mant * 2^(e2 + decimals) * 5^decimals
        var s = String(mant)
        for (var j = 0; j < decimals; j++) s = _mulStrSmall(s, 5)
        var shift = e2 + decimals
        if (shift >= 0) {
            while (shift > 0) { var c = Math.min(shift, 20); s = _mulStrSmall(s, Math.pow(2, c)); shift -= c }
            n = s
        } else {
            var k = -shift
            var dm = _divmodPow2(s, k)
            n = dm.q
            if (k <= 50) {
                var twice = Number(dm.rem) * 2, half = Math.pow(2, k)
                if (twice > half || (twice === half && Number(n.slice(-1)) % 2 === 1)) n = _addOne(n)
            } else {
                var t2 = _mulStrSmall(dm.rem, 2), h2 = _pow2Str(k)
                var cmp = _cmpStr(t2, h2)
                if (cmp > 0 || (cmp === 0 && Number(n.slice(-1)) % 2 === 1)) n = _addOne(n)
            }
        }
    }
    while (n.length <= decimals) n = "0" + n
    var ip = decimals > 0 ? n.slice(0, n.length - decimals) : n
    var fp = decimals > 0 ? n.slice(n.length - decimals) : ""
    return (neg ? "-" : "") + _group(ip) + (decimals > 0 ? "." + fp : "")   // keeps the "-0" Python shows for small negative values
}
function _pow2Str(k) { var s = "1"; while (k > 0) { var c = Math.min(k, 20); s = _mulStrSmall(s, Math.pow(2, c)); k -= c } return s }

function legacyToLy(v) { return isNull(v) ? null : v * LY_PER_LEGACY_UNIT }

function fmtLy(ly) {
    if (isNull(ly)) return NULL
    if (ly >= 1000000) return fixed(ly / 1000000, 2) + " Mly"
    if (ly < 100 && Number(fixed(ly, 1)) < 100) return fixed(ly, 1) + " ly"   // 99.95 rounds to "100 ly", not "100.0 ly"
    return fixed(ly, 0) + " ly"
}

function fmtRadius(r) { return isNull(r) ? NULL : fixed(r, 2) + " R\u2295" }

function fmtMass(m, prov) {
    if (isNull(m)) return NULL
    var s
    if (m < 100) s = (m < 10 ? fixed(m, 2) : fixed(m, 1)) + " M\u2295"
    else {
        var mj = m / EARTH_MASSES_PER_JUPITER
        s = (mj < 10 ? fixed(mj, 2) : fixed(mj, 1)) + " MJ"
    }
    if (prov === "Msini") s += " (min mass)"
    return s
}

function fmtPeriod(d) {
    if (isNull(d)) return NULL
    if (d >= 730) { var y = d / 365.25; return (y < 100 ? fixed(y, 1) : fixed(y, 0)) + " yr" }
    if (d < 10) return fixed(d, 2) + " d"
    if (d < 1000) return fixed(d, 1) + " d"
    return fixed(d, 0) + " d"
}

function fmtAu(au) {
    if (isNull(au)) return NULL
    if (au < 0.1) return fixed(au, 4) + " AU"
    if (au < 10) return fixed(au, 3) + " AU"
    return fixed(au, 2) + " AU"
}

function fmtTempK(k) { return isNull(k) ? NULL : fixed(k, 0) + " K" }
function fmtTempC(k) { return isNull(k) ? NULL : _degC(k) + " \u00b0C" }
// whole degrees C; a small negative value that rounds to zero shows "0", never "-0"
function _degC(k) {
    var s = _grouped(fixed(k - 273, 0))
    return s === "-0" ? "0" : s
}
function fmtTempDetail(k) { return isNull(k) ? NULL : fmtTempK(k) + " (" + fmtTempC(k) + ")" }

function fmtInsol(s) {
    if (isNull(s)) return NULL
    return (s < 100 ? fixed(s, 2) : fixed(s, 0)) + " \u00d7 Earth"
}

function fmtInt(n) { return isNull(n) ? NULL : fixed(Math.trunc(n), 0) }
function fmtText(s) { return s === null || s === undefined || s === "" ? NULL : String(s) }

// Checklist insolation: "1.08 × Earth starlight" (clearer than "× Earth"). Not part of units.py.
function fmtInsolStarlight(s) { return isNull(s) ? NULL : fmtInsol(s) + " starlight" }

// Short column labels: Cataloger's deterministic map (snapshot/facility-short-map.json, 70 entries,
// every short name <= 16 chars, never cut mid-word), plus Cataloger's extra rules in scripts/facility_short.py. Display only; the Enter detail view shows the
// full official disc_facility. Unknown future names use the same fallback rules as scripts/facility_short.py.
var FACILITY_SHORT = {
    "Acton Sky Portal Observatory": "Acton Sky Portal",
    "Anglo-Australian Telescope": "Anglo-Australian",
    "Apache Point Observatory": "Apache Point",
    "Arecibo Observatory": "Arecibo Obs.",
    "Atacama Large Millimeter Array (ALMA)": "ALMA",
    "Bohyunsan Optical Astronomical Observatory": "Bohyunsan Obs.",
    "CHaracterising ExOPlanets Satellite (CHEOPS)": "CHEOPS",
    "Calar Alto Observatory": "Calar Alto Obs.",
    "Cerro Tololo Inter-American Observatory": "Cerro Tololo",
    "CoRoT": "CoRoT",
    "European Southern Observatory": "ESO",
    "European Space Agency (ESA) Gaia Satellite": "ESA Gaia",
    "Fred Lawrence Whipple Observatory": "Whipple Obs.",
    "Gemini Observatory": "Gemini Obs.",
    "HATNet": "HATNet",
    "HATSouth": "HATSouth",
    "Haleakala Observatory": "Haleakala Obs.",
    "Haute-Provence Observatory": "Haute-Provence",
    "Hubble Space Telescope": "Hubble",
    "Infrared Survey Facility": "IRSF",
    "James Webb Space Telescope (JWST)": "JWST",
    "K2": "K2",
    "KELT": "KELT",
    "KELT-North": "KELT-North",
    "KELT-South": "KELT-South",
    "KMTNet": "KMTNet",
    "KOINet": "KOINet",
    "Kepler": "Kepler",
    "Kitt Peak National Observatory": "Kitt Peak Obs.",
    "La Silla Observatory": "La Silla Obs.",
    "Large Binocular Telescope Observatory": "LBT Obs.",
    "Las Campanas Observatory": "Las Campanas",
    "Lick Observatory": "Lick Obs.",
    "Lowell Observatory": "Lowell Obs.",
    "MEarth Project": "MEarth",
    "MOA": "MOA",
    "Mauna Kea Observatory": "Mauna Kea Obs.",
    "McDonald Observatory": "McDonald Obs.",
    "Multiple Facilities": "Multiple",
    "Multiple Observatories": "Multiple",
    "NASA Infrared Telescope Facility (IRTF)": "NASA IRTF",
    "Next-Generation Transit Survey (NGTS)": "NGTS",
    "OGLE": "OGLE",
    "Okayama Astrophysical Observatory": "Okayama Obs.",
    "Palomar Observatory": "Palomar Obs.",
    "Paranal Observatory": "Paranal Obs.",
    "Parkes Observatory": "Parkes Obs.",
    "Qatar": "Qatar",
    "Roque de los Muchachos Observatory": "Roque Obs.",
    "SPECULOOS Southern Observatory": "SPECULOOS South",
    "South African Radio Astronomy Observatory (SARAO)": "SARAO",
    "Spitzer Space Telescope": "Spitzer",
    "Subaru Telescope": "Subaru",
    "SuperWASP": "SuperWASP",
    "SuperWASP-North": "SuperWASP-North",
    "SuperWASP-South": "SuperWASP-South",
    "Teide Observatory": "Teide Obs.",
    "The 2 (Two) Micron All Sky Survey (2MASS)": "2MASS",
    "Thueringer Landessternwarte Tautenburg": "Tautenburg Obs.",
    "TrES": "TrES",
    "Transiting Exoplanet Survey Satellite (TESS)": "TESS",
    "United Kingdom Infrared Telescope": "UKIRT",
    "Very Long Baseline Array": "VLBA",
    "W. M. Keck Observatory": "Keck Obs.",
    "WASP-South": "WASP-South",
    "Wide-field Infrared Survey Explorer (WISE) Satellite Mission": "WISE",
    "XO": "XO",
    "Xinglong Station": "Xinglong Sta.",
    "Yunnan Astronomical Observatory": "Yunnan Obs.",
    "Zwicky Transient Facility": "ZTF",
    "Leoncito Astronomical Complex": "Leoncito Obs.",
    "University of Canterbury Mt John Observatory": "Mt John Obs.",
    "Winer Observatory": "Winer Obs."
}
var FACILITY_MAX = 16
function facilityFallback(name) {  // mirrors scripts/facility_short.py _fallback()
    var mm = /\(([^()]{1,16})\)\s*(Satellite|Mission)?\s*$/.exec(name)
    if (mm && mm[1] === mm[1].toUpperCase() && /[A-Z]/.test(mm[1])) return mm[1]
    var s = name
    var rules = [[" Observatory", " Obs."], [" Space Telescope", ""], [" Telescope", ""], [" Station", " Sta."]]
    for (var i = 0; i < rules.length; i++) {
        var suf = rules[i][0]
        if (s.length >= suf.length && s.slice(-suf.length) === suf) {
            var cand = s.slice(0, -suf.length) + rules[i][1]
            if (cand.length <= FACILITY_MAX) return cand
            s = s.slice(0, -suf.length)
            break
        }
    }
    if (s.length <= FACILITY_MAX) return s
    var words = s.split(" ")   // drop whole trailing words; never cut inside a word
    while (words.length > 1 && words.join(" ").length > FACILITY_MAX) words.pop()
    s = words.join(" ")
    return s.length <= FACILITY_MAX ? s : s.slice(0, FACILITY_MAX)   // single very long word: last resort
}
function fmtFacility(s) {
    if (s === null || s === undefined || s === "") return NULL
    s = String(s).trim()
    if (s === "") return NULL
    return Object.prototype.hasOwnProperty.call(FACILITY_SHORT, s) ? FACILITY_SHORT[s] : facilityFallback(s)
}
function fmtClass(s) {
    if (s === null || s === undefined || s === "") return NULL
    return s === "Sub-Neptune/Neptune" ? "Sub-Neptune" : String(s)
}

function _digits(s) { return /^\d+$/.test(String(s)) }
function fmtPubdate(ym) {
    if (!ym) return NULL
    var p = String(ym).split("-")
    if (p.length < 2 || !_digits(p[0]) || !_digits(p[1])) return NULL
    var m = parseInt(p[1], 10)
    if (!(m >= 0 && m <= 12)) return NULL
    if (m === 0) return String(parseInt(p[0], 10))   // archive "YYYY-00" means month unknown -> "YYYY"
    return MONTHS[m - 1] + " " + parseInt(p[0], 10)
}

function fmtDate(ymd) {  // "2026-12-21" -> "21 Dec 2026"
    if (!ymd) return NULL
    var p = String(ymd).split("-")
    if (p.length < 3) return fmtPubdate(ymd)
    if (!_digits(p[0]) || !_digits(p[1]) || !_digits(p[2])) return NULL
    var m = parseInt(p[1], 10), d = parseInt(p[2], 10)
    if (!(m >= 1 && m <= 12) || !(d >= 1 && d <= 31)) return NULL
    return d + " " + MONTHS[m - 1] + " " + parseInt(p[0], 10)
}

// ---------------------------------------------------------------- habitable zone (Kopparapu 2013/2014)
var KOPPARAPU = {
    recent_venus:       [1.776, 2.136e-4, 2.533e-8, -1.332e-11, -3.097e-15],
    runaway_greenhouse: [1.107, 1.332e-4, 1.580e-8, -8.308e-12, -1.931e-15],
    maximum_greenhouse: [0.356, 6.171e-5, 1.698e-9, -3.198e-12, -5.575e-16],
    early_mars:         [0.320, 5.547e-5, 1.681e-9, -3.207e-12, -5.447e-16]
}
var TEFF_MIN = 2600.0, TEFF_MAX = 7200.0
var TEMP_MIN = 175.0, TEMP_MAX = 320.0   // goldilocks.py

function sEff(limit, teff) {
    var c = KOPPARAPU[limit], t = teff - 5780.0
    return c[0] + c[1] * t + c[2] * t * t + c[3] * t * t * t + c[4] * t * t * t * t
}

// Habitable-zone edge radii in AU, or null when st_lum or st_teff is missing.
function hzRadii(st_lum, st_teff) {
    if (isNull(st_lum) || isNull(st_teff)) return null
    var L = Math.pow(10, st_lum)
    var used = Math.min(Math.max(st_teff, TEFF_MIN), TEFF_MAX)
    function a(limit) { return Math.sqrt(L / sEff(limit, used)) }
    return {
        luminosity: L,
        optInner: a("recent_venus"), consInner: a("runaway_greenhouse"),
        consOuter: a("maximum_greenhouse"), optOuter: a("early_mars"),
        teffUsed: used, approx: used !== st_teff
    }
}

// Orbit size in AU: pl_orbsmax, else sqrt(L / pl_insol), else null.
function orbitAu(p) {
    if (!p) return { au: null, source: null }
    if (!isNull(p.pl_orbsmax)) return { au: p.pl_orbsmax, source: "orbsmax" }
    if (!isNull(p.st_lum) && !isNull(p.pl_insol) && p.pl_insol > 0)
        return { au: Math.sqrt(Math.pow(10, p.st_lum) / p.pl_insol), source: "insol" }
    return { au: null, source: null }
}

// ---------------------------------------------------------------- Goldilocks checklist text
function mark(kind) {  // "yes" | "part" | "no" | "unknown"
    return kind === "yes" ? "+" : kind === "part" ? "~" : kind === "no" ? "x" : "?"   // ASCII: check/cross glyphs missing in common monospace fonts
}

function checklist(p) {
    if (!p) return []
    var z = p.hzZone, tags = []
    if (p.insolEstimated) tags.push("estimated")
    if (p.teffApprox) tags.push("approx")
    var zoneText = z === "conservative" ? "conservative zone" : z === "optimistic" ? "optimistic zone only"
                 : z === "outside" ? "outside zone" : "unknown"
    var zv = isNull(p.insolUsed) ? "" : fmtInsolStarlight(p.insolUsed)
    var zone = { label: "Zone", mark: mark(z === "conservative" ? "yes" : z === "optimistic" ? "part" : z === "outside" ? "no" : "unknown"),
                 text: zoneText + (zv ? " \u00b7 " + zv : "") + (tags.length ? " (" + tags.join(", ") + ")" : "") }
    var s = p.sizeClass
    var rocky = { label: "Rocky", mark: mark(s === "rocky" ? "yes" : s === "transitional" ? "part" : s === "large" ? "no" : "unknown"),
                  text: (s === "rocky" ? "likely rocky" : s === "transitional" ? "transitional" : s === "large" ? "likely gas/ice" : "unknown")
                        + (isNull(p.pl_rade) ? "" : " \u00b7 " + fmtRadius(p.pl_rade) + " (Earth radii)") }
    var t = p.tempClass
    var temp = { label: "Temperate", mark: mark(t === "temperate" ? "yes" : t === "not temperate" ? "no" : "unknown"),
                 text: (t === "temperate" ? "temperate" : t === "not temperate" ? "not temperate" : "unknown")
                       + (isNull(p.pl_eqt) ? "" : " \u00b7 " + fmtTempDetail(p.pl_eqt)) }
    return [zone, rocky, temp]
}

function checklistShort(p) {  // page 2, under header "zone \u00b7 rocky \u00b7 temp": "+ / ~ / x" in that order
    var c = checklist(p)
    return c.length ? c[0].mark + " / " + c[1].mark + " / " + c[2].mark : ""
}

var CAVEAT = "Could have liquid water with the right atmosphere \u2014 not proof of life."

// ---------------------------------------------------------------- data loading
var BOOLS = { insolEstimated: 1, teffApprox: 1, "new": 1 }

function _distKey(a, b) {
    var an = isNull(a.distLy), bn = isNull(b.distLy)
    if (an !== bn) return an ? 1 : -1
    if (!an && a.distLy !== b.distLy) return a.distLy - b.distLy
    return a.pl_name < b.pl_name ? -1 : a.pl_name > b.pl_name ? 1 : 0
}

// Same orders as scripts/update_catalog.py (used when a live catalog has no pages).
function computePages(planets) {
    var idx = planets.map(function (_, i) { return i })
    var latest = idx.slice().sort(function (i, j) { return planets[i].pl_name < planets[j].pl_name ? -1 : planets[i].pl_name > planets[j].pl_name ? 1 : 0 })
    latest = stableDesc(latest, function (i) { return planets[i].firstSeen || "" })
    latest = stableDesc(latest, function (i) { return planets[i].disc_pubdate || "" })
    var rank = { YES: 0, MAYBE: 1 }
    var gold = idx.filter(function (i) { return planets[i].goldilocks in rank })
    gold.sort(function (i, j) {
        if (rank[planets[i].goldilocks] !== rank[planets[j].goldilocks]) return rank[planets[i].goldilocks] - rank[planets[j].goldilocks]
        return _distKey(planets[i], planets[j])
    })
    var closest = idx.filter(function (i) { return !isNull(planets[i].distLy) })
    closest.sort(function (i, j) { return planets[i].distLy !== planets[j].distLy ? planets[i].distLy - planets[j].distLy
        : planets[i].pl_name < planets[j].pl_name ? -1 : planets[i].pl_name > planets[j].pl_name ? 1 : 0 })
    return { latest: latest, goldilocks: gold, closest: closest }
}
function stableDesc(arr, key) {  // stable sort by key descending (like Python's stable sort)
    return arr.map(function (v, k) { return [v, k] }).sort(function (a, b) {
        var ka = key(a[0]), kb = key(b[0])
        if (ka !== kb) return ka < kb ? 1 : -1
        return a[1] - b[1]
    }).map(function (x) { return x[0] })
}

function _hostIndex(planets) {
    var h = Object.create(null)
    if (!planets || planets.length > MAX_ROWS) return h
    for (var i = 0; i < planets.length; i++) {
        var k = planets[i] ? planets[i].hostname : ""
        if (typeof k === "string" && k.length > MAX_FIELD_CHARS) k = k.slice(0, MAX_FIELD_CHARS)
        if (!h[k]) h[k] = []
        h[k].push(i)
    }
    return h
}

function validPages(pages, n) {
    if (!pages || !Array.isArray(pages.latest) || !Array.isArray(pages.goldilocks) || !Array.isArray(pages.closest)) return false
    for (var k in { latest: 1, goldilocks: 1, closest: 1 })
        for (var i = 0; i < pages[k].length; i++)
            if (!(pages[k][i] >= 0 && pages[k][i] < n)) return false
    return true
}

function _finish(meta, planets, pages, kind) {
    if (!validPages(pages, planets.length)) pages = computePages(planets)
    return { meta: meta || ({}), planets: planets, pages: pages, byHost: _hostIndex(planets), kind: kind }
}

// Live / cached catalog.json (object or JSON text): {meta..., planets:[{...}]}.
function fromCatalog(cat) {
    if (typeof cat === "string") {
        if (cat.length > MAX_CACHE_BYTES) return null
        cat = JSON.parse(cat)
    }
    if (!cat || !Array.isArray(cat.planets)) throw new Error("catalog has no planets")
    if (cat.planets.length > MAX_ROWS) return null
    var planets = cat.planets.filter(function (p) { return p && p.pl_controv_flag !== 1 })
    _boundPlanetStrings(planets)
    var filtered = planets.length !== cat.planets.length
    var meta = ({})
    for (var k in cat) if (k !== "planets" && k !== "pages") meta[k] = cat[k]
    // Precomputed pages are index-based: reuse them only if no disputed row was removed.
    var pages = (!filtered && validPages(cat.pages, planets.length)) ? cat.pages : null
    return _finish(meta, planets, pages, cat.kind || "cache")
}

// Bundled shards: array of shard modules [{meta, columns, dictColumns, dicts, pages, shardIndex, rowOffset, rows}].
function fromShards(shards) {
    var list = Array.prototype.slice.call(shards).filter(function (s) { return !!s })
        .sort(function (a, b) { return a.shardIndex - b.shardIndex })
    if (!list.length) throw new Error("no shards")
    var head = list[0]
    if (list.length !== head.shardCount) throw new Error("shard count " + list.length + " != " + head.shardCount)
    for (var q = 0; q < list.length; q++)
        if (list[q].shardIndex !== q + 1 || list[q].shardCount !== head.shardCount)
            throw new Error("shard index gap at position " + (q + 1))
    var planets = []
    for (var s = 0; s < list.length; s++) {
        var sh = list[s]
        if (sh.rowOffset !== planets.length) throw new Error("shard gap at " + sh.shardIndex)
        for (var r = 0; r < sh.rows.length; r++) {
            var row = sh.rows[r], p = ({})
            for (var c = 0; c < head.columns.length; c++) {
                var col = head.columns[c], v = row[c]
                if (head.dictColumns.indexOf(col) >= 0 && v !== null) v = head.dicts[col][v]
                if (BOOLS[col]) v = !!v
                p[col] = v
            }
            planets.push(p)
        }
    }
    var kept = head.meta && head.meta.counts ? head.meta.counts.kept : null
    if (typeof kept === "number" && planets.length !== kept)
        throw new Error("planet count " + planets.length + " != kept " + kept)
    return _finish(head.meta, planets, head.pages, "snapshot")
}

// ---------------------------------------------------------------- v1.2.0 beginner scorecard (plain English; values only from catalog fields)
function _grouped(s) {
    var parts = s.split("."), ip = parts[0], neg = ip.charAt(0) === "-"
    if (neg) ip = ip.slice(1)
    ip = ip.replace(/\B(?=(\d{3})+(?!\d))/g, ",")
    return (neg ? "-" : "") + ip + (parts.length > 1 ? "." + parts[1] : "")
}
function _limitsFor(p) {
    if (!p || isNull(p.st_teff)) return null
    var used = Math.min(Math.max(p.st_teff, TEFF_MIN), TEFF_MAX)
    return { inner: sEff("recent_venus", used), outer: sEff("early_mars", used) }
}
function _estTag(p) { return (p && (p.insolEstimated || p.teffApprox)) ? "est." : "" }

// Water zone row: pill YES/MAYBE/HOT/COLD/?, plain takeaway, secondary sunlight, bar position 0..1 (HOT | ZONE | COLD)
function scoreZone(p) {
    if (!p) return { pill: "?", kind: "unknown", text: "", metric: "", pos: -1, est: "" }
    var z = p.hzZone, s = p.insolUsed, L = _limitsFor(p)
    var metric = isNull(s) ? "" : (s > 0 && s < 0.005 ? "<0.01" : _grouped(fmtInsol(s).replace(" \u00d7 Earth", ""))) + "\u00d7 Earth sunlight"
    var pill = "?", kind = "unknown", text = "Not enough star data", pos = -1
    if (z === "conservative") { pill = "YES"; kind = "yes"; text = "Right distance for liquid water" }
    else if (z === "optimistic") {
        pill = "MAYBE"; kind = "part"
        if (!isNull(s) && L) text = s > Math.sqrt(L.inner * L.outer) ? "At the warm edge of the water zone" : "At the cool edge of the water zone"
    } else if (z === "outside") {
        if (!isNull(s) && L && s < L.outer) { pill = "COLD"; kind = "no"; text = "Too far \u2014 frozen" }
        else if (!isNull(s) && L) { pill = "HOT"; kind = "no"; text = "Way too close \u2014 scorching" }
        else { pill = "NO"; kind = "no"; text = "Outside the water zone" }
    }
    if (z !== "unknown" && z !== undefined && !isNull(s) && L && s > 0) {
        var ls = Math.log(s), li = Math.log(L.inner), lo = Math.log(L.outer)
        if (s > L.inner) pos = 0.33 * Math.max(0.05, 1 - Math.min(1, (ls - li) / Math.log(50)))
        else if (s >= L.outer) pos = 0.33 + 0.34 * (li - ls) / (li - lo)
        else pos = 0.67 + 0.33 * Math.min(0.95, Math.max(0.05, (lo - ls) / Math.log(50)))
    }
    return { pill: pill, kind: kind, text: text, metric: metric, pos: pos, est: _estTag(p) }
}

// Surface row
function scoreSize(p) {
    if (!p) return { pill: "?", kind: "unknown", text: "", metric: "" }
    var s = p.sizeClass, r = p.pl_rade
    var metric = isNull(r) ? "" : _grouped(fixed(r, r >= 10 ? 1 : 2)) + "\u00d7 Earth width"
    if (s === "rocky") return { pill: "ROCKY", kind: "yes", text: "Likely rocky, near Earth size", metric: metric }
    if (s === "transitional") return { pill: "MAYBE", kind: "part", text: "Between rocky & gas", metric: metric }
    if (s === "large") return { pill: "GAS/ICE", kind: "no", text: "Likely gas or ice giant", metric: metric }
    return { pill: "?", kind: "unknown", text: "Size not measured", metric: metric }
}

// Temperature row: leads with degrees C; Kelvin in parentheses. Thresholds = goldilocks.py TEMP_MIN 175 K / TEMP_MAX 320 K.
function scoreTemp(p) {
    if (!p || isNull(p.pl_eqt)) return { pill: "?", kind: "unknown", text: NULL, metric: "" }
    var k = p.pl_eqt, c = k - 273
    var deg = _degC(k) + " \u00b0C"
    var pill, kind, feel
    if (k >= TEMP_MIN && k <= TEMP_MAX) {
        pill = "MILD"; kind = "yes"; feel = c >= 0 && c <= 40 ? "comfortable" : c > 40 ? "warm" : "chilly"
    } else if (k > TEMP_MAX) {
        kind = "no"
        if (c >= 100) { pill = "HOT"; feel = "scorching" } else { pill = "WARM"; feel = "warm" }
    } else {
        pill = "COLD"; kind = "no"; feel = "frozen"
    }
    return { pill: pill, kind: kind, text: deg + " \u00b7 " + feel, metric: "(" + _grouped(fmtTempK(k)) + ")" }
}

function scorecard(p) {
    var z = scoreZone(p), s = scoreSize(p), t = scoreTemp(p)
    return [
        { label: "Water zone", pill: z.pill, kind: z.kind, text: z.text, metric: z.metric, pos: z.pos, est: z.est },
        { label: "Surface", pill: s.pill, kind: s.kind, text: s.text, metric: s.metric, pos: -1, est: "" },
        { label: "Temp", pill: t.pill, kind: t.kind, text: t.text, metric: t.metric, pos: -1, est: "" }
    ]
}

function verdictText(p) { return "Goldilocks: " + (p && p.goldilocks ? p.goldilocks : "?") }

// ---------------------------------------------------------------- v1.3.0 table cells (same pills as the scorecard; values only from catalog fields)
function tableZone(p) { return p ? scoreZone(p).pill : "?" }        // YES / MAYBE / HOT / COLD / NO / ?
function tableSurface(p) { return p ? scoreSize(p).pill : "?" }     // ROCKY / MAYBE / GAS/ICE / ?
function tableTemp(p) {                                             // "1,471 °C" / "-55 °C" / em dash
    if (!p || isNull(p.pl_eqt)) return NULL
    return _degC(p.pl_eqt) + " \u00b0C"
}
function tableSize(p) {                                             // "1.0× Earth" / "12.1× Earth" / em dash
    if (!p || isNull(p.pl_rade)) return NULL
    var r = p.pl_rade
    return _grouped(fixed(r, 1)) + "\u00d7 Earth"   // one decimal: "1.0× Earth", "12.1× Earth"
}

// ---------------------------------------------------------------- v1.4.0 differentiating table cells + star type
// Table units are short so 7 columns fit: "× E" = times Earth, "× J" = times Jupiter (spelled out in Enter details).
function colSize(p) {                       // "1.02× E" / "12.1× E" / em dash
    if (!p || isNull(p.pl_rade)) return NULL
    var r = p.pl_rade
    return _grouped(fixed(r, r < 10 ? 2 : 1)) + "\u00d7 E"
}
function colYear(p) {                       // orbital period: "14.4 h" / "3.2 d" / "267 d" / "1.8 yr" / "1,200 yr"
    if (!p || isNull(p.pl_orbper) || p.pl_orbper <= 0) return NULL
    var d = p.pl_orbper
    if (d < 1) {
        var h = fixed(d * 24, 1)
        return Number(h) >= 23.95 ? "1.0 d" : h + " h"   // 0.998 d would read "24.0 h"
    }
    if (d < 365.25) {
        if (d < 100) {
            var s1 = fixed(d, 1)
            if (Number(s1) < 100) return s1 + " d"
        }
        var s0 = fixed(d, 0)
        return Number(s0) >= 365.25 ? "1.0 yr" : _grouped(s0) + " d"
    }
    var y = d / 365.25
    return _grouped(fixed(y, y < 100 ? 1 : 0)) + " yr"
}
function massKind(prov) {                   // "min" (Msini) | "est" (M-R relationship) | "measured" | ""
    if (prov === null || prov === undefined || prov === "") return ""
    var s = String(prov)
    if (/^msin\s*\(?i\)?$/i.test(s)) return "min"
    if (/m-r/i.test(s)) return "est"
    return "measured"
}
function _massNumber(m, shortUnit) {
    if (m < EARTH_MASSES_PER_JUPITER) return _grouped(fixed(m, m < 10 ? 2 : 1)) + (shortUnit ? "\u00d7 E" : "\u00d7 Earth")
    var mj = m / EARTH_MASSES_PER_JUPITER
    return _grouped(fixed(mj, mj < 10 ? 2 : 1)) + (shortUnit ? "\u00d7 J" : "\u00d7 Jupiter")
}
function colMass(p) {                       // "\u22651.07× E" / "~1.30× E" / "12.4× E" / "4.20× J" / em dash
    if (!p || isNull(p.pl_bmasse)) return NULL
    var k = massKind(p.pl_bmassprov)
    return (k === "min" ? "\u2265" : k === "est" ? "~" : "") + _massNumber(p.pl_bmasse, true)
}
function massLong(p) {                      // details: "\u22651.06× Earth" / "15.46× Jupiter"
    if (!p || isNull(p.pl_bmasse)) return NULL
    var k = massKind(p.pl_bmassprov)
    return (k === "min" ? "\u2265" : k === "est" ? "~" : "") + _massNumber(p.pl_bmasse, false)
}
function massProvenanceText(p) {            // plain English provenance for Enter details
    if (!p || isNull(p.pl_bmasse)) return "mass not measured"
    var k = massKind(p.pl_bmassprov)
    if (k === "min") return "minimum mass (Msini)"
    if (k === "est") return "estimated from size (M-R)"
    if (k === "measured") return "measured mass"
    return "mass method unknown"
}
function colSunlight(p) {                   // "0.64× E" / "1,543× E" / em dash (insolUsed = NASA insolation or the documented estimate)
    if (!p) return NULL
    var s = !isNull(p.insolUsed) ? p.insolUsed : p.pl_insol
    if (isNull(s)) return NULL
    if (s > 0 && s < 0.005) return "<0.01\u00d7 E"   // tiny but not zero
    return _grouped(fmtInsol(s).replace(" \u00d7 Earth", "")) + "\u00d7 E"
}

// Spectral type: decode HTML entities (11 NASA rows carry "&plusmn;"), then read the class letter and luminosity class.
var HTML_NAMED = { plusmn: "\u00b1", amp: "&", lt: "<", gt: ">", nbsp: " ", deg: "\u00b0", minus: "-", ndash: "-", mdash: "-" }
function decodeEntities(s) {
    if (s === null || s === undefined) return ""
    s = String(s)
    s = s.replace(/&#x([0-9a-f]+);?/gi, function (_, h) { return String.fromCharCode(parseInt(h, 16)) })
    s = s.replace(/&#(\d+);?/g, function (_, d) { return String.fromCharCode(parseInt(d, 10)) })
    s = s.replace(/&([a-z]+)(;|(?![a-z]))/gi, function (m, n) { var k = n.toLowerCase(); return HTML_NAMED.hasOwnProperty(k) ? HTML_NAMED[k] : "" })
    return s.replace(/&/g, "")
}
var STAR_WORDS = { O: "blue", B: "blue-white", A: "white", F: "yellow-white", G: "Sun-like", K: "orange", M: "red" }
function _letterFromTeff(t) {
    if (t >= 30000) return "O"
    if (t >= 10000) return "B"
    if (t >= 7500) return "A"
    if (t >= 6000) return "F"
    if (t >= 5200) return "G"
    if (t >= 3700) return "K"
    if (t >= 2400) return "M"
    return "L"
}
// returns { letter, giant, whiteDwarf, brown } or null
function spectralInfo(p) {
    if (!p) return null
    var raw = p.st_spectype
    if (raw !== null && raw !== undefined && String(raw).trim() !== "") {
        var s = decodeEntities(raw).trim()
        var up = s.toUpperCase()
        if (/^(WD|D[ABCOQZX])\b/.test(up) || up === "D") return { letter: "D", giant: false, whiteDwarf: true, brown: false }
        var m = up.match(/^\s*([OBAFGKMLTYS])(?![A-Z]*\s*D)/)
        if (m) {
            var letter = m[1]
            // luminosity class: roman numerals after the subclass; III / II / I = giant, IV = subgiant, V = dwarf
            var rest = up.slice(m.index + 1)
            var lm = rest.match(/(^|[^IVX])(IV|III|II|VI|I|V)/)
            var lum = lm ? lm[2] : ""
            var brown = letter === "L" || letter === "T" || letter === "Y"
            return { letter: letter, giant: lum === "III" || lum === "II" || lum === "I", whiteDwarf: false, brown: brown, lum: lum }
        }
    }
    if (!isNull(p.st_teff)) {
        var L = _letterFromTeff(p.st_teff)
        return { letter: L, giant: false, whiteDwarf: false, brown: L === "L", lum: "" }
    }
    return null
}
function starType(p) {                      // "red dwarf" / "orange giant" / "Sun-like" / "white dwarf" / "brown dwarf" / em dash
    var i = spectralInfo(p)
    if (!i) return NULL
    if (i.whiteDwarf) return "white dwarf"
    if (i.brown) return "brown dwarf"
    var w = STAR_WORDS[i.letter] || ""
    if (w === "") return NULL
    if (i.giant) return w + " giant"
    if (i.letter === "M") return "red dwarf"
    return w
}
function starTypeDetail(p) {                // "red dwarf (M5.5 V)"; the spectral text is entity-decoded
    var t = starType(p)
    var raw = p ? p.st_spectype : null
    if (raw === null || raw === undefined || typeof raw !== "string" || raw.trim() === "") return t
    var s = decodeEntities(raw).replace(/\s+/g, " ").trim()
    return t === NULL ? s : t + " (" + s + ")"
}
function sizeLong(p) {
    if (!p || isNull(p.pl_rade)) return NULL
    var r = p.pl_rade
    return _grouped(fixed(r, r < 10 ? 2 : 1)) + "\u00d7 Earth"
}
function earthCompareLine(p) {              // scorecard: "1.02× Earth · year 11.2 d · \u22651.06× Earth mass · red dwarf"
    if (!p) return ""
    var mass = isNull(p.pl_bmasse) ? NULL : massLong(p) + " mass"
    return sizeLong(p) + " \u00b7 year " + colYear(p) + " \u00b7 " + mass + " \u00b7 " + starType(p)
}
