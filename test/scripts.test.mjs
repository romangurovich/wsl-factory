// The real bin/factory, install.sh and uninstall.sh, in the sealed environment from sandbox.mjs.
import { test, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { Sandbox } from './sandbox.mjs';

const A = '51101628'.padEnd(32, 'a'), B = '51c2e07b'.padEnd(32, 'b');
const CONF = '.config/wsl-factory', DANA = 'dana@example.com';
const site = { id: A, container: 'c1', ip: '172.17.0.2', title: 'Landing page', listen: { 5173: 'all', 3000: 'local' } };
const other = { id: B, container: 'c2', ip: '172.17.0.3', title: 'Other work', listen: { 5173: 'all' } };
let s;
beforeEach(() => { s = new Sandbox(); });
afterEach(() => s.remove());
const ok = (r) => { assert.equal(r.code, 0, r.all); return r; };
const refuses = (r, why) => { assert.notEqual(r.code, 0, r.all); assert.match(r.all, why); };

// ---------- the sealed environment itself ----------
test('scripts under test cannot reach real system commands', () => {
  for (const tool of ['sudo', 'docker', 'tailscale', 'systemctl', 'powershell.exe']) assert.ok(s.env.PATH.split(':').some((d) => existsSync(join(d, tool))), tool);
  for (const tool of ['apt-get', 'wsl.exe', 'npm', 'node']) assert.ok(!s.env.PATH.split(':').some((d) => existsSync(join(d, tool))), tool);
});

// ---------- factory ----------
test('help lists the commands; an unknown one is an error', () => {
  assert.match(ok(s.factory('help')).out, /sandbox \[ID\].*share \[ID\] PORT.*invite LOGIN/s);
  assert.equal(s.factory('nonsense').code, 2);
});

test('status exits 0 when all is well and 1 when the service is down', () => {
  s.set({ listening: '127.0.0.1:8000', serve: { 443: 'http://127.0.0.1:8000' } });
  assert.doesNotMatch(ok(s.factory('status')).out, /✘/);
  s.set({ stopped: ['agent-canvas'] });
  const r = s.factory('status');
  assert.equal(r.code, 1);
  assert.match(r.out, /✘ agent-canvas\s+inactive/);
});

test('status flags a UI that is open to the network', () => {
  s.set({ listening: '0.0.0.0:8000', serve: { 443: 'http://127.0.0.1:8000' } });
  refuses(s.factory('status'), /✘ listener\s+0\.0\.0\.0:8000/);
});

test('environment beats the saved config, which beats the default', () => {
  const port = (env) => JSON.parse(ok(s.run('bin/factory', ['gateway'], env)).out).GATEWAY_UPSTREAM;
  assert.equal(port(), 'http://127.0.0.1:8000');
  s.write(`${CONF}/config`, 'FACTORY_PORT=8100\n');
  assert.equal(port(), 'http://127.0.0.1:8100');
  assert.equal(port({ FACTORY_PORT: '8200' }), 'http://127.0.0.1:8200');
});

// ---------- factory sandbox ----------
test('sandbox opens the chosen conversation in its folder', () => {
  s.sandboxes({ ...site, dir: '/workspace/my app' }, other);
  assert.match(ok(s.factory('sandbox', 'list')).out, /51101628 .*Landing page\n51c2e07b .*Other work/);
  assert.match(ok(s.factory('sandbox', '5110')).out, /-w \/workspace\/my app .*agent-server-conversation-c1 bash/);
  assert.match(ok(s.factory('sandbox')).err, /2 sandboxes running; using the newest/);
  refuses(s.factory('sandbox', '51'), /matches 2 sandboxes/);
  refuses(s.factory('sandbox', 'ffff'), /No running sandbox matches/);
  s.sandboxes();
  refuses(s.factory('sandbox'), /No sandboxes running/);
});

// ---------- factory share ----------
test('share publishes a port, and off takes it down', () => {
  s.sandboxes(site);
  assert.match(ok(s.factory('share', '5173')).out, /https:\/\/factory\.tail1234\.ts\.net:5173\/ {2}-> {2}Landing page, port 5173/);
  assert.deepEqual(s.state.serve, { 5173: 'http://172.17.0.2:5173' });
  assert.match(ok(s.factory('share', 'list')).out, /:5173\/ +5173 +ok +51101628 +Landing page/);
  ok(s.factory('share', 'off', '5173'));
  assert.deepEqual(s.state.serve, {});
  assert.equal(s.has(`${CONF}/shares`), false);
});

test('share refuses what cannot work, and changes nothing', () => {
  s.sandboxes(site);
  refuses(s.factory('share', '3000'), /only listens on localhost/);
  refuses(s.factory('share', '9999'), /Nothing is listening on port 9999/);
  refuses(s.factory('share', '5173', '--as', '443'), /443 is the factory UI/);
  refuses(s.factory('share', '5173', '--as', '8444'), /for people you invite/);
  for (const p of ['0', '70000', '51x', '-1']) assert.notEqual(s.factory('share', p).code, 0, p);
  assert.deepEqual(s.state.serve, {});
});

test('a share follows its conversation, never the address', () => {
  s.sandboxes(site);
  ok(s.factory('share', '5173'));
  // The sandbox stops and Docker gives its address to another conversation.
  s.sandboxes({ ...other, ip: site.ip });
  ok(s.factory('share', 'refresh'));
  assert.deepEqual(s.state.serve, {});
  assert.match(ok(s.factory('share', 'list')).out, /sandbox stopped/);
  // It comes back as a new container at a new address.
  s.sandboxes({ ...site, container: 'c9', ip: '172.17.0.9' }, { ...other, ip: site.ip });
  ok(s.factory('share', 'refresh'));
  assert.deepEqual(s.state.serve, { 5173: 'http://172.17.0.9:5173' });
});

test("share never touches someone else's Serve mapping", () => {
  s.sandboxes(site);
  s.set({ serve: { 443: 'http://127.0.0.1:8000', 5173: 'http://127.0.0.1:9' } });
  refuses(s.factory('share', '5173'), /already has a Tailscale Serve mapping/);
  ok(s.factory('share', '5173', '--as', '5180'));
  // The user repoints a port we were using.
  s.set({ serve: { ...s.state.serve, 5180: 'http://127.0.0.1:7' } });
  refuses(s.factory('share', 'refresh'), /belongs to another Tailscale Serve mapping/);
  ok(s.factory('share', 'off', '--all'));
  assert.deepEqual(s.state.serve, { 443: 'http://127.0.0.1:8000', 5173: 'http://127.0.0.1:9', 5180: 'http://127.0.0.1:7' });
});

// ---------- factory invite ----------
const invites = () => s.read(`${CONF}/invites`);

test('invite records one person and one conversation, and opens the guest port', () => {
  s.sandboxes(site, other);
  const r = ok(s.factory('invite', 'Dana@Example.com', '5110'));
  assert.match(r.out, new RegExp(`dana@example\\.com can watch "Landing page" at:\\n  https://factory\\.tail1234\\.ts\\.net:8444/c/${A}\n`));
  assert.equal(invites(), `${DANA} ${A} watch\n`);
  const secret = s.read(`${CONF}/gateway.secret`).trim();
  assert.match(secret, /^[0-9a-f]{64}$/);
  assert.deepEqual(s.state.serve, { 8444: `http://127.0.0.1:18444/${secret}` });
  assert.equal(s.mode(`${CONF}/invites`), '600');
  assert.equal(s.mode(`${CONF}/gateway.secret`), '600');
  assert.ok(!r.all.includes(secret) && !s.factory('invite', 'list').all.includes(secret), 'the secret is never printed');
  ok(s.factory('invite', DANA, '5110'));
  assert.equal(invites(), `${DANA} ${A} watch\n`, 'inviting twice changes nothing');
});

test('invite never guesses between conversations', () => {
  s.sandboxes(site, other);
  refuses(s.factory('invite', DANA), /Several sandboxes are running/);
  refuses(s.factory('invite', DANA, '51'), /matches 2 sandboxes/);
  assert.equal(invites(), '');
  assert.deepEqual(s.state.serve, {});
  s.sandboxes(other);
  ok(s.factory('invite', DANA));
  assert.equal(invites(), `${DANA} ${B} watch\n`);
});

test('invite rejects bad logins and --drive', () => {
  s.sandboxes(site);
  for (const l of ['dana', '@example.com', 'dana@', 'a@b c', 'a@b,c@d', `${DANA}\n* ${A} watch`]) refuses(s.factory('invite', l), /Not a Tailscale login/);
  refuses(s.factory('invite', DANA, '--drive'), /only watch for now/);
  assert.equal(invites(), '');
});

test('invite off ends exactly what was asked, and the last one closes the port', () => {
  s.sandboxes(site, other);
  for (const [who, id] of [[DANA, '5110'], [DANA, '51c2'], ['xdana@example.com', '5110']]) ok(s.factory('invite', who, id));
  refuses(s.factory('invite', 'off', 'sam@github'), /No such invite/);
  ok(s.factory('invite', 'off', DANA, '5110'));
  assert.equal(invites(), `${DANA} ${B} watch\nxdana@example.com ${A} watch\n`);
  ok(s.factory('invite', 'off', 'DANA@example.com'));
  assert.equal(invites(), `xdana@example.com ${A} watch\n`);
  assert.ok(s.state.serve[8444]);
  ok(s.factory('invite', 'off', '--all'));
  assert.equal(invites(), '');
  assert.deepEqual(s.state.serve, {});
});

test('access ends even when Tailscale cannot be reached', () => {
  s.sandboxes(site);
  ok(s.factory('invite', DANA));
  s.set({ tailscaleDown: true });
  refuses(s.factory('invite', 'off', DANA), /lets nobody in/);
  assert.equal(invites(), '');
});

test('invite leaves a port in use alone, and says when the gateway is down', () => {
  s.sandboxes(site);
  s.set({ serve: { 8444: 'http://127.0.0.1:9' } });
  refuses(s.factory('invite', DANA), /already has another Tailscale Serve mapping/);
  assert.equal(invites(), '');
  s.set({ serve: {}, gatewayUp: false });
  assert.match(ok(s.factory('invite', DANA)).err, /guest gateway isn't running/);
});

// ---------- install.sh and uninstall.sh ----------
const units = () => readdirSync(s.units).sort();
const ALL_UNITS = ['agent-canvas.service', 'wsl-factory-gateway.service', 'wsl-factory-shares.service'];

test('install --check changes nothing, and fails outside WSL', () => {
  ok(s.run('install.sh', ['--check']));
  assert.deepEqual(units(), []);
  assert.equal(s.has('.config'), false);
  assert.doesNotMatch(s.calls, /^sudo/m);
  s.set({ notWsl: true });
  refuses(s.run('install.sh', []), /✘ wsl .*not running inside WSL 2/);
  assert.doesNotMatch(s.calls, /^sudo/m);
});

test('install rejects bad options before doing anything', () => {
  for (const a of [['--port', 'x'], ['--hostname', 'Bad_Name'], ['--nope']]) assert.notEqual(s.run('install.sh', a).code, 0, a.join(' '));
  assert.doesNotMatch(s.calls, /^sudo/m);
});

test('install sets everything up, and running it again keeps keys and settings', () => {
  ok(s.run('install.sh', ['--hostname', 'workshop', '--port', '8100', '--no-keepalive']));
  assert.deepEqual(units(), ALL_UNITS);
  for (const u of ALL_UNITS) {
    const text = readFileSync(join(s.units, u), 'utf8');
    assert.match(text, new RegExp(`^User=${s.env.USER}$`, 'm'), u);
    assert.ok(existsSync(/^ExecStart=(\S+)/m.exec(text)[1]), `${u} starts something that exists`);
  }
  const env = s.read(`${CONF}/agent-canvas.env`);
  assert.match(env, /^LOCAL_BACKEND_API_KEY=[0-9a-f]{64}$/m);
  assert.match(env, /^OH_ALLOWED_HOSTS=factory\.tail1234\.ts\.net$/m);
  assert.equal(s.mode(`${CONF}/agent-canvas.env`), '600');
  assert.match(s.read('.local/share/wsl-factory/run-agent-canvas.sh'), /--public --host 127\.0\.0\.1 --port 8100/);
  assert.equal(s.state.serve[443], 'http://127.0.0.1:8100');
  assert.match(s.calls, /tailscale up --hostname=workshop|tailscale set --hostname=workshop/);
  assert.ok(s.has('.local/share/wsl-factory/gateway/server.mjs'));

  const config = s.read(`${CONF}/config`);
  ok(s.run('install.sh', []));
  assert.equal(s.read(`${CONF}/agent-canvas.env`), env);
  assert.equal(s.read(`${CONF}/config`), config);
  assert.match(config, /^FACTORY_PORT=8100$/m);
  assert.match(config, /^FACTORY_KEEPALIVE=0$/m);
});

test('uninstall removes what install added and keeps keys, conversations and other mappings', () => {
  ok(s.run('install.sh', []));
  s.sandboxes(site);
  ok(s.factory('share', '5173'));
  ok(s.factory('invite', DANA));
  s.set({ serve: { ...s.state.serve, 9000: 'http://127.0.0.1:9' } });
  s.write('.openhands/keep', 'x');
  ok(s.run('uninstall.sh', []));
  assert.deepEqual(units(), []);
  assert.deepEqual(s.state.serve, { 9000: 'http://127.0.0.1:9' });
  assert.equal(invites(), '');
  assert.equal(s.has('.local/share/wsl-factory'), false);
  assert.equal(existsSync(s.path('.local/bin/factory')), false);
  assert.ok(s.has(`${CONF}/agent-canvas.env`) && s.has('.openhands/keep'));
  assert.doesNotMatch(s.calls, /tailscale logout/);
});

test('uninstall --purge also deletes keys, but never conversations', () => {
  ok(s.run('install.sh', []));
  s.write('.openhands/keep', 'x');
  ok(s.run('uninstall.sh', ['--purge', '--leave-tailnet']));
  assert.equal(s.has(CONF), false);
  assert.ok(s.has('.openhands/keep'));
  assert.match(s.calls, /tailscale logout/);
});
