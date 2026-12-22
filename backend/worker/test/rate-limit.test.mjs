import { test } from 'node:test';
import assert from 'node:assert/strict';
import { access, assetPath, pack, setup } from './support/app.mjs';

const unknownAsset = digit => `/v1/packs/TestPack/assets/${digit.repeat(64)}?variant=original`;
const denied = { limit: async () => ({ success: false }) };
function clock(t) {
  let now = Date.now();
  t.mock.method(Date, 'now', () => now);
  return { advance(seconds) { now += seconds * 1000; } };
}
async function assertUnavailable(response) {
  assert.equal(response.status, 404);
  assert.deepEqual(await response.json(), { error: { code: 'asset_unavailable', retryable: false } });
}
async function assertLimited(response) {
  assert.equal(response.status, 429);
  assert.equal(response.headers.get('retry-after'), '60');
  assert.deepEqual(await response.json(), { error: { code: 'rate_limited', retryable: true } });
}

test('repeated unknown ids re-check the pack at most once a minute', async t => {
  const time = clock(t), app = setup();
  for (const digit of ['0', '1', '2']) await assertUnavailable(await app.get(unknownAsset(digit)));
  assert.equal(app.metadataCalls(), 1);
  time.advance(60);
  await assertUnavailable(await app.get(unknownAsset('3')));
  assert.equal(app.metadataCalls(), 1);
  time.advance(1);
  for (const digit of ['4', '5', '6']) await assertUnavailable(await app.get(unknownAsset(digit)));
  assert.equal(app.metadataCalls(), 2);
});

test('a sticker added after the pack was cached is found once the copy is a minute old', async t => {
  const added = { file_id: 'added-file', file_unique_id: 'added-stable', width: 512, height: 512, is_animated: false, is_video: false };
  const options = { pack }, time = clock(t), app = setup(options);
  await app.get();
  options.pack = { ...pack, stickers: [...pack.stickers, added] };
  const { stickers } = await (await setup(options).get()).json();
  time.advance(61);
  assert.equal((await app.get(`/v1/packs/TestPack/assets/${stickers[1].id}?variant=original`)).status, 200);
  assert.equal(app.metadataCalls(), 2);
});

test('without a cache an unknown id costs one metadata call', async () => {
  const app = setup({ cache: false });
  await assertUnavailable(await app.get(unknownAsset('0')));
  assert.equal(app.metadataCalls(), 1);
});

test('every metadata call passes the metadata limit and cached answers do not', async t => {
  const time = clock(t), app = setup();
  const counted = () => app.limited.filter(entry => entry.binding === 'METADATA_LIMIT').length;
  const path = await assetPath(app);
  assert.equal(counted(), 1);
  await app.get(); await app.get(path); await app.get(path);
  assert.equal(counted(), 1);
  await app.get('/v1/packs/TestPack?refresh=1');
  assert.equal(counted(), 2);
  time.advance(61);
  await app.get(unknownAsset('0'));
  assert.equal(counted(), 3);
  assert.equal(app.metadataCalls(), 3);
});

test('the metadata limit answers like the other limits and leaves cached files available', async () => {
  const app = setup(), path = await assetPath(app);
  await app.get(path);
  app.env.METADATA_LIMIT = denied;
  const before = app.calls.length;
  await assertLimited(await app.get('/v1/packs/OtherPack'));
  await assertLimited(await app.get(unknownAsset('0').replace('TestPack', 'OtherPack')));
  await assertLimited(await app.get('/v1/packs/TestPack?refresh=1'));
  assert.equal(app.calls.length, before);
  assert.equal((await app.get(path)).status, 200);
});

test('a configuration without the metadata limit still works', async () => {
  const app = setup({ env: { METADATA_LIMIT: undefined } });
  assert.equal((await app.get(await assetPath(app))).status, 200);
});

test('addresses in one IPv6 /64 share a key and other addresses stay apart', async () => {
  const { clientKey } = await import('../src/platform/client-key.ts');
  const key = address => clientKey(new Request('https://service.example/', { headers: { 'cf-connecting-ip': address } }));
  for (const [address, expected] of [
    ['2001:db8:1:2:aaaa:bbbb:cccc:dddd', '2001:db8:1:2::/64'],
    ['2001:0DB8:0001:0002::1', '2001:db8:1:2::/64'],
    ['2001:db8:1:3::1', '2001:db8:1:3::/64'],
    ['2001:db8::1', '2001:db8:0:0::/64'],
    ['2001:db8:0:0:1:0:0:1', '2001:db8:0:0::/64'],
    ['2001:db8:0:1::1', '2001:db8:0:1::/64'],
    ['2001:db8:1:2::', '2001:db8:1:2::/64'],
    ['::1', '0:0:0:0::/64'],
    ['192.0.2.1', '192.0.2.1'],
    ['::ffff:192.0.2.1', '192.0.2.1'],
    ['::FFFF:c000:0202', '192.0.2.2'],
    ['not:an:address', 'not:an:address']
  ]) assert.equal(key(address), expected, address);
  assert.equal(clientKey(new Request('https://service.example/')), 'local');
});

test('every limited route counts by the same client key', async () => {
  const app = setup({ env: { PUBLIC_IMPORT_ENABLED: 'true', GALLERY_CATALOG: { get: async () => '' } } });
  const headers = { authorization: `Bearer ${access}`, 'cf-connecting-ip': '2001:db8:1:2::abcd' };
  await app.send('/v1/session', { method: 'POST', headers });
  await app.send('/v1/gallery', { headers });
  await app.send('/v1/packs/TestPack', { headers });
  await app.send(unknownAsset('0'), { headers });
  assert.deepEqual(app.limited.map(entry => entry.binding),
    ['PACK_LIMIT', 'PACK_LIMIT', 'PACK_LIMIT', 'METADATA_LIMIT', 'ASSET_LIMIT']);
  assert.deepEqual(new Set(app.limited.map(entry => entry.key)), new Set(['2001:db8:1:2::/64']));
});
