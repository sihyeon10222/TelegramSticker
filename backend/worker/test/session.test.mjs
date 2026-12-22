import { test } from 'node:test';
import assert from 'node:assert/strict';
import { access, setup } from './support/app.mjs';

const publicMode = { env: { PUBLIC_IMPORT_ENABLED: 'true' } };
const issue = app => app.send('/v1/session', { method: 'POST' });
const packWith = (app, token) => app.send('/v1/packs/TestPack', { headers: { authorization: `Bearer ${token}` } });
async function assertError(response, status, code, retryable = false) {
  assert.equal(response.status, status);
  assert.deepEqual(await response.json(), { error: { code, retryable } });
}

test('an issued session opens a pack', async () => {
  const app = setup(publicMode);
  const response = await issue(app);
  assert.equal(response.status, 200);
  assert.equal(response.headers.get('content-type'), 'application/json');
  assert.equal(response.headers.get('cache-control'), 'no-store');
  const session = await response.json();
  assert.deepEqual(Object.keys(session), ['token', 'expiresAt']);
  assert.match(session.token, /^sb1\.[0-9]{10}\.[0-9a-f-]{36}\.[0-9a-f]{64}$/);
  assert.equal(Number(session.token.split('.')[1]), session.expiresAt);
  assert.ok(Math.abs(session.expiresAt - Date.now() / 1000 - 3600) <= 2);
  assert.equal((await packWith(app, session.token)).status, 200);
});

test('tampered sessions and sessions signed with a replaced key are refused', async () => {
  const app = setup(publicMode);
  const { token } = await (await issue(app)).json();
  const [version, expiry, id, signature] = token.split('.');
  const flipped = (signature[0] === '0' ? '1' : '0') + signature.slice(1);
  for (const forged of [[version, expiry, id, flipped], [version, Number(expiry) + 1, id, signature],
    [version, expiry, crypto.randomUUID(), signature], [version, expiry, id]]) {
    await assertError(await packWith(app, forged.join('.')), 401, 'unauthorized');
  }
  app.env.ACCESS_KEY = 'replaced-test-access-key-long-enough';
  await assertError(await packWith(app, token), 401, 'unauthorized');
  assert.equal(app.calls.length, 0);
});

test('a session stops working when its hour is over', async t => {
  const app = setup(publicMode);
  let now = Date.now();
  t.mock.method(Date, 'now', () => now);
  const { token } = await (await issue(app)).json();
  now += 3599_000;
  assert.equal((await packWith(app, token)).status, 200);
  now += 1000;
  await assertError(await packWith(app, token), 401, 'unauthorized');
});

test('turning public import off refuses new and existing sessions but not the access key', async () => {
  const app = setup(publicMode);
  const { token } = await (await issue(app)).json();
  for (const value of ['false', undefined]) {
    app.env.PUBLIC_IMPORT_ENABLED = value;
    await assertError(await issue(app), 400, 'invalid_request');
    await assertError(await packWith(app, token), 401, 'unauthorized');
    assert.equal((await packWith(app, access)).status, 200);
  }
});

test('session requests are rate limited and accept only a plain POST', async () => {
  const app = setup(publicMode);
  await assertError(await app.send('/v1/session'), 400, 'invalid_request');
  await assertError(await app.send('/v1/session?x=1', { method: 'POST' }), 400, 'invalid_request');
  const limited = await issue(setup({ ...publicMode, allowed: false }));
  assert.equal(limited.headers.get('retry-after'), '60');
  await assertError(limited, 429, 'rate_limited', true);
});

test('a session issued by a slightly faster clock is accepted, a longer one is not', async () => {
  const { issueSession, validSession } = await import('../src/features/sessions/session.ts');
  const now = Date.now;
  const issuedAhead = async (seconds) => {
    Date.now = () => now() + seconds * 1000;
    try { return await issueSession(access); } finally { Date.now = now; }
  };
  const check = async ({ token: value }) => validSession(new Request('https://service.example/', { headers: { authorization: `Bearer ${value}` } }), access);
  assert.equal(await check(await issuedAhead(2)), true);
  assert.equal(await check(await issuedAhead(300)), false);
});
