export function initialState() {
  return {
    version: 1, revision: 0, setup: 0,
    settings: {name: '', locale: 'en-US', showBar: true, saveHistory: true, style: 'formal', functionKey: false},
    history: [], dictionary: [], snippets: [], notes: []
  };
}

// WKWebView's bundled custom URL scheme may not expose randomUUID().
export function newID() {
  if (typeof crypto.randomUUID === 'function') return crypto.randomUUID();
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  const hex = Array.from(bytes, n => n.toString(16).padStart(2, '0')).join('');
  return `${hex.slice(0,8)}-${hex.slice(8,12)}-${hex.slice(12,16)}-${hex.slice(16,20)}-${hex.slice(20)}`;
}

function validate(s) {
  if (!s || s.version !== 1 || !Number.isSafeInteger(s.revision) || s.revision < 0 ||
      !Number.isInteger(s.setup) || s.setup < 0 || s.setup > 2 || !s.settings ||
      !['history','dictionary','snippets','notes'].every(key => Array.isArray(s[key]))) {
    throw new Error('The saved profile has an unsupported format. Its contents were preserved.');
  }
  return s;
}

export function createStore(driver) {
  const load = () => {
    const saved = driver.load();
    return saved === null ? initialState() : validate(JSON.parse(saved));
  };
  let state = load();
  return {
    read: () => structuredClone(state),
    reload: () => { state = load(); return structuredClone(state); },
    change(update) {
      state = load();
      const draft = structuredClone(state);
      update(draft);
      draft.revision = state.revision + 1;
      validate(draft);
      driver.save(JSON.stringify(draft), state.revision);
      state = draft;
    }
  };
}

// Spoken replacements are literal. Long phrases take precedence and a
// replacement is never scanned again, so two user rules cannot form a loop.
export function formatTranscript(raw, state) {
  const rules = new Map();
  for (const entry of state.dictionary) {
    const spoken = (entry.from || entry.word || '').trim();
    if (spoken && entry.word) rules.set(spoken.toLowerCase(), entry.word);
  }
  for (const entry of state.snippets) {
    if (entry.trigger && entry.expansion) rules.set(entry.trigger.trim().toLowerCase(), entry.expansion);
  }
  const text = raw.trim();
  if (!text) return '';
  const keys = [...rules.keys()].filter(Boolean).sort((a,b) => b.length - a.length);
  const escape = s => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  // Keep snippet expansions verbatim, including internal line breaks.
  const chunks = [];
  let at = 0;
  if (keys.length) {
    const pattern = new RegExp('(^|[^\\p{L}\\p{N}_])(' + keys.map(escape).join('|') + ')(?=$|[^\\p{L}\\p{N}_])', 'giu');
    for (const match of text.matchAll(pattern)) {
      const start = match.index + match[1].length;
      chunks.push({s:text.slice(at,start)}, {s:rules.get(match[2].toLowerCase()) ?? match[2], literal:true});
      at = start + match[2].length;
    }
  }
  chunks.push({s:text.slice(at)});
  const style = state.settings.style;
  for (const chunk of chunks) {
    if (!chunk.literal && style === 'very-casual') chunk.s = chunk.s.toLowerCase();
  }
  const last = chunks.at(-1);
  if (style === 'casual' || style === 'very-casual') last.s = last.s.replace(/\.$/, '');
  if (style === 'excited' && last.s) last.s = last.s.replace(/\.?$/, match => /[!?]$/.test(last.s) ? match : '!');
  return chunks.map(c=>c.s).join('');
}

export function commitTranscript(store, raw, durationMs, now = new Date()) {
  const state = store.read();
  const text = formatTranscript(raw, state);
  if (text && state.settings.saveHistory) {
    store.change(s => s.history.unshift({id: newID(), text,
      createdAt: now.toISOString(), durationMs: Math.max(0, Math.round(durationMs))}));
  }
  return text;
}
