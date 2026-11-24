// Geometry only. Locations are supplied to Chromium, never directly to Flutter.
const rad = value => value * Math.PI / 180;
const wrap = value => ((value + 540) % 360) - 180;
export function coordinate(point) {
  if (!Array.isArray(point) || point.length !== 2 ||
      !point.every(Number.isFinite) || Math.abs(point[0]) > 90 || Math.abs(point[1]) > 180) {
    throw new Error('Enter valid latitude (−90 to 90) and longitude (−180 to 180).');
  }
  return [...point];
}
export function distance(a, b) {
  const p = Math.sin(rad(b[0] - a[0]) / 2) ** 2 +
    Math.cos(rad(a[0])) * Math.cos(rad(b[0])) * Math.sin(rad(wrap(b[1] - a[1])) / 2) ** 2;
  return 6371000 * 2 * Math.asin(Math.sqrt(Math.min(1, p)));
}
export class RouteTrack {
  constructor(points) {
    if (!Array.isArray(points) || points.length < 2 || points.length > 100000) {
      throw new Error('The road route must have at least two points.');
    }
    this.points = points.map(coordinate);
    this.lengths = [0];
    for (let i = 1; i < points.length; i++) {
      this.lengths.push(this.lengths.at(-1) + distance(this.points[i - 1], this.points[i]));
    }
    this.total = this.lengths.at(-1);
    if (this.total < 1) throw new Error('Choose a route at least one metre long.');
  }
  at(metres) {
    if (!Number.isFinite(metres)) throw new Error('Invalid route distance.');
    metres = Math.max(0, Math.min(this.total, metres));
    if (metres === this.total) return [...this.points.at(-1)];
    let low = 1, high = this.lengths.length - 1;
    while (low < high) {
      const middle = (low + high) >> 1;
      if (this.lengths[middle] <= metres) low = middle + 1;
      else high = middle;
    }
    const a = this.points[low - 1], b = this.points[low];
    const span = this.lengths[low] - this.lengths[low - 1];
    const fraction = span ? (metres - this.lengths[low - 1]) / span : 0;
    return [a[0] + (b[0] - a[0]) * fraction, wrap(a[1] + wrap(b[1] - a[1]) * fraction)];
  }
}
export class Journey {
  constructor(track) {
    this.track = track;
    this.metres = 0;
    this.playing = false;
    this.speedKmh = 30;
    this.multiplier = 1;
  }
  get point() { return this.track.at(this.metres); }
  get finished() { return this.metres >= this.track.total; }
  advance(seconds) {
    if (!Number.isFinite(seconds) || seconds < 0) throw new Error('Invalid elapsed time.');
    if (this.playing) this.metres = Math.min(this.track.total,
      this.metres + this.speedKmh / 3.6 * this.multiplier * seconds);
    if (this.finished) this.playing = false;
  }
  configure(speedKmh, multiplier) {
    if (!Number.isFinite(speedKmh) || speedKmh < 1 || speedKmh > 120 ||
        ![1, 5, 10, 20].includes(multiplier)) throw new Error('Choose 1–120 km/h and a listed playback speed.');
    this.speedKmh = speedKmh;
    this.multiplier = multiplier;
  }
  restart() { this.metres = 0; this.playing = false; }
}
export async function roadTrack(start, end, fetcher = fetch, { allowDistantDestination = false } = {}) {
  coordinate(start); coordinate(end);
  const response = await fetcher('https://router.project-osrm.org/route/v1/driving/' +
    `${start[1]},${start[0]};${end[1]},${end[0]}?overview=full&geometries=geojson&steps=false`,
    { signal: AbortSignal.timeout(15000) });
  if (!response.ok) throw new Error('Road routing is unavailable. Check your internet connection and retry.');
  const data = await response.json();
  const route = data.routes?.[0];
  if (data.code !== 'Ok' || route?.geometry?.type !== 'LineString' ||
      !Array.isArray(route.geometry.coordinates)) throw new Error('No driving route was found. Choose different points.');
  const track = new RouteTrack(route.geometry.coordinates.map(p => [p[1], p[0]]));
  // Do not silently demo a route snapped to a distant road or another island.
  if (distance(start, track.points[0]) > 100 || (!allowDistantDestination && distance(end, track.points.at(-1)) > 100)) {
    throw new Error('A selected point is over 100 m from the routed road. Choose a closer road entrance.');
  }
  return track;
}
