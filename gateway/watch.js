// Guest page: a list of invited conversations at /, and one live conversation at /c/<id>.
// All text from the conversation goes in through textContent, never as HTML.
const $ = (id) => document.getElementById(id);
const el = (tag, cls, text) => {
  const n = document.createElement(tag);
  if (cls) n.className = cls;
  if (text !== undefined) n.textContent = text;
  return n;
};
const STATUS = { idle: 'Idle', running: 'Agent working', paused: 'Paused', waiting_for_confirmation: 'Waiting for approval', finished: 'Finished', error: 'Stopped on an error', stuck: 'Stuck' };
const main = $('main');
const id = /^\/c\/([0-9a-f]{32})$/.exec(location.pathname)?.[1];

// Just enough Markdown to read agent messages: code blocks, inline code and bold.
function rich(text) {
  const out = el('div', 'text');
  text.split(/^```[^\n]*\n([\s\S]*?)(?:^```[ \t]*$|(?![\s\S]))/m).forEach((part, i) => {
    if (i % 2) { const pre = el('pre'); pre.append(el('code', '', part.replace(/\n$/, ''))); out.append(pre); return; }
    part.replace(/^\n+|\n+$/g, '').split(/(`[^`\n]+`|\*\*[^*\n]+\*\*)/).forEach((s, j) => {
      if (j % 2) out.append(s[0] === '`' ? el('code', '', s.slice(1, -1)) : el('strong', '', s.slice(2, -2)));
      else if (s) out.append(s);
    });
  });
  return out;
}

const nodes = new Map();
function stepText(li, item) {
  li.className = item.state === 'failed' ? 'failed' : '';
  li.textContent = item.text + (item.state === 'failed' ? ' (failed)' : item.state === 'running' ? ' …' : '');
}
function summarize(group) {
  const n = group.querySelectorAll('li');
  group.firstChild.textContent = `${n.length} ${n.length === 1 ? 'step' : 'steps'}, latest: ${n[n.length - 1].textContent}`;
}
function show(item) {
  document.getElementById('empty')?.remove();
  const old = nodes.get(item.key);
  if (item.who === 'step') {
    if (old) { stepText(old, item); return summarize(old.closest('details')); }
    let group = main.lastElementChild;
    if (!group?.matches('details')) {
      group = el('details', 'steps');
      group.append(el('summary'), el('ol'));
      main.append(group);
    }
    const li = el('li');
    stepText(li, item);
    group.lastChild.append(li);
    nodes.set(item.key, li);
    return summarize(group);
  }
  const box = el('section', `msg ${item.who}`);
  const head = el('h2', '', item.who === 'user' ? 'Request' : 'Agent');
  if (item.at) {
    const t = el('time', '', new Date(item.at).toLocaleString([], { dateStyle: 'medium', timeStyle: 'short' }));
    t.dateTime = item.at;
    head.append(t);
  }
  box.append(head, rich(item.text));
  if (old) old.replaceWith(box); else main.append(box);
  nodes.set(item.key, box);
}

const atEnd = () => innerHeight + scrollY >= document.documentElement.scrollHeight - 120;
const toEnd = () => scrollTo(0, document.documentElement.scrollHeight);
// Follow new content only if the reader is already at the end.
function follow(change) {
  const stick = atEnd();
  change();
  if (stick) toEnd(); else $('latest').hidden = false;
}
addEventListener('scroll', () => { if (atEnd()) $('latest').hidden = true; }, { passive: true });
$('latest').addEventListener('click', toEnd);

let state = { status: null, online: true, connected: true };
function setState(next) {
  Object.assign(state, next);
  const s = $('status');
  const problem = !state.connected ? 'Reconnecting…' : !state.online ? 'Factory not responding' : '';
  s.textContent = problem || STATUS[state.status] || '';
  s.className = `status ${problem ? 'bad' : state.status === 'running' ? 'running' : ''}`;
  s.hidden = !s.textContent;
}
function setTitle(t) { $('title').textContent = t; document.title = `${t} | wsl-factory`; }
function setPorts(ports) {
  $('ports').hidden = !ports.length;
  $('ports').replaceChildren(...ports.map((p) => {
    const a = el('a', '', `Preview :${p}`);
    a.href = `https://${location.hostname}:${p}/`;
    a.target = '_blank';
    a.rel = 'noreferrer';
    return a;
  }));
}

function ended() {
  nodes.clear();
  main.replaceChildren(el('p', '', 'The owner ended your access to this conversation.'));
  setTitle('No longer shared');
  setPorts([]);
  $('latest').hidden = true;
  $('status').hidden = true;
}

// Browsers retry a dropped stream, but give up for good on an error response, which is what
// Tailscale sends while the gateway restarts. So find out why, and try again unless access is gone.
async function retry() {
  await new Promise((r) => setTimeout(r, 3000));
  const res = await fetch(location.pathname).catch(() => null);
  if (res?.status === 403 || res?.status === 404) return ended();
  if (res?.ok) watch(); else retry();
}

let first = true;
function watch() {
  const es = new EventSource(`/api/c/${id}`);
  const on = (type, fn) => es.addEventListener(type, (e) => fn(JSON.parse(e.data)));
  on('snapshot', (s) => {
    const stick = first || atEnd();
    nodes.clear();
    main.replaceChildren();
    if (s.trimmed) main.append(el('p', 'muted', 'Earlier activity isn’t shown.'));
    s.items.forEach(show);
    if (!s.items.length) {
      const p = el('p', 'muted', 'Nothing has happened yet. New activity appears here.');
      p.id = 'empty';
      main.append(p);
    }
    setTitle(s.title);
    setPorts(s.ports);
    setState({ status: s.status, online: s.online, connected: true });
    if (stick) toEnd();
    first = false;
  });
  on('item', (item) => follow(() => show(item)));
  on('status', (status) => setState({ status }));
  on('online', (online) => setState({ online }));
  on('title', setTitle);
  on('ports', setPorts);
  on('revoked', () => { es.close(); ended(); });
  es.onopen = () => setState({ connected: true });
  es.onerror = () => {
    setState({ connected: false });
    if (es.readyState === EventSource.CLOSED) retry();
  };
}

const res = await fetch('/api/me').catch(() => null);
if (!res?.ok) {
  setTitle('Can’t load this page');
  main.append(el('p', '', res ? await res.text() : 'The factory isn’t responding. Reload to try again.'));
} else {
  const me = await res.json();
  if (id) {
    $('who').textContent = `Watching as ${me.login}. You can read along but not send messages.`;
    watch();
  } else {
    setTitle('Conversations shared with you');
    $('who').textContent = `Signed in as ${me.login}`;
    const ul = el('ul', 'list');
    for (const c of me.conversations) {
      const li = el('li'), a = el('a', '', c.title ?? `Conversation ${c.id.slice(0, 8)} (not available right now)`);
      a.href = `/c/${c.id}`;
      li.append(a);
      ul.append(li);
    }
    main.append(ul);
  }
}
