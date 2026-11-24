import { handoffRequest } from './handoff.mjs';

// Deliberately accepts only a bin navigation projection. A link cannot select
// executable paths, browser profiles, ports, commands, or arbitrary websites.
export function parseDemoLink(value) {
  if (typeof value !== 'string' || value.length > 12000) throw new Error('Invalid Mock GPS link.');
  let url;
  try { url = new URL(value); } catch { throw new Error('Invalid Mock GPS link.'); }
  if (url.protocol !== 'ecocycle-mock-gps:' || url.hostname !== 'demo' ||
      !['','/'].includes(url.pathname) || url.username || url.password || url.port || url.hash ||
      [...url.searchParams.keys()].length !== 1 || !url.searchParams.has('data')) {
    throw new Error('Use the Mock GPS demo button in EcoCycle.');
  }
  const encoded = url.searchParams.get('data');
  if (!/^[A-Za-z0-9_-]+$/.test(encoded)) throw new Error('Invalid Mock GPS link data.');
  const bytes = Buffer.from(encoded, 'base64url');
  if (bytes.length > 8192 || bytes.toString('base64url') !== encoded) throw new Error('Invalid Mock GPS link data.');
  let data;
  try { data = JSON.parse(new TextDecoder('utf-8', {fatal:true}).decode(bytes)); }
  catch { throw new Error('Invalid Mock GPS link data.'); }
  const parsed = handoffRequest(data);
  return {version:1, start:parsed.start, bin:parsed.bin};
}
