"""Download the road route and map tiles the tracking screenshot draws.

Widget tests have no network, so the screenshot runner reads these from the
external artifact folder (see AGENTS.md); without them the map stays grey.

    python tool/qa/fetch_map_fixture.py [artifact-root]

Map data (c) OpenStreetMap contributors; routing by the public OSRM server.
"""
import json
import math
import os
import sys
import time
import urllib.request

ORIGIN = (102.815522, 2.514904)  # collector, lon/lat on Jalan Sekolah, Segamat
DESTINATION = (102.828055, 2.501105)  # pickup address
ZOOM = 14  # the zoom EcoMap settles on for a route this long
VIEW = (420, 460)  # logical pixels to cover around the middle of the route
AGENT = {'User-Agent': 'qa-screenshot-fixture/1.0'}

root = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
    os.path.dirname(os.getcwd()), 'EcoCycle_Local_Artifacts')
out = os.path.join(root, 'map-fixture')


def get(url):
    with urllib.request.urlopen(
            urllib.request.Request(url, headers=AGENT), timeout=30) as reply:
        return reply.read()


def pixel(lon, lat):
    scale = 256 * 2 ** ZOOM
    sin = math.sin(math.radians(lat))
    return ((lon + 180) / 360 * scale,
            (0.5 - math.log((1 + sin) / (1 - sin)) / (4 * math.pi)) * scale)


os.makedirs(out, exist_ok=True)
body = json.loads(get(
    'https://router.project-osrm.org/route/v1/driving/'
    f'{ORIGIN[0]},{ORIGIN[1]};{DESTINATION[0]},{DESTINATION[1]}'
    '?overview=full&geometries=geojson'))
route = body['routes'][0]
points = route['geometry']['coordinates']
with open(os.path.join(out, 'route.json'), 'w', encoding='utf8') as file:
    json.dump({
        'distance': route['distance'],
        'duration': route['duration'],
        'points': points,
    }, file)
print('route', round(route['distance']), 'm,', len(points), 'points')

xs, ys = zip(*(pixel(lon, lat) for lon, lat in points))
cx, cy = (min(xs) + max(xs)) / 2, (min(ys) + max(ys)) / 2
columns = range(int((cx - VIEW[0] / 2) // 256), int((cx + VIEW[0] / 2) // 256) + 1)
rows = range(int((cy - VIEW[1] / 2) // 256), int((cy + VIEW[1] / 2) // 256) + 1)
for x in columns:
    for y in rows:
        target = os.path.join(out, 'tiles', str(ZOOM), str(x), f'{y}.png')
        if os.path.exists(target):
            continue
        os.makedirs(os.path.dirname(target), exist_ok=True)
        with open(target, 'wb') as file:
            file.write(get(f'https://tile.openstreetmap.org/{ZOOM}/{x}/{y}.png'))
        time.sleep(0.4)  # a handful of tiles, fetched politely
print('tiles', len(columns) * len(rows), 'at zoom', ZOOM, '->', out)
