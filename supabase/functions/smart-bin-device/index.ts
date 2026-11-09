import { secretKey } from '../_shared/api_keys.ts';
import { deviceRpc, handleSmartBinDevice } from '../_shared/smart_bin_device.ts';

// This function uses per-device credentials, not a customer Supabase JWT.
// Only its gateway JWT check is disabled in config.toml. Every operation still
// authenticates the device in SQL. Never provision devices from this endpoint.
Deno.serve((request) => {
  const url = Deno.env.get('SUPABASE_URL');
  const key = secretKey();
  if (!url || !key) return new Response(JSON.stringify({ ok: false, code: 'not_configured' }), {
    status: 503, headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
  });
  return handleSmartBinDevice(request, deviceRpc(url, key));
});
