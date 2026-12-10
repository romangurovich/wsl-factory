// Turns Agent Canvas events into what a guest may see. Anything not handled here is dropped:
// system prompts, agent settings, tool output, file contents and full state never leave this file.

const MAX_TEXT = 20_000;
const MAX_STEP = 200;
const STATUSES = new Set(['idle', 'running', 'paused', 'waiting_for_confirmation', 'finished', 'error', 'stuck']);

const str = (v) => (typeof v === 'string' ? v : '');
const clip = (s, n) => (s.length > n ? `${s.slice(0, n)}…` : s);
// Tool titles can hold a whole script; guests get its first line.
const firstLine = (s) => clip(str(s).trim().split('\n', 1)[0].trim(), MAX_STEP);

function contentText(content) {
  if (typeof content === 'string') return content;
  if (!Array.isArray(content)) return '';
  return content.map((c) => (c?.type === 'text' ? str(c.text) : c?.type === 'image' ? '[image]' : '')).filter(Boolean).join('\n');
}

// Events carry the sandbox's clock without an offset, and sandboxes run in UTC.
function isoTime(t) {
  const s = str(t);
  const d = new Date(/(Z|[+-]\d\d:?\d\d)$/.test(s) ? s : `${s}Z`);
  return Number.isNaN(d.getTime()) ? null : d.toISOString();
}

/** -> array of { item } | { status } | { done: { key, state } } */
export function toGuest(e) {
  const at = isoTime(e?.timestamp);
  const say = (who, text, key = str(e.id)) => {
    const t = clip(text.trim(), MAX_TEXT);
    return t ? [{ item: { key, who, at, text: t } }] : [];
  };
  switch (e?.kind) {
    case 'MessageEvent':
      if (e.source !== 'user' && e.source !== 'agent') return [];
      return say(e.source, contentText(e.llm_message?.content));
    case 'ACPToolCallEvent': {
      const state = e.is_error || e.status === 'failed' ? 'failed' : e.status === 'completed' ? 'done' : 'running';
      return [{ item: { key: `tool:${str(e.tool_call_id) || e.id}`, who: 'step', at, text: firstLine(e.title) || 'Tool call', state } }];
    }
    case 'ActionEvent': {
      const a = e.action ?? {};
      const thought = say('agent', contentText(e.thought), `${e.id}:thought`);
      if (a.kind === 'FinishAction') return [...thought, ...say('agent', str(a.message))];
      const detail = firstLine(a.command) || firstLine(a.path);
      const text = [firstLine(e.tool_name) || 'Tool call', detail].filter(Boolean).join(': ');
      return [...thought, { item: { key: `tool:${str(e.tool_call_id) || e.id}`, who: 'step', at, text, state: 'running' } }];
    }
    case 'ObservationEvent':
      return [{ done: { key: `tool:${str(e.tool_call_id)}`, state: e.observation?.is_error ? 'failed' : 'done' } }];
    case 'ConversationStateUpdateEvent':
      return e.key === 'execution_status' && STATUSES.has(e.value) ? [{ status: e.value }] : [];
    default:
      return [];
  }
}

/** The guest's view of one conversation, built up event by event. */
export class Timeline {
  constructor(max = 1000) {
    this.max = max;
    this.items = new Map();
    this.status = null;
    this.trimmed = false;
    this.lastAgentText = '';
  }

  /** Apply one event; returns the changes to send to viewers who are already connected. */
  add(event) {
    const out = [];
    for (const c of toGuest(event)) {
      if (c.status) {
        if (c.status !== this.status) out.push({ status: (this.status = c.status) });
      } else if (c.done) {
        const old = this.items.get(c.done.key);
        if (old && old.state !== c.done.state) out.push({ item: this.#set({ ...old, state: c.done.state }) });
      } else {
        // The finish action usually repeats the agent's last message.
        if (c.item.who === 'agent' && c.item.text === this.lastAgentText) continue;
        if (c.item.who === 'agent') this.lastAgentText = c.item.text;
        if (c.item.who === 'user') this.lastAgentText = '';
        const old = this.items.get(c.item.key);
        out.push({ item: this.#set(old ? { ...c.item, at: old.at } : c.item) });
      }
    }
    return out;
  }

  #set(item) {
    this.items.set(item.key, item);
    while (this.items.size > this.max) {
      this.items.delete(this.items.keys().next().value);
      this.trimmed = true;
    }
    return item;
  }
}
