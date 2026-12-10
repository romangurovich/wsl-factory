// Runs the real scripts with nothing real to act on: a temporary home, an otherwise empty
// environment, and a PATH that has only harmless tools plus fakes for everything else. A command
// that is in neither list isn't found, so a mistake here can't reach a real factory.
import { spawnSync } from 'node:child_process';
import { chmodSync, cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir, userInfo } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const REPO = fileURLToPath(new URL('..', import.meta.url));
const FAKES = ['sudo', 'systemctl', 'docker', 'dockerd', 'tailscale', 'curl', 'powershell.exe', 'wslpath', 'grep', 'ps', 'ip', 'ss', 'dpkg', 'usermod', 'journalctl'];
const REAL = ['awk', 'basename', 'bash', 'cat', 'chmod', 'cp', 'cut', 'date', 'df', 'dirname', 'env', 'flock', 'head', 'id', 'install', 'jq', 'ln', 'mkdir', 'mktemp',
  'mv', 'openssl', 'paste', 'python3', 'readlink', 'rm', 'rmdir', 'sed', 'seq', 'sort', 'tail', 'tee', 'touch', 'tr', 'true', 'wc'];
const real = (tool) => ['/usr/bin', '/bin'].map((d) => join(d, tool)).find(existsSync) ?? (() => { throw new Error(`tests need ${tool}`); })();

export class Sandbox {
  constructor() {
    this.root = mkdtempSync(join(tmpdir(), 'factory-test-'));
    this.home = join(this.root, 'home');
    this.fake = join(this.root, 'fake');
    this.units = join(this.root, 'systemd');
    this.repo = join(this.root, 'repo'); // a copy, so scripts can't change the checkout
    const bin = join(this.root, 'bin'), exe = (path, body) => { writeFileSync(path, body); chmodSync(path, 0o755); };
    for (const d of [bin, this.fake, this.units, join(this.home, '.local/bin')]) mkdirSync(d, { recursive: true });
    for (const p of ['bin', 'lib', 'gateway', 'windows', 'install.sh', 'uninstall.sh', 'VERSION']) cpSync(join(REPO, p), join(this.repo, p), { recursive: true });
    for (const t of REAL) symlinkSync(real(t), join(bin, t));
    const fake = (path) => exe(path, `#!/bin/bash\nexec '${process.execPath}' '${join(REPO, 'test/fake-command.mjs')}' "$0" "$@"\n`);
    for (const t of FAKES) fake(join(bin, t));
    fake(join(this.home, '.local/bin/mise'));
    // Waits are real but short: the installer's sudo keep-alive loops on sleep.
    exe(join(bin, 'sleep'), `#!/bin/bash\nexec ${real('sleep')} 0.2\n`);
    this.env = {
      HOME: this.home, USER: userInfo().username, PATH: `${bin}:${join(this.home, '.local/bin')}`, LANG: 'C.UTF-8', TMPDIR: this.root,
      FAKE: this.fake, REAL_GREP: real('grep'), FACTORY_SYSTEMD_DIR: this.units, WSL_DISTRO_NAME: 'Test-Distro',
    };
    this.state = { sandboxes: [], serve: {}, stopped: [], gatewayUp: true, listening: '' };
    writeFileSync(join(this.fake, 'calls'), '');
  }

  get state() { return JSON.parse(readFileSync(join(this.fake, 'state.json'), 'utf8')); }
  set state(s) { writeFileSync(join(this.fake, 'state.json'), JSON.stringify(s)); }
  set(change) { this.state = { ...this.state, ...change }; }
  get calls() { return readFileSync(join(this.fake, 'calls'), 'utf8'); }

  /** Running sandboxes, newest first: { id, container, ip, title, listen: { port: 'all' | 'local' } } */
  sandboxes(...list) {
    for (const s of list) {
      const dir = join(this.fake, 'conversations', s.id);
      mkdirSync(dir, { recursive: true });
      writeFileSync(join(dir, 'meta.json'), JSON.stringify({ conversation_id: s.id, title: s.title, workspace: { working_dir: s.dir ?? '/workspace' } }));
    }
    this.set({ sandboxes: list });
  }

  run(script, args, env = {}) {
    const r = spawnSync(real('bash'), [join(this.repo, script), ...args], { env: { ...this.env, ...env }, cwd: this.home, encoding: 'utf8', timeout: 60_000, input: '' });
    if (r.error) throw r.error;
    return { code: r.status, out: r.stdout, err: r.stderr, all: r.stdout + r.stderr };
  }
  factory(...args) { return this.run('bin/factory', args); }

  path(p) { return join(this.home, p); }
  has(p) { return existsSync(this.path(p)); }
  read(p) { return this.has(p) ? readFileSync(this.path(p), 'utf8') : ''; }
  write(p, text) { mkdirSync(join(this.path(p), '..'), { recursive: true }); writeFileSync(this.path(p), text); }
  mode(p) { return (statSync(this.path(p)).mode & 0o777).toString(8); }
  remove() { rmSync(this.root, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 }); }
}
