import {
  geoapifyAddress,
  GeocodingError,
  isFreshGeocodeCache,
} from "./reverse_geocoding.ts";

function equal(actual: unknown, expected: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(
      `Expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`,
    );
  }
}
const mockFetch = (value: unknown, status = 200): typeof fetch => () =>
  Promise.resolve(Response.json(value, { status }));

async function expectError(
  fetcher: typeof fetch,
  code: string,
  status?: number,
) {
  try {
    await geoapifyAddress(1.8698, 102.94622, "unit-test-key", fetcher);
  } catch (error) {
    if (!(error instanceof GeocodingError)) throw error;
    equal(error.code, code);
    equal(error.upstreamStatus, status);
    if (
      error.message.includes("unit-test-key") ||
      error.message.includes("https://")
    ) {
      throw new Error("Provider credentials leaked through error text");
    }
    return;
  }
  throw new Error("Expected a safe provider error");
}

Deno.test("Geoapify uses HTTPS and exact pin; returns the formatted address", async () => {
  const result = await geoapifyAddress(
    1.8698,
    102.94622,
    "unit-test-key",
    (input, init) => {
      const url = new URL(String(input));
      equal(
        url.origin + url.pathname,
        "https://api.geoapify.com/v1/geocode/reverse",
      );
      equal(url.searchParams.get("lat"), "1.8698");
      equal(url.searchParams.get("lon"), "102.94622");
      equal(url.searchParams.get("apiKey"), "unit-test-key");
      equal(url.searchParams.get("format"), "json");
      if (!init?.signal) throw new Error("Request timeout missing");
      return Promise.resolve(
        Response.json({ results: [{ formatted: "  Jalan Test, Johor  " }] }),
      );
    },
  );
  equal(result, "Jalan Test, Johor");
});

Deno.test("a genuine empty result returns no mapped address", async () => {
  equal(await geoapifyAddress(0, 0, "test", mockFetch({ results: [] })), null);
});

for (const status of [401, 403, 404, 429, 500]) {
  Deno.test(`provider HTTP ${status} is an error, never a cached no-address result`, async () => {
    await expectError(
      mockFetch({ message: "Provider diagnostic" }, status),
      "upstream_http",
      status,
    );
  });
}

Deno.test("malformed success responses are rejected", async () => {
  for (
    const body of [null, {}, { results: null }, { results: [{}] }, {
      results: [{ formatted: "" }],
    }]
  ) {
    await expectError(mockFetch(body), "invalid_response");
  }
});

Deno.test("network errors and timeouts do not leak a URL containing the API key", async () => {
  await expectError(
    () =>
      Promise.reject(
        new Error("https://api.geoapify.com/?apiKey=unit-test-key"),
      ),
    "upstream_failure",
  );
  await expectError(
    () => Promise.reject(new DOMException("Timeout", "TimeoutError")),
    "upstream_timeout",
  );
});

Deno.test("missing key or invalid coordinates never sends a request", async () => {
  let calls = 0;
  const fetcher: typeof fetch = () => {
    calls++;
    return Promise.resolve(Response.json({ results: [] }));
  };
  for (
    const [lat, lon, key, code] of [[0, 0, "", "not_configured"], [
      91,
      0,
      "test",
      "invalid_coordinates",
    ], [0, NaN, "test", "invalid_coordinates"]] as const
  ) {
    try {
      await geoapifyAddress(lat, lon, key, fetcher);
      throw new Error("Expected validation error");
    } catch (error) {
      if (!(error instanceof GeocodingError)) throw error;
      equal(error.code, code);
    }
  }
  equal(calls, 0);
});

Deno.test("address fits the existing 255-character schema", async () => {
  equal(
    (await geoapifyAddress(
      0,
      0,
      "test",
      mockFetch({ results: [{ formatted: "A".repeat(300) }] }),
    ))?.length,
    255,
  );
});

Deno.test("positive cache lasts 30 days, empty cache only 5 minutes", () => {
  const now = Date.parse("2026-10-25T04:00:00Z");
  const cache = (address: string | null, age: number) => ({
    address,
    updated_at: new Date(now - age).toISOString(),
  });
  equal(isFreshGeocodeCache(cache("Jalan Test", 29 * 86400000), now), true);
  equal(isFreshGeocodeCache(cache("Jalan Test", 30 * 86400000), now), false);
  equal(isFreshGeocodeCache(cache(null, 4 * 60000), now), true);
  equal(isFreshGeocodeCache(cache(null, 5 * 60000), now), false);
  equal(isFreshGeocodeCache(cache("Jalan Test", -1000), now), false);
  equal(
    isFreshGeocodeCache({ address: "Jalan Test", updated_at: "invalid" }, now),
    false,
  );
});
