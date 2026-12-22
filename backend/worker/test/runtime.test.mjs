import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile, readdir } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';
import { Miniflare, convertV4MiniflareOptions } from 'miniflare';

const access = 'local-runtime-test-access-key';
const token = '123456:LOCAL_RUNTIME_TEST_TOKEN';
const limit = (id, count) => ({ namespace_id: id, simple: { limit: count, period: 60 } });

async function startWorker({ metadataLimit, outboundService }) {
  const sourceRoot = new URL('../src/', import.meta.url);
  const entries = await readdir(sourceRoot, { recursive: true });
  const paths = entries.filter(path => path.endsWith('.ts')).sort((a, b) =>
    a === 'index.ts' ? -1 : b === 'index.ts' ? 1 : a.localeCompare(b));
  const modules = await Promise.all(paths.map(async path => ({
    type: 'ESModule', path: fileURLToPath(new URL(path, sourceRoot)),
    contents: stripTypeScriptTypes(await readFile(new URL(path, sourceRoot), 'utf8'))
  })));
  // All outbound I/O is intercepted. No real token, Telegram connection, or deployment.
  return new Miniflare(convertV4MiniflareOptions({
    modules, modulesRoot: fileURLToPath(sourceRoot), compatibilityDate: '2026-10-13', outboundService,
    bindings: { BOT_TOKEN: token, ACCESS_KEY: access, PUBLIC_IMPORT_ENABLED: 'true' },
    ratelimits: { PACK_LIMIT: limit('1', 100), ASSET_LIMIT: limit('2', 100), METADATA_LIMIT: limit('3', metadataLimit) }
  }));
}
const packResponse = name => Response.json({ ok: true, result: { name, title: 'Runtime fixture', sticker_type: 'regular', stickers: [{
  file_id: 'runtime-file', file_unique_id: 'runtime-stable', width: 512, height: 512,
  is_animated: false, is_video: false
}] } });

test('production entry point runs in workerd and never follows Telegram redirects', async () => {
  const png = new Uint8Array([137,80,78,71,13,10,26,10,0]);
  const calls = [];
  let redirectFiles = false;
  const worker = await startWorker({
    metadataLimit: 100,
    outboundService: async request => {
      const url = new URL(request.url);
      calls.push(url);
      assert.equal(url.origin, 'https://api.telegram.org');
      if (url.pathname.endsWith('getStickerSet')) {
        const { name } = await request.json();
        if (name === 'redirect_pack') return new Response(null, { status: 302, headers: { location: 'https://other.invalid' } });
        return packResponse(name);
      }
      if (url.pathname.endsWith('getFile')) return Response.json({ ok: true, result: { file_path: 'stickers/fixture.png' } });
      if (redirectFiles) return new Response(null, { status: 307, headers: { location: 'https://other.invalid' } });
      return new Response(png);
    }
  });
  const get = path => worker.dispatchFetch(`https://worker.invalid${path}`, { headers: { authorization: `Bearer ${access}` } });
  try {
    const response = await get('/v1/packs/runtime_pack');
    assert.equal(response.status, 200);
    const pack = await response.json();
    assert.equal(pack.name, 'runtime_pack');
    const asset = `/v1/packs/runtime_pack/assets/${pack.stickers[0].id}`;
    const original = await get(asset + '?variant=original');
    assert.equal(original.status, 200);
    assert.deepEqual(new Uint8Array(await original.arrayBuffer()), png);
    const before = calls.length;
    const redirect = await get('/v1/packs/redirect_pack');
    assert.equal(redirect.status, 502);
    assert.equal((await redirect.json()).error.code, 'upstream_redirect');
    assert.equal(calls.length, before + 1);
    redirectFiles = true;
    const thumbnail = await get(asset + '?variant=thumbnail');
    assert.equal(thumbnail.status, 502);
    assert.equal((await thumbnail.json()).error.code, 'upstream_redirect');
    assert.ok(calls.every(url => url.origin === 'https://api.telegram.org'));
  } finally { await worker.dispose(); }
});

test('in workerd a session works and one IPv6 /64 shares the metadata limit', async () => {
  let metadataCalls = 0;
  const worker = await startWorker({ metadataLimit: 2, outboundService: async request => {
    metadataCalls++;
    return packResponse((await request.json()).name);
  } });
  try {
    const issued = await worker.dispatchFetch('https://worker.invalid/v1/session', { method: 'POST' });
    const session = await issued.json();
    const unknownAsset = (index, address) => worker.dispatchFetch(
      `https://worker.invalid/v1/packs/pack_${index}/assets/${'0'.repeat(64)}?variant=original`,
      { headers: { authorization: `Bearer ${session.token}`, 'cf-connecting-ip': address } });
    const statuses = [];
    // Five attempts exceed the limit even if they straddle two one-minute windows.
    for (let index = 0; index < 5; index++) statuses.push((await unknownAsset(index, `2001:db8:1:2::${index}`)).status);
    assert.equal(statuses[0], 404);
    assert.ok(statuses.includes(429));
    assert.equal(metadataCalls, statuses.filter(status => status === 404).length);
    assert.equal((await unknownAsset(9, '2001:db8:1:3::1')).status, 404);
  } finally { await worker.dispose(); }
});
