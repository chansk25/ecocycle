/** Server-side Geoapify adapter. Never expose request URLs or provider keys. */
export class GeocodingError extends Error {
  constructor(readonly code: string, readonly upstreamStatus?: number) {
    super("Address lookup unavailable.");
    this.name = "GeocodingError";
  }
}

export function isFreshGeocodeCache(
  cached: { address: string | null; updated_at: string },
  now = Date.now(),
): boolean {
  // A temporary absence of map data must not hide new addresses for a month.
  const ttl = cached.address === null ? 5 * 60000 : 30 * 86400000;
  const age = now - Date.parse(cached.updated_at);
  return Number.isFinite(age) && age >= 0 && age < ttl;
}

export async function geoapifyAddress(
  lat: number,
  lon: number,
  apiKey: string,
  fetcher: typeof fetch = fetch,
): Promise<string | null> {
  if (!apiKey.trim()) throw new GeocodingError("not_configured");
  if (
    !Number.isFinite(lat) || lat < -90 || lat > 90 ||
    !Number.isFinite(lon) || lon < -180 || lon > 180
  ) {
    throw new GeocodingError("invalid_coordinates");
  }
  const endpoint = new URL("https://api.geoapify.com/v1/geocode/reverse");
  endpoint.search = new URLSearchParams({
    lat: String(lat),
    lon: String(lon),
    format: "json",
    lang: "en",
    limit: "1",
    apiKey: apiKey.trim(),
  }).toString();
  try {
    const response = await fetcher(endpoint, {
      headers: { Accept: "application/json" },
      signal: AbortSignal.timeout(8000),
    });
    if (!response.ok) {
      throw new GeocodingError("upstream_http", response.status);
    }
    const data = await response.json();
    if (!data || !Array.isArray(data.results)) {
      throw new GeocodingError("invalid_response");
    }
    if (data.results.length === 0) return null;
    const address = data.results[0]?.formatted;
    if (typeof address !== "string" || !address.trim()) {
      throw new GeocodingError("invalid_response");
    }
    return address.trim().slice(0, 255);
  } catch (error) {
    if (error instanceof GeocodingError) throw error;
    const timedOut = error instanceof Error &&
      (error.name === "TimeoutError" || error.name === "AbortError");
    throw new GeocodingError(
      timedOut ? "upstream_timeout" : "upstream_failure",
    );
  }
}
