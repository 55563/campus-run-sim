"""Generate GPX (with timestamps) from the campus track KML."""
import datetime
import math
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
KML_CANDIDATES = [
    os.path.join(HERE, "..", "track-WGS84.kml"),
    os.path.join(HERE, "track-WGS84.kml"),
]


def load_points():
    for p in KML_CANDIDATES:
        p = os.path.abspath(p)
        if os.path.exists(p):
            body = re.search(r"<coordinates>(.*?)</coordinates>", open(p, encoding="utf-8").read(), re.S).group(1)
            pts = []
            for tok in body.split():
                lon, lat, *_ = tok.split(",")
                pts.append((float(lat), float(lon)))
            return pts
    raise SystemExit("找不到 track-WGS84.kml")


def hav(p, q):
    R = 6371008.8
    la1, lo1 = math.radians(p[0]), math.radians(p[1])
    la2, lo2 = math.radians(q[0]), math.radians(q[1])
    d = math.sin((la2 - la1) / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin((lo2 - lo1) / 2) ** 2
    return 2 * R * math.asin(math.sqrt(d))


def build(laps=1, speed=3.0, start=None):
    pts = load_points()
    if abs(pts[0][0] - pts[-1][0]) > 1e-9 or abs(pts[0][1] - pts[-1][1]) > 1e-9:
        pts.append(pts[0])
    lap_len = sum(hav(pts[i], pts[i + 1]) for i in range(len(pts) - 1))

    start = start or datetime.datetime.now(datetime.timezone.utc)
    out = []
    t = 0.0
    for lap in range(laps):
        for i in range(len(pts) - 1):
            p = pts[i]
            ts = start + datetime.timedelta(seconds=t)
            out.append((p[0], p[1], ts))
            t += hav(pts[i], pts[i + 1]) / speed
    last = pts[-1]
    out.append((last[0], last[1], start + datetime.timedelta(seconds=t)))
    return out, lap_len, t


def write_gpx(path, rows):
    body = []
    for lat, lon, ts in rows:
        body.append(
            f'      <trkpt lat="{lat:.8f}" lon="{lon:.8f}">\n'
            f'        <time>{ts.strftime("%Y-%m-%dT%H:%M:%SZ")}</time>\n'
            f'      </trkpt>'
        )
    gpx = (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<gpx version="1.1" creator="campus-run-sim" xmlns="http://www.topografix.com/GPX/1/1">\n'
        '  <trk>\n    <name>NTU Qidong track</name>\n    <trkseg>\n'
        + "\n".join(body)
        + "\n    </trkseg>\n  </trk>\n</gpx>\n"
    )
    open(path, "w", encoding="utf-8").write(gpx)
    return path


if __name__ == "__main__":
    laps = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    speed = float(sys.argv[2]) if len(sys.argv) > 2 else 3.0
    rows, lap_len, total_t = build(laps, speed)
    out = os.path.join(HERE, f"track_{laps}laps_{speed:g}ms.gpx")
    write_gpx(out, rows)
    print(f"lap={lap_len:.1f} m  laps={laps}  speed={speed} m/s  total={lap_len*laps:.0f} m  {total_t/60:.1f} min")
    print("->", out, len(rows), "points")
