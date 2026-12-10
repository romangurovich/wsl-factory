// wsl-factory guest gateway: lets invited people watch single conversations, read-only.
//
// - Tailscale Serve is the only caller. It proxies to http://127.0.0.1:<port>/<secret>/ and sets
//   Tailscale-User-Login itself (dropping any the visitor sent). Requests without the secret path
//   are refused, so other local programs and web pages can't pose as a guest.
// - Nothing is proxied to Agent Canvas. The routes below are all there is, they are GET only, and the
//   gateway reads events with the backend key itself. Guests never get the key or a socket to it.
// - Invites are re-read all the time, so `factory invite off` also ends pages that are open.

import http from 'node:http';
import { readFileSync } from 'node:fs';
import { timingSafeEqual } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { Timeline } from './events.mjs';

const STATIC = {
  '/watch.js': ['watch.js', 'text/javascript; charset=utf-8'],
  '/watch.css': ['watch.css', 'text/css; charset=utf-8'],
};
const HEADERS = {
  'Cache-Control': 'no-store',
  'Content-Security-Policy':
    "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
  'Referrer-Policy': 'no-referrer',
  'X-Content-Type-Options': 'nosniff',
  'Cross-Origin-Resource-Policy': 'same-origin',
};
const HEX = /^[0-9a-f]{32}$/;

const read = (path) => {
  try { return readFileSync(path, 'utf8'); } catch { return ''; }
};
const asset = (name) => readFileSync(fileURLToPath(new URL(name, import.meta.url)));
const same = (a, b) => {
  const x = Buffer.from(a), y = Buffer.from(b);
  return x.length === y.length && timingSafeEqual(x, y);
};
const uuid = (h) => h.replace(/^(.{8})(.{4})(.{4})(.{4})(.{12})$/, '$1-$2-$3-$4-$5');

export function createGateway({
  secret, upstream, envFile, invitesFile, sharesFile,
  pollMs = 1500, checkMs = 2000, maxStreams = 100, maxPerGuest = 10, log = console.log,
}) {
  if (!/^[0-9a-f]{64}$/.test(secret)) throw new Error('gateway secret missing or malformed');
  const page = asset('watch.html');
  const live = new Map(); // conversation id -> Watch
  let streams = 0;

  // One invite per line: <login> <conversation id, hex> <mode>. Only "watch" exists so far; a line
  // with any other mode gives no access.
  const invites = (login) =>
    read(invitesFile).split('\n').map((l) => l.trim().split(/\s+/))
      .filter(([who, id, mode, extra]) => who === login && HEX.test(id ?? '') && mode === 'watch' && extra === undefined)
      .map(([, id]) => id);
  const invited = (login, id) => invites(login).includes(id);

  // Ports this conversation shares with `factory share`, while they're up.
  const ports = (id) =>
    read(sharesFile).split('\n').map((l) => l.trim().split(/\s+/))
      .filter(([, conv, , target]) => conv === id && target && target !== '-').map(([port]) => Number(port)).filter(Number.isInteger);

  async function canvas(path) {
    const key = /^LOCAL_BACKEND_API_KEY=(.*)$/m.exec(read(envFile))?.[1] ?? '';
    const res = await fetch(upstream + path, {
      headers: { 'X-Session-API-Key': key }, redirect: 'error', signal: AbortSignal.timeout(10_000),
    });
    if (!res.ok) throw new Error(`Agent Canvas answered ${res.status}`);
    return res.json();
  }
  const title = async (id) => {
    const t = (await canvas(`/api/conversations/${uuid(id)}`)).title;
    return typeof t === 'string' && t.trim() ? t.trim().slice(0, 200) : 'Untitled conversation';
  };

  // Reads one conversation while at least one guest has it open. Polls instead of using Agent
  // Canvas' socket: that socket also accepts messages, and reading over HTTP doesn't start sandboxes.
  class Watch {
    constructor(id) {
      Object.assign(this, { id, viewers: new Set(), timeline: new Timeline(), seen: new Set(), since: null, title: null, online: null, ports: '[]', ticks: 0, loaded: false });
      this.run();
    }

    send(type, data) { for (const v of this.viewers) v.send(type, data); }

    snapshot() {
      return { title: this.title, status: this.timeline.status, online: this.online, ports: JSON.parse(this.ports), trimmed: this.timeline.trimmed, items: [...this.timeline.items.values()] };
    }

    async poll() {
      if (this.ticks++ % 20 === 0) {
        const t = await title(this.id);
        if (t !== this.title) { this.title = t; if (this.loaded) this.send('title', t); }
      }
      let pageId = null;
      do {
        const q = new URLSearchParams({ limit: '100' });
        if (this.since) q.set('timestamp__gte', this.since);
        if (pageId) q.set('page_id', pageId);
        const r = await canvas(`/api/conversations/${uuid(this.id)}/events/search?${q}`);
        for (const e of r.items) {
          if (this.seen.has(e.id)) continue;
          this.seen.add(e.id);
          this.latest = e.timestamp ?? this.latest;
          for (const change of this.timeline.add(e)) {
            if (this.loaded) this.send(change.item ? 'item' : 'status', change.item ?? change.status);
          }
        }
        pageId = r.next_page_id;
      } while (pageId && this.viewers.size);
      if (!pageId) this.since = this.latest ?? null;
    }

    async run() {
      await null; // let the first viewer attach
      while (this.viewers.size) {
        let online = true;
        try { await this.poll(); } catch (err) {
          online = false;
          this.ticks = 0;
          if (this.online !== false) log(`can't read ${this.id.slice(0, 8)}: ${err.message}`);
        }
        const p = JSON.stringify(ports(this.id));
        const changed = online !== this.online, moved = p !== this.ports;
        this.online = online;
        this.ports = p;
        if (!this.loaded && online) { this.loaded = true; this.send('snapshot', this.snapshot()); }
        else {
          if (changed) this.send('online', online);
          if (moved && this.loaded) this.send('ports', JSON.parse(p));
        }
        await new Promise((r) => setTimeout(r, pollMs));
      }
      if (live.get(this.id) === this) live.delete(this.id);
    }
  }

  function stream(req, res, login, id) {
    const mine = [...live.values()].flatMap((w) => [...w.viewers]).filter((v) => v.login === login).length;
    if (streams >= maxStreams || mine >= maxPerGuest) return reply(res, 429, 'Too many open pages. Close one and reload.');
    streams++;
    res.writeHead(200, { ...HEADERS, 'Content-Type': 'text/event-stream' });
    res.write('retry: 3000\n\n');
    let watch = live.get(id);
    if (!watch) live.set(id, (watch = new Watch(id)));
    const viewer = {
      login,
      send(type, data) {
        if (!invited(login, id)) return end('revoked');
        if (res.writableLength > 8_000_000) return res.destroy(); // not reading; the page reconnects
        res.write(`event: ${type}\ndata: ${JSON.stringify(data)}\n\n`);
      },
    };
    const end = (type) => {
      if (res.writableEnded) return;
      watch.viewers.delete(viewer);
      res.end(`event: ${type}\ndata: null\n\n`);
    };
    watch.viewers.add(viewer);
    if (watch.loaded) viewer.send('snapshot', watch.snapshot());
    const timer = setInterval(() => (invited(login, id) ? res.write(': ping\n\n') : end('revoked')), checkMs);
    log(`${login} started watching ${id.slice(0, 8)}`);
    res.on('error', () => {});
    res.on('close', () => {
      clearInterval(timer);
      streams--;
      watch.viewers.delete(viewer);
      log(`${login} stopped watching ${id.slice(0, 8)}`);
    });
  }

  function reply(res, code, body, type = 'text/plain; charset=utf-8', extra = {}) {
    res.writeHead(code, { ...HEADERS, 'Content-Type': type, ...extra });
    res.end(body);
  }

  async function handle(req, res) {
    const [, given = '', rest = ''] = /^\/([^/?]*)(\/[^?]*)?/.exec(req.url) ?? [];
    if (!same(given, secret)) return reply(res, 403, 'Forbidden');
    if (req.method !== 'GET') return reply(res, 405, 'Read-only', undefined, { Allow: 'GET' });

    const header = req.headers['tailscale-user-login'];
    const login = typeof header === 'string' ? header.trim().toLowerCase() : '';
    // Tagged devices and public (Funnel) visitors have no login.
    if (!/^[^\s@,]+@[^\s@,]+$/.test(login)) return reply(res, 403, "Tailscale didn't say who you are. Open this from a device signed in to your own Tailscale account.");
    const ids = invites(login);
    if (!ids.length) return reply(res, 403, `You're signed in to Tailscale as ${login}, which has no invites here. Ask the factory's owner to invite that exact login.`);

    if (STATIC[rest]) return reply(res, 200, asset(STATIC[rest][0]), STATIC[rest][1]);
    if (rest === '/') return reply(res, 200, page, 'text/html; charset=utf-8');
    if (rest === '/api/me') {
      const conversations = await Promise.all([...new Set(ids)].map(async (id) => ({ id, title: await title(id).catch(() => null) })));
      return reply(res, 200, JSON.stringify({ login, conversations }), 'application/json');
    }
    const [, api, id] = /^(\/api)?\/c\/([0-9a-f]{32})$/.exec(rest) ?? [];
    // Same answer whether the conversation doesn't exist or this guest isn't invited to it.
    if (!id || !ids.includes(id)) return reply(res, 404, 'Not found');
    return api ? stream(req, res, login, id) : reply(res, 200, page, 'text/html; charset=utf-8');
  }

  return http.createServer((req, res) => {
    handle(req, res).catch((err) => {
      log(`error: ${err.message}`);
      if (!res.headersSent) reply(res, 500, 'Something went wrong');
      else res.destroy();
    });
  });
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const env = process.env;
  const server = createGateway({
    secret: read(env.GATEWAY_SECRET_FILE).trim(),
    upstream: env.GATEWAY_UPSTREAM,
    envFile: env.GATEWAY_ENV_FILE,
    invitesFile: env.GATEWAY_INVITES_FILE,
    sharesFile: env.GATEWAY_SHARES_FILE,
  });
  server.listen(Number(env.GATEWAY_PORT), '127.0.0.1', () => console.log(`guest gateway on 127.0.0.1:${env.GATEWAY_PORT}`));
  for (const s of ['SIGTERM', 'SIGINT']) process.on(s, () => { server.close(); server.closeAllConnections(); process.exit(0); });
}
