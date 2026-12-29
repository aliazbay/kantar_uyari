"""Extracts the "approach path" of every station from the OpenStreetMap road network.

So that the app can tell offline whether the driver is on the station's road and heading
toward it, every station gets:

  "road": {"key": "D 100", "paths": [[[lat, lon], ...], ...]}

Each "path" is ordered from far away toward the station (the last point is the station's
projection onto the road) and is at most PATH_LEN_M long. A divided road has a single path:
only drivers on the station's side are alerted. A two-way road has two paths.

Method: find the main road segment nearest to the station, then go back node by node against
the traffic and look for the most natural route (straight on, same road number, same class).
Tracing continues even if the road's name/number changes; going by name alone left most paths
shorter than 1 km, and the 10 km alert never came.
"""
import heapq
import math
import re

PATH_LEN_M = 13000
BOX_M = 14500  # radius of the fetched road network; a path cannot leave it

CLASS_RANK = {"motorway": 0, "trunk": 0, "primary": 1, "secondary": 2, "tertiary": 3}
ROAD_FILTER = '["highway"~"^(motorway|trunk|primary|secondary)(_link)?$"]'


def dist_m(a, b):
    r = 6371000.0
    p1, p2 = math.radians(a[0]), math.radians(b[0])
    dp, dl = p2 - p1, math.radians(b[1] - a[1])
    h = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(min(1.0, math.sqrt(h)))


def path_len(p):
    return sum(dist_m(p[i], p[i + 1]) for i in range(len(p) - 1))


def _project(p, a, b):
    """Projection of point p onto segment a-b: (distance_m, point)."""
    kx, ky = 111320.0 * math.cos(math.radians(p[0])), 110540.0
    ax, ay = (a[1] - p[1]) * kx, (a[0] - p[0]) * ky
    dx, dy = (b[1] - a[1]) * kx, (b[0] - a[0]) * ky
    l2 = dx * dx + dy * dy
    t = 0.0 if l2 == 0 else max(0.0, min(1.0, -(ax * dx + ay * dy) / l2))
    return math.hypot(ax + t * dx, ay + t * dy), (a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1]))


def bearing(a, b):
    p1, p2 = math.radians(a[0]), math.radians(b[0])
    dl = math.radians(b[1] - a[1])
    y = math.sin(dl) * math.cos(p2)
    x = math.cos(p1) * math.sin(p2) - math.sin(p1) * math.cos(p2) * math.cos(dl)
    return (math.degrees(math.atan2(y, x)) + 360) % 360


def main_ref(ref):
    """Matches different spellings of the same road: "D-100", "D 100", "D100-06" -> "D100"."""
    m = re.match(r"([A-Za-z]+)[\s-]*0*(\d+)", ref.strip())
    return (m.group(1).upper() + m.group(2)) if m else ref.strip()


def angle(a, b):
    return abs((a - b + 540) % 360 - 180)


def simplify(pts, tol=8.0):
    """Douglas-Peucker simplification (tolerance in metres)."""
    if len(pts) < 3:
        return pts
    keep = {0, len(pts) - 1}
    stack = [(0, len(pts) - 1)]
    while stack:
        i, j = stack.pop()
        best, idx = tol, None
        for k in range(i + 1, j):
            d, _ = _project(pts[k], pts[i], pts[j])
            if d > best:
                best, idx = d, k
        if idx is not None:
            keep.add(idx)
            stack += [(i, idx), (idx, j)]
    return [pts[k] for k in sorted(keep)]


class RoadGraph:
    """The main roads around a station; can be walked backwards node by node."""

    def __init__(self, elements):
        self.pos = {}
        self.ways = []
        self.pred = {}  # node -> [(previous node, way)]
        for el in elements:
            if el.get("type") != "way":
                continue
            nodes, geom = el.get("nodes", []), el.get("geometry", [])
            if len(nodes) < 2 or len(nodes) != len(geom):
                continue
            t = el.get("tags", {})
            hw = t.get("highway", "")
            ow = t.get("oneway", "")
            nodes = list(nodes)
            geom = [(g["lat"], g["lon"]) for g in geom]
            if ow == "-1":
                nodes.reverse()
                geom.reverse()
            oneway = ow in ("yes", "1", "true", "-1") or (
                ow != "no" and (hw.startswith("motorway") or t.get("junction") == "roundabout"))
            w = {
                "id": el["id"], "nodes": nodes, "oneway": oneway, "link": hw.endswith("_link"),
                "rank": CLASS_RANK.get(hw.replace("_link", ""), 4),
                "refs": {r.strip() for r in (t.get("ref") or "").split(";") if r.strip()},
                "main": {main_ref(r) for r in (t.get("ref") or "").split(";") if r.strip()},
                "name": t.get("name") or "",
            }
            self.ways.append(w)
            self.pos.update(zip(nodes, geom))
            for a, b in zip(nodes, nodes[1:]):
                self.pred.setdefault(b, []).append((a, w))
                if not oneway:
                    self.pred.setdefault(a, []).append((b, w))

    def nearest(self, p, max_m, against=None):
        """The road segment served by the station at p: (distance, way, node_a, node_b, projection).

        The main road is preferred even if a side road is closer; a link road is chosen only if
        the main road is clearly farther away (stations at toll or interchange exits). If against
        is given, only one-way carriageways running opposite to that direction (degrees) count.
        """
        best = None
        for w in self.ways:
            if against is not None and not w["oneway"]:
                continue
            extra = 40 * w["rank"] + (100 if w["link"] else 0)
            for a, b in zip(w["nodes"], w["nodes"][1:]):
                if against is not None and angle(bearing(self.pos[a], self.pos[b]), against) < 120:
                    continue
                d, q = _project(p, self.pos[a], self.pos[b])
                if d <= max_m and (best is None or d + extra < best[0]):
                    best = (d + extra, d, w, a, b, q)
        return best and best[1:]

    def trace_back(self, start, first_next, way):
        """Finds the most natural route of PATH_LEN_M from node start against the traffic.

        Dijkstra: going straight on with the same road number and class is cheap; turns, link
        roads and dropping to a lower class are expensive. State = directed segment (for the turn
        angle). A route that makes a U-turn and comes back past the station is forbidden.
        The returned list is ordered from far away to start.
        """
        origin = self.pos[start]
        refs, rank = way["main"], way["rank"]
        # entry: (cost, counter, node, next point, length, index of the previous entry, farthest)
        heap, count = [(0.0, 0, start, first_next, 0.0, -1, 0.0)], 1
        done, seen = [], set()
        best = None
        while heap:
            cost, _, node, nxt, length, parent, far = heapq.heappop(heap)
            here = self.pos[node]
            if (node, nxt) in seen:
                continue
            seen.add((node, nxt))
            idx = len(done)
            done.append((node, parent))
            # Routes that curl back (U-turn) or stay short are penalised.
            score = (cost + max(0.0, PATH_LEN_M - dist_m(origin, here))
                     + 3 * max(0.0, PATH_LEN_M - length))
            if best is None or score < best[0]:
                best = (score, idx)
            if length >= PATH_LEN_M:
                continue
            out_b = bearing(here, nxt) if here != nxt else None
            for u, w in self.pred.get(node, []):
                pu = self.pos[u]
                step = dist_m(pu, here)
                if step == 0:
                    continue
                turn = 0 if out_b is None else angle(bearing(pu, here), out_b)
                if turn > 150:
                    continue
                away = dist_m(origin, pu)
                # Checks the segment, not the node: both ends of a long straight segment can be far away.
                if far > 150 and _project(origin, pu, here)[0] < 0.4 * far:
                    continue
                factor = 1.0 + 0.4 * max(0, w["rank"] - rank) + (0.8 if w["link"] else 0)
                if refs and not (w["main"] & refs):
                    factor += 0.15
                pen = 0 if turn <= 30 else (turn - 30) * 5 if turn <= 100 else 1500
                heapq.heappush(heap, (cost + step * factor + pen, count, u, here, length + step, idx,
                                      max(far, away)))
                count += 1
        pts, i = [], best[1]
        while i >= 0:
            node, i = done[i]
            pts.append(self.pos[node])
        return pts


def box(lat, lon, r=BOX_M):
    dlat, dlon = r / 110540.0, r / (111320.0 * math.cos(math.radians(lat)))
    return f"{lat - dlat:.4f},{lon - dlon:.4f},{lat + dlat:.4f},{lon + dlon:.4f}"


def road_query(lat, lon):
    return f"[out:json][timeout:90];way{ROAD_FILTER}({box(lat, lon)});out body geom;"


def approach(graph, p, max_m, against=None):
    """Road data for the station at p, or None (if there is no main road nearby).

    dirs: the direction in which each path reaches the station (degrees); tells apart
    stations facing each other.
    """
    hit = graph.nearest(p, max_m, against)
    if hit is None:
        return None
    d, w, a, b, q = hit
    raw = [graph.trace_back(a, graph.pos[b], w) + [q]]
    dirs = [bearing(graph.pos[a], graph.pos[b])]
    if not w["oneway"]:
        raw.append(graph.trace_back(b, graph.pos[a], w) + [q])
        dirs.append(bearing(graph.pos[b], graph.pos[a]))
    paths = []
    for pts in raw:
        total = 0.0
        for i in range(len(pts) - 1, 0, -1):
            total += dist_m(pts[i - 1], pts[i])
            if total >= PATH_LEN_M:
                pts = pts[i - 1:]
                break
        paths.append([[round(x, 5), round(y, 5)] for x, y in simplify(pts)])
    key = sorted(w["refs"])[0] if w["refs"] else (w["name"] or None)
    return {"dist": d, "rank": w["rank"], "link": w["link"], "oneway": w["oneway"], "key": key, "q": q,
            "paths": paths, "dirs": dirs}
