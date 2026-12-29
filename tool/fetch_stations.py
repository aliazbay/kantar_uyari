#!/usr/bin/env python3
"""Fetches roadside inspection stations ("kantar") in Türkiye from OpenStreetMap and
writes them to assets/stations.json.

Two kinds of records are produced:
  kdi     Name/tags show an official inspection station, plus data/ek_istasyonlar.csv
          (a list checked by hand on satellite imagery; mostly from Overture Maps "places")
  kantar  Unnamed/generic "weighbridge" records; kept only if right beside a motorway or trunk
          road (<= SIDE_M) and not visibly private (factory, port, municipality, paid scale).
          The app announces these as "doğrulanmamış" (unverified).

data/elenen_osm.csv: OSM records that satellite imagery shows to be private scales
(port, truck park, silo...); these are left out.

Streets, bus stops, villages, apartments, shops etc. that merely have "kantar" in their name
are NOT included.

The approach path of every station is extracted too (see tool/station_roads.py). Records without
a main road nearby are dropped: the "same road?" check is impossible without one. Two stations
facing each other (one per direction) stay separate records.

Usage:
  python3 tool/fetch_stations.py            # fresh data from OSM
  python3 tool/fetch_stations.py --cache    # reuse earlier Overpass responses
  python3 tool/fetch_stations.py --only-kdi # leave out unverified weighbridges
Needs only the standard library.
"""
import argparse
import csv
import hashlib
import json
import os
import re
import sys
import time
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone

from station_roads import RoadGraph, angle, approach, dist_m, path_len, road_query

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
CACHE_DIR = os.path.join(ROOT, "build", "overpass_cache")
OUT = os.path.join(ROOT, "assets", "stations.json")
EXTRA = os.path.join(ROOT, "data", "ek_istasyonlar.csv")
REJECTED = os.path.join(ROOT, "data", "elenen_osm.csv")

KDI_ROAD_M = 300  # an official station can be at most this far from the main road
SIDE_M = 120      # an unverified weighbridge must be right beside the road
MERGE_M = 700     # records in the same direction within this distance count as one station

ENDPOINTS = [
    "https://overpass-api.de/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
    "https://overpass.private.coffee/api/interpreter",
]

AREA = 'area["ISO3166-1"="TR"][admin_level=2]->.tr;'
# Overpass's case-insensitive search does not match the Turkish letters İ/ı/ğ, so they are
# spelled out one by one (otherwise "Denetim İstasyonu" is not found).
QUERIES = {
    "etiket": f"""[out:json][timeout:90];{AREA}
(
  nwr["amenity"~"^(weighbridge|weightbridge|weigh_station|weigh_bridge)$"](area.tr);
  nwr["highway"~"^(weigh_station|weighbridge)$"](area.tr);
  nwr["service"~"weigh_station|weigh_?bridge|weight_bridge"](area.tr);
  nwr["man_made"~"^(weighbridge|weigh_bridge)$"](area.tr);
);
out center tags;""",
    "isim": f"""[out:json][timeout:90];{AREA}
(
  nwr["name"~"denet[iİıI]m [iİıI]stasyon|denetleme|kontrol (noktas|[iİıI]stasyon)|kantar[ıIiİ]?( |$)|tart[ıIiİ] [iİıI]stasyon|KD[İI]( |$)",i](area.tr);
  nwr["ref"~"kantar [iİıI]stasyon",i](area.tr);
);
out center tags;""",
}

_TR = str.maketrans("İIıiĞğŞşÇçÖöÜü", "iiiiggssccoouu")


def norm(s):
    return (s or "").translate(_TR).lower()


# Searched in the text after norm() (lower case, without Turkish letters).
OFFICIAL = re.compile(
    r"karayol\w*\b.*\b(denet\w*|kantar\w*)|yol kenari denet\w*|yol denetim|"
    r"agirlik (denet|kontrol)\w*|ulastirma bakanligi.*(kantar|denet|kontrol)|"
    r"^denetim istasyonu|\w+ denetim istasyonu|kantar istasyonu|\bkdi\b")
NOT_OFFICIAL = re.compile(
    r"trafik (tescil|denet)|emniyet|polis|saglik|bankacilik|cumhurbaskan|egzoz|arac muayene|gumruk|su denet")
WEIGH_KEYS = ("amenity", "service", "man_made", "highway")
PRIVATE = re.compile(
    r"\b(fabrika\w*|ltd|as|sti|san|tic|silo|hal|un|yem|beton|hafriyat|ocagi|maden\w*|tarim|"
    r"kooperatif\w*|ciftlik|seker|liman\w*|tersane|port|osb|gida|market|belediye\w*|yediemin|"
    r"antrepo|kati atik|zeytin|ton|tonluk|7-24|konteyner)\b")


def classify(tags):
    """'kdi', 'kantar' or None (not a station)."""
    text = norm(" ".join(tags.get(k, "") for k in ("name", "ref", "official_name", "description")))
    if OFFICIAL.search(text) and not NOT_OFFICIAL.search(text):
        return "kdi"
    if tags.get("office") == "government" and "kantar" in text:
        return "kdi"
    if any(re.search(r"weigh", tags.get(k, "")) for k in WEIGH_KEYS):
        if tags.get("access") in ("private", "customers", "no", "yes"):
            return None  # "yes" = a paid scale open to everyone
        if PRIVATE.search(norm(tags.get("operator", "")) + " " + text) or tags.get("operator"):
            return None
        return "kantar"
    return None


def tidy(name, kind):
    """Short name shown in the notification."""
    if kind == "kantar":
        return name or "Kantar"
    name = re.sub(r"^(T\.\s?C\.\s*)?Ulaştırma.*?Bakanlığı\s*", "", name)
    n = norm(name)
    # Names without a place name that only say "highways / roadside inspection station".
    if not n or re.fullmatch(r"(karayol\w*|karakol\w*|yol|kenari|agirlik|denet\w*|kontrol|noktasi|kantari?|istasyonu|\s)+", n):
        return "Denetim istasyonu"
    return name


def overpass(query, use_cache, first=0):
    """first: which server to try first (so parallel queries go to different servers)."""
    cache = os.path.join(CACHE_DIR, hashlib.sha1(query.encode()).hexdigest() + ".json")
    if use_cache and os.path.exists(cache):
        with open(cache, encoding="utf-8") as f:
            return json.load(f)
    data = urllib.parse.urlencode({"data": query}).encode()
    last = None
    for attempt in range(4):
        for k in range(len(ENDPOINTS)):
            url = ENDPOINTS[(first + k) % len(ENDPOINTS)]
            try:
                req = urllib.request.Request(
                    url, data=data, headers={"User-Agent": "osm-istasyon-betigi/0.2"})
                with urllib.request.urlopen(req, timeout=100) as r:
                    res = json.loads(r.read())
                # On a timeout Overpass returns 200, but with partial data and a "remark".
                if "error" in res.get("remark", ""):
                    raise RuntimeError(res["remark"])
                os.makedirs(CACHE_DIR, exist_ok=True)
                with open(cache, "w", encoding="utf-8") as f:
                    json.dump(res, f)
                return res
            except Exception as e:  # noqa: BLE001
                last = f"{url}: {str(e)[:120]}"
                print(f"  ! {last}", file=sys.stderr)
        time.sleep(5 * 2 ** attempt)
    raise RuntimeError(f"Overpass query failed: {last}")


def read_csv(path):
    if not os.path.exists(path):
        return []
    with open(path, newline="", encoding="utf-8") as f:
        return list(csv.DictReader(f))


def collect(use_cache):
    seen, out = set(), []
    rejected = {r["osm"].strip() for r in read_csv(REJECTED)}
    for src, q in QUERIES.items():
        els = overpass(q, use_cache)["elements"]
        print(f"[{src}] {len(els)} objects", file=sys.stderr)
        for el in els:
            if (el["type"], el["id"]) in seen:
                continue
            seen.add((el["type"], el["id"]))
            if f"{el['type']}/{el['id']}" in rejected:
                continue
            c = el if "lat" in el else el.get("center")
            tags = el.get("tags", {})
            kind = classify(tags)
            if c and kind:
                out.append({"lat": c["lat"], "lon": c["lon"], "kind": kind,
                            "name": (tags.get("name") or tags.get("ref") or "").strip()})
    for row in read_csv(EXTRA):
        try:
            out.append({"lat": float(row["lat"]), "lon": float(row["lon"]), "extra": True,
                        "kind": (row.get("tur") or "").strip() or "kdi",
                        "both": (row.get("yon") or "").strip() == "iki",
                        "name": (row.get("name") or "").strip()})
        except (KeyError, ValueError, TypeError):
            print(f"  ! skipped a row of ek_istasyonlar.csv: {row}", file=sys.stderr)
    return out


def merge(items):
    """Merges nearby records facing the same direction; opposite ones stay separate."""
    items.sort(key=lambda s: (s["kind"] != "kdi", not s.get("extra"), len(s["paths"]), s["dist"]))
    kept = []
    for s in items:
        for k in kept:
            if dist_m(k["q"], s["q"]) > MERGE_M:
                continue
            if any(angle(a, b) < 60 for a in k["dirs"] for b in s["dirs"]):
                if not k["name"]:
                    k["name"] = s["name"]
                break
        else:
            kept.append(s)
    return kept


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", action="store_true", help="reuse earlier Overpass responses")
    ap.add_argument("--only-kdi", action="store_true", help="leave out unverified weighbridges")
    args = ap.parse_args()

    points = collect(args.cache)
    if args.only_kdi:
        points = [p for p in points if p["kind"] == "kdi"]
    # Rounded to a ~1 km grid so that nearby points share a road network (fewer queries).
    cells = {}
    for p in points:
        cells.setdefault((round(p["lat"], 2), round(p["lon"], 2)), []).append(p)
    print(f"{len(points)} candidates, {len(cells)} road network queries", file=sys.stderr)

    located, failed = [], []

    def work(job):
        i, ((lat, lon), pts) = job
        try:
            graph = RoadGraph(overpass(road_query(lat, lon), args.cache, i)["elements"])
        except RuntimeError:
            return [], pts
        res = []
        for p in pts:
            max_m = KDI_ROAD_M if p["kind"] == "kdi" else SIDE_M
            a = approach(graph, (p["lat"], p["lon"]), max_m)
            if a is None or (p["kind"] == "kantar" and (a["rank"] > 0 or a["link"])):
                if p.get("extra"):
                    print(f"  ! no road found: {p['name']}", file=sys.stderr)
                continue
            res.append({**p, **a})
            if p.get("both") and a["oneway"]:
                # There is a station on both sides of the road: a separate record for the other carriageway.
                b = approach(graph, (p["lat"], p["lon"]), max_m, against=a["dirs"][0])
                if b is None:
                    print(f"  ! opposite carriageway not found: {p['name']}", file=sys.stderr)
                else:
                    res.append({**p, **b})
        return res, []

    # One query at a time per server.
    with ThreadPoolExecutor(len(ENDPOINTS)) as ex:
        for i, (ok, bad) in enumerate(ex.map(work, enumerate(cells.items())), 1):
            located += ok
            failed += bad
            if i % 10 == 0 or i == len(cells):
                print(f"  road network {i}/{len(cells)}", file=sys.stderr)
    if failed:
        # Silently writing partial data would drop existing stations from the list.
        raise SystemExit(f"No road data for {len(failed)} candidates; file not written. "
                         "Try again later with --cache.")

    stations = []
    for s in merge(located):
        stations.append({
            "id": f"{s['kind']}-{s['q'][0]:.4f}-{s['q'][1]:.4f}-{round(s['dirs'][0] / 90) % 4}",
            "name": tidy(s["name"], s["kind"]),
            "kind": s["kind"],
            "lat": round(s["q"][0], 6), "lon": round(s["q"][1], 6),
            "road": {"key": s["key"], "paths": s["paths"]},
        })
    stations.sort(key=lambda s: (s["kind"] != "kdi", s["lat"], s["lon"]))
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump({"generated": datetime.now(timezone.utc).isoformat(timespec="seconds"),
                   "source": "OpenStreetMap contributors (ODbL); Overture Maps Foundation places (CDLA-Permissive-2.0)", "stations": stations},
                  f, ensure_ascii=False, separators=(",", ":"))

    kdi = sum(s["kind"] == "kdi" for s in stations)
    lens = [path_len(p) for s in stations for p in s["road"]["paths"]]
    short = [s for s in stations if min(path_len(p) for p in s["road"]["paths"]) < 10500]
    print(f"{len(stations)} written: {kdi} inspection stations, {len(stations) - kdi} unverified weighbridges",
          file=sys.stderr)
    print(f"Approach paths: {len(lens)}, stations not covering 10 km: {len(short)}", file=sys.stderr)
    for s in short:
        print(f"  short: {s['id']} {s['name']} {s['road']['key']} "
              f"{[round(path_len(p)) for p in s['road']['paths']]}", file=sys.stderr)


if __name__ == "__main__":
    main()
