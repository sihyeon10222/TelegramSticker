import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { setup } from './support/app.mjs';

const sha256 = text => createHash('sha256').update(text).digest('hex');
function galleryApp(catalog) {
  const reads = [];
  const app = setup({ env: { GALLERY_CATALOG: { async get(...args) { reads.push(args); return catalog; } } } });
  return { ...app, reads };
}
async function assertError(response, status, code) {
  assert.equal(response.status, status);
  assert.deepEqual(await response.json(), { error: { code, retryable: false } });
}

test('the gallery keeps the catalog order and lists each pack once', async () => {
  const app = galleryApp(['https://t.me/addstickers/Zebra', '', '  https://telegram.me/addstickers/apple_1/  ',
    'https://t.me/addstickers/ZEBRA'].join('\r\n'));
  const response = await app.get('/v1/gallery');
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { schemaVersion: 1, revision: sha256('zebra\napple_1'), packs: [
    { name: 'zebra', link: 'https://t.me/addstickers/zebra' },
    { name: 'apple_1', link: 'https://t.me/addstickers/apple_1' }
  ] });
  assert.deepEqual(app.reads, [['recommended-packs', { cacheTtl: 60 }]]);
  assert.equal(app.calls.length, 0);
});

test('an empty catalog hides every pack', async () => {
  const response = await galleryApp('').get('/v1/gallery');
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { schemaVersion: 1, revision: sha256(''), packs: [] });
});

test('one malformed line rejects the whole catalog', async () => {
  for (const line of ['not a link', 'http://t.me/addstickers/pack', 'https://t.me.example/addstickers/pack',
    'https://t.me/addstickers/pack?x=1', 'https://t.me/addemoji/pack', 'https://t.me/addstickers/' + 'a'.repeat(65)]) {
    const app = galleryApp(`https://t.me/addstickers/valid\n${line}`);
    await assertError(await app.get('/v1/gallery'), 503, 'gallery_catalog_invalid');
  }
});

test('a missing key or binding is a configuration error', async () => {
  await assertError(await galleryApp(null).get('/v1/gallery'), 503, 'gallery_not_configured');
  await assertError(await setup().get('/v1/gallery'), 503, 'gallery_not_configured');
});

test('the gallery needs authentication, takes no query and shares the pack limit', async () => {
  const app = galleryApp('');
  await assertError(await app.get('/v1/gallery', false), 401, 'unauthorized');
  await assertError(await app.get('/v1/gallery?x=1'), 400, 'invalid_request');
  assert.deepEqual(app.limited, []);
  await app.get('/v1/gallery');
  assert.deepEqual(app.limited, [{ binding: 'PACK_LIMIT', key: '192.0.2.1' }]);
});
