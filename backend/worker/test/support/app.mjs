import { createHandler } from '../../src/index.ts';

export const token = '123456:SERVER_ONLY_TEST_TOKEN';
export const access = 'private-test-access-key-long-enough';
export const png = new Uint8Array([137,80,78,71,13,10,26,10,0]); // Proxy sniffs; iOS validates the full decoder payload.
export const baseSticker = { file_id: 'telegram-download-id', file_unique_id: 'stable-id',
  width: 512, height: 512, is_animated: false, is_video: false, emoji: '🙂', file_size: png.length };
export const pack = { name: 'TestPack', title: 'Test pack', sticker_type: 'regular', stickers: [baseSticker] };

export function setup(options = {}) {
  const calls = [], pending = [], stored = new Map(), limited = [];
  const limiter = binding => ({ async limit({ key }) {
    limited.push({ binding, key });
    return { success: options.allowed !== false };
  } });
  const env = { BOT_TOKEN: token, ACCESS_KEY: access, PACK_LIMIT: limiter('PACK_LIMIT'),
    ASSET_LIMIT: limiter('ASSET_LIMIT'), METADATA_LIMIT: limiter('METADATA_LIMIT'), ...options.env };
  const context = { waitUntil(p) { pending.push(p); } };
  const cache = { async match(key) { return stored.get(key.url)?.clone(); },
    // Like the Cache API, store only a body that arrived completely.
    async put(key, value) { const body = await value.arrayBuffer(); stored.set(key.url, new Response(body, value)); } };
  const handler = createHandler({
    cache: options.cache === false ? undefined : cache,
    fetch: async (url, init) => {
      calls.push({ url: String(url), init });
      if (options.fetch) return options.fetch(String(url), init);
      if (String(url).endsWith('/getStickerSet')) return Response.json({ ok: true, result: options.pack ?? pack });
      if (String(url).endsWith('/getFile')) return Response.json({ ok: true, result: { file_path: options.path ?? 'stickers/file_0.png' } });
      return new Response(options.bytes ?? png, { headers: options.headers ?? {} });
    }
  });
  async function send(path, init) {
    const response = await handler(new Request(`https://service.example${path}`, init), env, context);
    await Promise.all(pending);
    return response;
  }
  return { calls, env, limited, pending, send,
    get(path = '/v1/packs/TestPack', authorized = true, method = 'GET') {
      return send(path, { method,
        headers: authorized ? { authorization: `Bearer ${access}`, 'cf-connecting-ip': '192.0.2.1' } : {} });
    },
    metadataCalls: () => calls.filter(call => call.url.endsWith('/getStickerSet')).length };
}
export async function assetPath(app, variant = 'original') {
  const meta = await (await app.get()).json();
  return `/v1/packs/testpack/assets/${meta.stickers[0].id}?variant=${variant}`;
}
