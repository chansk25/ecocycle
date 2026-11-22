/** Admin location search. Provider credentials and raw upstream errors stay server-side. */
export type BinLocationMatch = {
  latitude: number; longitude: number; label: string; address: string;
};

export function activeBinLocationAdmin(profile: {role?: unknown; status?: unknown; deleted_at?: unknown}|null|undefined): boolean {
  return profile?.role === "admin" && profile.status === "active" && profile.deleted_at === null;
}

export class LocationSearchError extends Error {
  code: string;
  status: number;
  constructor(code: string, status = 503) {
    super("Location search is unavailable.");
    this.code = code;
    this.status = status;
  }
}

export function locationQuery(value: unknown): string {
  if (typeof value !== "string") throw new LocationSearchError("invalid_query", 400);
  const query = value.trim().replace(/\s+/g, " ");
  if (query.length < 3 || query.length > 200) throw new LocationSearchError("invalid_query", 400);
  return query;
}

export async function geoapifyLocationSearch(
  query: string, apiKey: string, fetcher: typeof fetch = fetch,
): Promise<BinLocationMatch[]> {
  const text = locationQuery(query);
  if (!apiKey.trim()) throw new LocationSearchError("not_configured");
  const endpoint = new URL("https://api.geoapify.com/v1/geocode/search");
  endpoint.search = new URLSearchParams({
    text, bias: "countrycode:my", format: "json", lang: "en", limit: "5", apiKey: apiKey.trim(),
  }).toString();
  try {
    const response = await fetcher(endpoint, {headers:{Accept:"application/json"},signal:AbortSignal.timeout(8000)});
    if (!response.ok) throw new LocationSearchError("upstream_http",response.status === 429 ? 429 : 503);
    const data = await response.json();
    if (!data || !Array.isArray(data.results)) throw new LocationSearchError("invalid_response");
    const matches: BinLocationMatch[] = [];
    for (const row of data.results.slice(0,5)) {
      if (!row || typeof row.lat !== "number" || typeof row.lon !== "number" ||
          !Number.isFinite(row.lat) || !Number.isFinite(row.lon) ||
          row.lat < -90 || row.lat > 90 || row.lon < -180 || row.lon > 180 ||
          typeof row.formatted !== "string" || !row.formatted.trim()) {
        throw new LocationSearchError("invalid_response");
      }
      const address = row.formatted.trim().slice(0,255);
      const name = typeof row.name === "string" && row.name.trim() ? row.name : row.address_line1;
      const label = typeof name === "string" && name.trim() ? name.trim().slice(0,255) : address;
      if (!matches.some(m=>m.latitude===row.lat && m.longitude===row.lon && m.address===address)) {
        matches.push({latitude:row.lat,longitude:row.lon,label,address});
      }
    }
    return matches;
  } catch (error) {
    if (error instanceof LocationSearchError) throw error;
    throw new LocationSearchError("upstream_failure");
  }
}

export const searchCors = {
  "Access-Control-Allow-Origin":"*",
  "Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods":"POST, OPTIONS",
};

type SearchDependencies = {
  authorize(token: string): Promise<"admin"|"other"|"invalid">;
  claimSlot(): Promise<boolean>;
  search(query: string): Promise<BinLocationMatch[]>;
};

export async function handleBinLocationSearch(request: Request, deps: SearchDependencies): Promise<Response> {
  const json = (data: unknown,status=200) => Response.json(data,{status,headers:{...searchCors,...(status===429?{"Retry-After":"2"}:{})}});
  if (request.method === "OPTIONS") return new Response(null,{headers:searchCors});
  if (request.method !== "POST") return json({error:"POST required."},405);
  const token = request.headers.get("Authorization")?.match(/^Bearer\s+(\S+)$/i)?.[1];
  if (!token) return json({error:"Sign in required."},401);
  try {
    const actor = await deps.authorize(token);
    if (actor === "invalid") return json({error:"Sign in again."},401);
    if (actor !== "admin") return json({error:"Active admin required."},403);
    let body;
    try {
      const text = await request.text();
      if (text.length > 2048) return json({error:"Search text is too long."},400);
      body = JSON.parse(text);
    } catch { return json({error:"Enter a location or address."},400); }
    const query = locationQuery(body?.query);
    if (!await deps.claimSlot()) return json({error:"Please retry shortly."},429);
    return json({results:await deps.search(query)});
  } catch (error) {
    const status = error instanceof LocationSearchError ? error.status : 503;
    return json({error:status===400?"Enter a location or address using 3–200 characters.":"Location search is unavailable."},status);
  }
}
