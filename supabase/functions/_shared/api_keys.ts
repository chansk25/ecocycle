function defaultKey(name: string): string | undefined {
  const value = Deno.env.get(name);
  if (!value) return undefined;
  try {
    const keys = JSON.parse(value) as Record<string, unknown>;
    return typeof keys.default === 'string' ? keys.default : undefined;
  } catch {
    return undefined;
  }
}

export function publishableKey(): string | undefined {
  return defaultKey('SUPABASE_PUBLISHABLE_KEYS') ??
    Deno.env.get('SUPABASE_ANON_KEY');
}

export function secretKey(): string | undefined {
  return defaultKey('SUPABASE_SECRET_KEYS') ??
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
}
