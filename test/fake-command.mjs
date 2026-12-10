// Stands in for every command that would touch the real machine (see sandbox.mjs). Which one it is
// comes from the name it's called by. State lives in $FAKE/state.json; every call goes to $FAKE/calls.
import { appendFileSync, readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { basename, join } from 'node:path';
import { spawnSync } from 'node:child_process';

const FAKE = process.env.FAKE, name = basename(process.argv[2]), args = process.argv.slice(3);
const file = join(FAKE, 'state.json');
const state = JSON.parse(readFileSync(file, 'utf8'));
const save = () => writeFileSync(file, JSON.stringify(state));
const out = (s) => process.stdout.write(`${s}\n`);
const fail = (s, code = 1) => { if (s) process.stderr.write(`${s}\n`); process.exit(code); };
const all = args.join(' ');
const HOST = 'factory.tail1234.ts.net';
appendFileSync(join(FAKE, 'calls'), `${name} ${all}\n`);

const commands = {
  // Root commands run as the test user, on the test's own PATH.
  sudo() {
    const r = spawnSync(args[0] === '-n' ? args[1] : args[0], args.slice(args[0] === '-n' ? 2 : 1), { stdio: 'inherit' });
    if (r.error) fail(`fake sudo: ${r.error.message}`, 127);
    process.exit(r.status);
  },

  systemctl() {
    const unit = (args.at(-1) ?? '').replace(/\.service$/, '');
    if (args[0] === 'is-active') {
      const on = !state.stopped.includes(unit);
      if (!args.includes('-q')) out(on ? 'active' : 'inactive');
      process.exit(on ? 0 : 3);
    }
    if (args[0] === 'is-failed') process.exit(1);
    if (args[0] === 'show') out('Wed 2026-12-09 11:37:33 PST');
  },

  docker() {
    if (state.dockerDown) fail('Cannot connect to the Docker daemon');
    const up = state.sandboxes, cname = (s) => `agent-server-conversation-${s.container}`;
    const find = (ref) => up.find((s) => s.container === ref || cname(s) === ref);
    if (args[0] === 'info') return args.includes('--format') ? out('Docker 28 on Ubuntu') : undefined;
    if (args[0] === 'ps') {
      for (const s of up) out(args.includes('-q') ? s.container : `${cname(s)}\x1f${s.age ?? '5 minutes ago'}`);
      return;
    }
    if (args[0] === 'inspect') {
      for (const ref of args.slice(3)) {
        const s = find(ref), dst = `/var/openhands/conversations/${s?.id}`;
        if (!s) fail(`No such object: ${ref}`);
        out(args[2].includes('.Id') ? `${s.container}|${s.ip} |/workspace ${dst} ` : `/workspace=/x\n${dst}=${join(FAKE, 'conversations', s.id)}`);
      }
      return;
    }
    if (args[0] === 'exec') {
      if (!all.includes('/proc/net/tcp')) return out(`shell: ${all}`);
      const s = find(args[1]);
      out('  sl  local_address rem_address   st');
      for (const [port, how] of Object.entries(s?.listen ?? {})) {
        out(`   0: ${how === 'all' ? '00000000' : '0100007F'}:${Number(port).toString(16).toUpperCase().padStart(4, '0')} 00000000:0000 0A`);
      }
      return;
    }
    fail(`fake docker: ${all}`);
  },

  tailscale() {
    if (args[0] === 'version') return out('1.106.4');
    if (state.tailscaleDown) fail('failed to connect to local tailscaled');
    if (args[0] === 'status') return out(JSON.stringify({ BackendState: 'Running', Self: { DNSName: `${HOST}.`, TailscaleIPs: ['100.101.102.103'] } }));
    if (['up', 'set', 'logout'].includes(args[0])) return;
    if (args[0] !== 'serve') fail(`fake tailscale: ${all}`);
    if (args[1] === 'status') {
      if (!args.includes('--json')) return Object.entries(state.serve).forEach(([p, t]) => out(`https://${HOST}:${p}\n|-- / proxy ${t}`));
      const ports = Object.entries(state.serve);
      return out(JSON.stringify(ports.length ? {
        TCP: Object.fromEntries(ports.map(([p]) => [p, { HTTPS: true }])),
        Web: Object.fromEntries(ports.map(([p, t]) => [`${HOST}:${p}`, { Handlers: { '/': { Proxy: t } } }])),
      } : {}));
    }
    const port = /--https=(\d+)/.exec(all)[1];
    if (args.at(-1) === 'off') {
      if (!state.serve[port]) fail('error: failed to remove web serve: handler does not exist');
      delete state.serve[port];
    } else state.serve[port] = args.at(-1);
    save();
  },

  curl() {
    const code = all.includes('127.0.0.1:18444') ? (state.gatewayUp ? 403 : 0) : 200;
    if (args.includes('-w')) process.stdout.write(String(code).padStart(3, '0'));
    if (!code) process.exit(7);
  },

  'powershell.exe'() {
    if (all.includes('-File')) return;
    if (all.includes('$env:TEMP')) return out('C:\\Temp');
    if (all.includes('$env:USERPROFILE')) return out('C:\\Users\\dana');
    if (all.includes('Get-ScheduledTask')) return out('Running');
  },
  wslpath() {
    const dir = join(FAKE, 'windows', args.at(-1).replace(/^C:\\/, '').replaceAll('\\', '/'));
    mkdirSync(dir, { recursive: true });
    out(dir);
  },

  mise() {
    if (args[0] === 'latest') return out('0.13.13');
    if (all.includes('agent-canvas --version')) return out('1.48.0');
    if (all.includes('server.mjs')) return out(JSON.stringify(Object.fromEntries(Object.entries(process.env).filter(([k]) => k.startsWith('GATEWAY_')))));
  },

  // Make a plain Linux machine, such as a CI runner, look like WSL with systemd.
  grep() {
    if (args.at(-1) === '/proc/sys/kernel/osrelease') process.exit(state.notWsl ? 1 : 0);
    process.exit(spawnSync(process.env.REAL_GREP, args, { stdio: 'inherit' }).status);
  },
  ps() { out('systemd'); },
  ip() { process.exit(1); },
  ss() { if (state.listening) out(`LISTEN 0 511 ${state.listening} 0.0.0.0:*`); },
  dpkg() {}, dockerd() { out('Docker version 28'); }, usermod() {}, journalctl() { out('log line'); },
};
if (!commands[name]) fail(`no fake for ${name}`, 127);
commands[name]();
