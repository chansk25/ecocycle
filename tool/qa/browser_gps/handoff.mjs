import { coordinate } from './route.mjs';

// A navigation-only projection; never an account, credential or disposal payload.
export function handoffRequest(value) {
  if (!value || value.version !== 1 || !value.bin || typeof value.bin !== 'object') {
    throw new Error('Open Mock GPS demo from the selected Smart Bin in EcoCycle.');
  }
  const text = (key, max, required = true) => {
    const input = value.bin[key];
    if (typeof input !== 'string' || input.length > max || (required && !input.trim())) throw new Error('Invalid Smart Bin ' + key + '.');
    return input;
  };
  const end = coordinate([value.bin.latitude, value.bin.longitude]);
  return { start: coordinate(value.start), end, bin: {
    id: text('id', 200), binCode: text('binCode', 200),
    locationName: text('locationName', 500), address: text('address', 2000, false),
    latitude: end[0], longitude: end[1],
  } };
}

export function navigationUrl(destination, bin) {
  const query = new URLSearchParams({gps:'browser',legacy:'1',autoStart:'1',lat:String(destination[0]),lon:String(destination[1])});
  if (bin) for (const key of ['id','binCode','locationName','address']) query.set(key, bin[key]);
  return '/app/?' + query;
}
