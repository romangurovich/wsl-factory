// Run with: node --test 'test/*.test.mjs'
import { test, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createGateway } from '../gateway/server.mjs';
import { Timeline } from '../gateway/events.mjs';

const SECRET = 'ab'.repeat(32), KEY = 'LEAK-backend-key';
const A = '51101628'.padEnd(32, '0'), B = '9c2e07b4'.padEnd(32, '0');
const DANA = 'dana@example.com';
const dashed = (h) => h.replace(/^(.{8})(.{4})(.{4})(.{4})(.{12})$/, '$1-$2-$3-$4-$5');
let dir, canvas, gateway, base, events, requests, down, logs;

let n = 0;
const ev = (kind, rest) => ({ id: `e${++n}`, timestamp: new Date(1.8e12 + n * 1000).toISOString().slice(0, -1) + '000', kind, ...rest });
const msg = (source, text) => ev('MessageEvent', { source, llm_message: { content: [{ type: 'text', text }] }, extended_content: [{ type: 'text', text: 'LEAK-extended' }], activated_skills: ['LEAK-skill'] });
const listen = (s) => new Promise((r) => s.listen(0, '127.0.0.1', () => r(`http://127.0.0.1:${s.address().port}`)));
const invite = (...lines) => writeFileSync(join(dir, 'invites'), lines.map((l) => `${l}\n`).join(''));

beforeEach(async () => {
  n = 0; requests = []; down = false; logs = [];
  dir = mkdtempSync(join(tmpdir(), 'gateway-'));
  writeFileSync(join(dir, 'env'), `OH_SECRET_KEY=LEAK-oh\nLOCAL_BACKEND_API_KEY=${KEY}\n`);
  writeFileSync(join(dir, 'shares'), `5173 ${A} 5173 http://172.17.0.2:5173\n5174 ${A} 80 -\n9000 ${B} 80 http://172.17.0.3:80\n`);
  invite(`${DANA} ${A} watch`);
  events = {
    [dashed(A)]: [
      ev('SystemPromptEvent', { source: 'agent', system_prompt: { text: 'LEAK-system' } }),
      msg('user', 'Build a landing page'),
      ev('ConversationStateUpdateEvent', { source: 'environment', key: 'full_state', value: { secret: 'LEAK-state' } }),
      ev('ConversationStateUpdateEvent', { source: 'environment', key: 'execution_status', value: 'running' }),
      ev('ACPToolCallEvent', { source: 'agent', tool_call_id: 't1', title: 'cat .env\nLEAK-second-line', status: 'pending', raw_input: { x: 'LEAK-input' } }),
      ev('ACPToolCallEvent', { source: 'agent', tool_call_id: 't1', title: 'cat .env\nLEAK-second-line', status: 'completed', raw_output: 'LEAK-output', content: ['LEAK-content'] }),
      ev('ActionEvent', { source: 'agent', tool_call_id: 't2', tool_name: 'terminal', action: { kind: 'TerminalAction', command: 'npm test' }, thinking_blocks: ['LEAK-thinking'], tool_call: { arguments: 'LEAK-args' } }),
      ev('ObservationEvent', { source: 'environment', tool_call_id: 't2', observation: { is_error: true, content: 'LEAK-observation' } }),
      ev('SomeFutureEvent', { source: 'agent', text: 'LEAK-future' }),
      msg('agent', 'Done: <img src=x onerror=alert(1)>'),
    ],
    [dashed(B)]: [msg('user', 'LEAK-other-conversation')],
  };
  canvas = http.createServer((req, res) => {
    requests.push(`${req.method} ${req.url}`);
    const u = new URL(req.url, 'http://x');
    const [, id, search] = /^\/api\/conversations\/([0-9a-f-]{36})(\/events\/search)?$/.exec(u.pathname) ?? [];
    if (down || req.headers['x-session-api-key'] !== KEY || !events[id]) { res.statusCode = down ? 503 : 404; return res.end('{}'); }
    if (!search) return res.end(JSON.stringify({ title: `Title ${id.slice(0, 4)}`, secret_registry: 'LEAK-registry', agent: 'LEAK-agent' }));
    // Small pages, to exercise paging.
    const since = u.searchParams.get('timestamp__gte') ?? '';
    const all = events[id].filter((e) => e.timestamp >= since), from = Number(u.searchParams.get('page_id') ?? 0);
    res.end(JSON.stringify({ items: all.slice(from, from + 3), next_page_id: from + 3 < all.length ? String(from + 3) : null }));
  });
  const upstream = await listen(canvas);
  const mine = logs; // a previous test's gateway may still be logging as it closes
  gateway = createGateway({
    secret: SECRET, upstream, envFile: join(dir, 'env'), invitesFile: join(dir, 'invites'), sharesFile: join(dir, 'shares'),
    pollMs: 20, checkMs: 20, maxPerGuest: 3, log: (l) => mine.push(l),
  });
  base = await listen(gateway);
});
afterEach(() => {
  for (const s of [gateway, canvas]) { s.close(); s.closeAllConnections(); }
  rmSync(dir, { recursive: true });
});

// fetch() would normalize paths like /../; this sends them exactly as given.
const raw = (path, { login = DANA, method = 'GET', secret = SECRET, headers = {} } = {}) => new Promise((resolve, reject) => {
  const { hostname, port } = new URL(base);
  const req = http.request({ hostname, port, method, path: (secret === null ? '' : `/${secret}`) + path, headers: { ...(login && { 'Tailscale-User-Login': login }), ...headers } }, (res) => {
    let body = ''; res.on('data', (d) => (body += d)); res.on('end', () => resolve({ status: res.statusCode, headers: res.headers, body }));
  });
  req.on('error', reject); req.end();
});

/** Opens a stream; next(type) resolves with the data of the next event of that type. */
async function open(id, login = DANA) {
  const ac = new AbortController();
  const res = await fetch(`${base}/${SECRET}/api/c/${id}`, { headers: { 'Tailscale-User-Login': login }, signal: ac.signal });
  const got = [], s = { status: res.status, text: '', closed: false, close: () => ac.abort() };
  (async () => {
    let buf = '';
    for await (const d of res.body.pipeThrough(new TextDecoderStream())) {
      s.text += d; buf += d;
      for (let i; (i = buf.indexOf('\n\n')) >= 0; buf = buf.slice(i + 2)) {
        const m = /^event: (.*)\ndata: (.*)$/.exec(buf.slice(0, i));
        if (m) got.push([m[1], JSON.parse(m[2])]);
      }
    }
  })().catch(() => {}).finally(() => (s.closed = true));
  s.next = async (type) => {
    for (let t = 0; t < 200; t++) {
      const i = got.findIndex(([k]) => k === type);
      if (i >= 0) return got.splice(i, 1)[0][1];
      await new Promise((r) => setTimeout(r, 10));
    }
    assert.fail(`no "${type}" event`);
  };
  return s;
}
const until = async (f) => { for (let t = 0; t < 200 && !f(); t++) await new Promise((r) => setTimeout(r, 10)); assert.ok(f()); };

test('a guest sees messages and first lines of steps, and nothing marked LEAK', async () => {
  const s = await open(A), snap = await s.next('snapshot');
  assert.equal(snap.title, 'Title 5110');
  assert.equal(snap.status, 'running');
  assert.deepEqual(snap.ports, [5173]);
  assert.deepEqual(snap.items.map((i) => [i.who, i.text, i.state]), [
    ['user', 'Build a landing page', undefined],
    ['step', 'cat .env', 'done'],
    ['step', 'terminal: npm test', 'failed'],
    ['agent', 'Done: <img src=x onerror=alert(1)>', undefined],
  ]);
  assert.doesNotMatch(s.text, /LEAK/);
  const me = await raw('/api/me');
  assert.deepEqual(JSON.parse(me.body), { login: DANA, conversations: [{ id: A, title: 'Title 5110' }] });
});

test('new activity arrives live, once, for every viewer', async () => {
  invite(`${DANA} ${A} watch`, `sam@github ${A} watch`);
  const one = await open(A), two = await open(A, 'sam@github');
  await one.next('snapshot'); await two.next('snapshot');
  events[dashed(A)].push(msg('user', 'Make it blue'), ev('ConversationStateUpdateEvent', { key: 'execution_status', value: 'finished' }));
  for (const s of [one, two]) {
    assert.equal((await s.next('item')).text, 'Make it blue');
    assert.equal(await s.next('status'), 'finished');
  }
  await new Promise((r) => setTimeout(r, 100));
  assert.equal(one.text.match(/Make it blue/g).length, 1);
  const late = await (await open(A)).next('snapshot');
  assert.equal(late.items.at(-1).text, 'Make it blue');
});

test('only invited logins get in, and only to their conversation', async () => {
  for (const login of [null, '', 'eve@example.com', 'dana', 'dana@example.com, eve@example.com', 'xdana@example.com', 'dana@example.com.evil.com']) {
    for (const p of ['/', `/c/${A}`, `/api/c/${A}`, '/api/me', '/watch.js']) assert.equal((await raw(p, { login })).status, 403, `${login} ${p}`);
  }
  assert.equal((await raw(`/c/${A}`, { login: 'Dana@Example.com' })).status, 200);
  const other = await raw(`/api/c/${B}`), missing = await raw(`/api/c/${'f'.repeat(32)}`);
  assert.equal(other.status, 404);
  assert.deepEqual([other.status, other.body], [missing.status, missing.body]);
  assert.equal((await raw(`/c/${B}`)).status, 404);
  assert.ok(!requests.some((r) => r.includes(dashed(B))), 'never even read the other conversation');
});

test('requests that skip Tailscale Serve are refused', async () => {
  for (const secret of [null, '', 'x', 'cd'.repeat(32), SECRET.slice(1), SECRET.toUpperCase()]) {
    assert.equal((await raw(`/c/${A}`, { secret })).status, 403, String(secret));
  }
});

test('nothing but the listed GET routes exists', async () => {
  for (const method of ['POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS', 'HEAD']) assert.equal((await raw(`/api/c/${A}`, { method })).status, 405, method);
  for (const p of ['/api/settings', '/api/bash/execute_bash_command', '/api/conversations', `/api/conversations/${dashed(A)}`, `/sockets/events/${dashed(A)}`,
    '/../env', '/..%2fenv', '/server.mjs', '/events.mjs', '/watch.html', '//', `/c/${A}/`, `/c/${A}/../${B}`, `/c/${A}%00`, `/api/c/${dashed(A)}`, `/c/${A.slice(0, 8)}`, '/constructor', '/__proto__']) {
    assert.equal((await raw(p)).status, 404, p);
  }
  const up = await raw(`/api/c/${A}/x`, { headers: { Connection: 'Upgrade', Upgrade: 'websocket' } }).catch(() => ({ status: 404 }));
  assert.notEqual(up.status, 101);
  assert.deepEqual(requests, [], 'none of these reached Agent Canvas');
});

test('the gateway only ever reads from Agent Canvas', async () => {
  const s = await open(A); await s.next('snapshot');
  assert.ok(requests.length && requests.every((r) => /^GET \/api\/conversations\/[0-9a-f-]{36}(\/events\/search\?.*)?$/.test(r)));
});

test('ending an invite closes the open page, and reconnecting fails', async () => {
  const s = await open(A); await s.next('snapshot');
  invite(`sam@github ${A} watch`);
  await s.next('revoked');
  await until(() => s.closed);
  events[dashed(A)].push(msg('user', 'after revoke'));
  await new Promise((r) => setTimeout(r, 80));
  assert.doesNotMatch(s.text, /after revoke/);
  assert.equal((await open(A)).status, 403);
});

test('a message that lands right after the invite ends is not sent', async () => {
  const s = await open(A); await s.next('snapshot');
  invite(); events[dashed(A)].push(msg('user', 'private now'));
  await until(() => s.closed);
  assert.doesNotMatch(s.text, /private now/);
});

test('malformed invites and unknown modes give no access', async () => {
  for (const l of [`${DANA} ${A}`, `${DANA} ${A} drive`, `${DANA} ${A} watch extra`, `${DANA} * watch`, `* ${A} watch`, `${DANA} ${A.slice(0, 8)} watch`]) {
    invite(l);
    assert.equal((await raw(`/c/${A}`)).status, 403, l);
  }
  rmSync(join(dir, 'invites'));
  assert.equal((await raw(`/c/${A}`)).status, 403);
  invite();
});

test('recovers when Agent Canvas restarts, without repeating anything', async () => {
  const s = await open(A); await s.next('snapshot');
  down = true;
  assert.equal(await s.next('online'), false);
  events[dashed(A)].push(msg('agent', 'back again'));
  down = false;
  assert.equal((await s.next('item')).text, 'back again');
  assert.equal(await s.next('online'), true);
  assert.equal(s.text.match(/back again/g).length, 1);
});

test('stops reading when nobody is watching, and limits open pages', async () => {
  const open3 = await Promise.all([open(A), open(A), open(A)]);
  await open3[0].next('snapshot');
  assert.equal((await open(A)).status, 429);
  open3.forEach((s) => s.close());
  await until(() => logs.filter((l) => l.includes('stopped')).length === 3);
  await new Promise((r) => setTimeout(r, 60));
  const before = requests.length;
  await new Promise((r) => setTimeout(r, 100));
  assert.equal(requests.length, before);
  const again = await open(A);
  assert.equal((await again.next('snapshot')).items.length, 4);
});

test('responses forbid caching, framing and inline script', async () => {
  const { headers } = await raw('/');
  assert.equal(headers['cache-control'], 'no-store');
  assert.match(headers['content-security-policy'], /default-src 'none'.*script-src 'self'.*frame-ancestors 'none'/);
});

test('timeline drops a repeated finish message and trims old activity', () => {
  const t = new Timeline(3);
  t.add(msg('agent', 'All done'));
  assert.deepEqual(t.add(ev('ActionEvent', { action: { kind: 'FinishAction', message: 'All done' } })), []);
  for (const m of ['a', 'b', 'c']) t.add(msg('user', m));
  assert.deepEqual([...t.items.values()].map((i) => i.text), ['a', 'b', 'c']);
  assert.equal(t.trimmed, true);
});

test('times without an offset are UTC, whatever this machine uses', () => {
  const at = (timestamp) => new Timeline().add({ ...msg('user', 'x'), timestamp })[0].item.at;
  assert.equal(at('2026-12-10T02:39:46.575123'), '2026-12-10T02:39:46.575Z');
  assert.equal(at('2026-12-10T02:39:46.575123+01:00'), '2026-12-10T01:39:46.575Z');
  assert.equal(at('nonsense'), null);
});
