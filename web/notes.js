// Scratchpad keeps drafts in memory until the title or body has content.
import {newID} from './store.js';
function element(tag, cls, value) {
  const node = document.createElement(tag);
  if (cls) node.className = cls;
  if (value !== undefined) node.textContent = value;
  return node;
}

function button(label, run, className = 'note-button') {
  const b = element('button', className, label);
  b.type = 'button';
  b.addEventListener('click', run);
  return b;
}

function newDraft() {
  return {id: newID(), title: '', body: '', pinned: false,
    createdAt: new Date().toISOString(), updatedAt: new Date().toISOString(), versions: []};
}

function byRecency(a, b) {
  return Number(b.pinned) - Number(a.pinned) || b.updatedAt.localeCompare(a.updatedAt);
}

function noteDate(value) {
  return new Date(value).toLocaleString(undefined, {month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit'});
}

function recordVersion(previous, current, kind) {
  const oldVersions = previous?.versions || [];
  const versions = [...oldVersions];
  if (!versions.length && previous) {
    versions.push({title: previous.title, body: previous.body, at: previous.updatedAt, kind: 'created'});
  }
  const entry = {title: current.title, body: current.body, at: current.updatedAt, kind: versions.length ? kind : 'created'};
  const last = versions.at(-1);
  if (last?.kind === kind && kind !== 'restored' && Date.parse(entry.at) - Date.parse(last.at) < 600000) {
    versions.pop();
  }
  const tail = versions.at(-1);
  if (tail?.title !== current.title || tail?.body !== current.body) versions.push(entry);
  return versions.length > 50 ? [versions[0], ...versions.slice(-49)] : versions;
}

export function mountNotes(host, api) {
  const root = element('section', 'notes-page');
  host.replaceChildren(root);
  const drafts = new Map();
  const tabs = [];
  let active = null;
  let search = '';
  let selected = null;
  let modal = null;
  let editorBody = null;
  let status = null;
  let actions = null;
  let disposed = false;
  const all = () => api.read().notes || [];
  const get = id => all().find(n => n.id === id) || drafts.get(id);

  function tryChange(mutation, failure) {
    try {
      api.change(mutation);
      return true;
    } catch {
      api.toast(failure);
      return false;
    }
  }

  function showDialog(title, describe, fill) {
    if (modal) modal.close();
    const d = element('dialog', 'note-dialog');
    modal = d;
    const heading = element('h2', '', title);
    const id = 'scratchpad-dialog-title';
    heading.id = id;
    d.setAttribute('aria-labelledby', id);
    d.append(heading);
    if (describe) d.append(element('p', '', describe));
    fill(d);
    root.append(d);
    d.addEventListener('close', () => { d.remove(); if (modal === d) modal = null; });
    d.showModal();
  }

  function removeNote(id) {
    showDialog('Delete note?', 'This removes the note and its saved versions from this Mac.', d => {
      const buttons = element('div', 'note-dialog-actions');
      buttons.append(button('Cancel', () => d.close()), button('Delete note', () => {
        if (!tryChange(s => { s.notes = s.notes.filter(n => n.id !== id); }, 'Could not delete the note.')) return;
        d.close();
        drafts.delete(id);
        const i = tabs.indexOf(id);
        if (i !== -1) tabs.splice(i, 1);
        if (active === id) active = tabs[Math.max(0, i - 1)] || null;
        selected = null;
        api.toast('Note deleted');
        render();
      }, 'note-destructive'));
      d.append(buttons);
    });
  }

  function togglePin(id) {
    if (!tryChange(s => {
      const note = s.notes.find(n => n.id === id);
      if (note) note.pinned = !note.pinned;
    }, 'Could not update pin.')) return;
    selected = id;
    render();
    root.querySelector('[data-open-id="' + id + '"]')?.focus();
  }

  function save(note, kind = 'typed') {
    const previous = all().find(n => n.id === note.id);
    if (!previous && !note.title.trim() && !note.body.trim()) return true;
    if (previous && previous.title === note.title && previous.body === note.body) return true;
    const next = {...note, updatedAt: new Date().toISOString()};
    next.versions = recordVersion(previous, next, kind);
    const ok = tryChange(s => {
      const i = s.notes.findIndex(n => n.id === note.id);
      if (i < 0) s.notes.unshift(next);
      else s.notes[i] = next;
    }, 'Could not save the note. Keep the editor open and try again.');
    if (status) status.textContent = ok ? 'Saved locally' : 'Save failed';
    if (ok) {
      drafts.delete(next.id);
      const tab = root.querySelector('[data-tab-id="' + next.id + '"]');
      if (tab) { tab.textContent = next.title || 'Untitled'; tab.title = tab.textContent; }
      if (actions) actions.hidden = false;
    }
    return ok;
  }

  function flush() {
    if (!active || !editorBody) return true;
    const original = get(active);
    if (!original) return false;
    return save({...original, body: editorBody.value,
      title: root.querySelector('.note-title').value});
  }

  function closeTab() {
    if (!active || !flush()) return;
    const i = tabs.indexOf(active);
    drafts.delete(active);
    tabs.splice(i, 1);
    active = tabs[Math.max(i - 1, 0)] || null;
    render();
  }

  function openNote(id) {
    if (active && !flush()) return;
    if (!id && tabs.length >= 5) return;
    if (!id) {
      const draft = newDraft();
      id = draft.id;
      drafts.set(id, draft);
    }
    const i = tabs.indexOf(id);
    if (i === -1 && tabs.length >= 5) {
      // The single-window rebuild can still open an existing note at the tab limit.
      const old = tabs.pop();
      drafts.delete(old);
    }
    if (i === -1) tabs.push(id);
    active = id;
    render();
    editorBody.focus();
  }

  function history(noteId) {
    if (!flush()) return;
    const note = get(noteId);
    showDialog('Version history', '', d => {
      const list = element('div', 'note-versions');
      [...note.versions].reverse().forEach((v, i) => {
        const item = button('', () => {
          if (!save({...get(noteId), title: v.title, body: v.body}, 'restored')) return;
          d.close();
          render();
          api.toast('Version restored');
        }, 'note-version');
        item.disabled = i === 0;
        item.append(element('strong', '', v.title || 'Untitled'),
          element('span', '', (i === 0 ? 'Current · ' : '') + noteDate(v.at)),
          element('small', '', v.body.slice(0, 100)));
        list.append(item);
      });
      d.append(list, button('Done', () => d.close()));
    });
  }

  function renderList() {
    const h = element('header', 'notes-heading');
    h.append(element('h1', '', 'Scratchpad'));
    const add = button('+', () => openNote(null), 'note-primary note-add');
    add.setAttribute('aria-label','New note');
    add.title = 'New note (⌘N)';
    h.append(add);
    const field = element('input', 'notes-search');
    field.type = 'search';
    field.placeholder = 'Search notes';
    field.setAttribute('aria-label','Search notes');
    field.value = search;
    const list = element('div', 'note-cards');

    function cards() {
      list.replaceChildren();
      const query = search.trim().toLocaleLowerCase();
      const notes = all().filter(n => n.body.toLocaleLowerCase().includes(query)).sort(byRecency);
      if (!notes.length) {
        const empty = element('div', 'note-empty');
        empty.append(element('span', 'note-empty-glyph', '▤'), element('h2', '', query ? 'No matching notes' : 'No notes yet'));
        if (!query) empty.append(button('Create a note', () => openNote(null)));
        list.append(empty);
      }
      for (const n of notes) {
        const card = element('article', 'note-card');
        const open = button('', () => openNote(n.id), 'note-open');
        open.dataset.openId = n.id;
        open.setAttribute('aria-label', 'Open ' + (n.title || 'Untitled'));
        open.addEventListener('focus', () => { selected = n.id; });
        const meta = element('span', 'note-meta', (n.pinned ? 'Pinned · ' : '') + noteDate(n.updatedAt));
        open.append(meta, element('strong', '', n.title || 'Untitled'), element('span', 'note-excerpt', n.body || ''));
        const tools = element('div', 'note-card-actions');
        tools.append(button('Edit', () => openNote(n.id)),button(n.pinned ? 'Unpin' : 'Pin', () => togglePin(n.id)),button('Delete', () => removeNote(n.id)));
        card.append(open, tools);
        list.append(card);
      }
    }

    field.addEventListener('input', () => { search = field.value; cards(); });
    root.append(h, field, list);
    cards();
  }

  function insertAtCursor(event) {
    if (!active || !editorBody || disposed || document.activeElement !== editorBody || typeof event.detail?.text !== 'string') return;
    const field = editorBody;
    field.setRangeText(event.detail.text, field.selectionStart, field.selectionEnd, 'end');
    const stored = save({...get(active), title: root.querySelector('.note-title').value, body: field.value}, 'dictated');
    if (stored) event.preventDefault();
    field.focus();
  }

  function renderEditor() {
    const note = get(active);
    const strip = element('div', 'note-tabs');
    strip.setAttribute('aria-label', 'Open notes');
    const back = button('‹', () => {
      if (!flush()) return;
      drafts.clear();
      tabs.length = 0;
      active = null;
      render();
    },'note-toolbar-icon');
    back.setAttribute('aria-label','All notes');back.title='All notes';
    const left = element('header', 'note-editor-bar');
    left.append(back);
    for (const id of tabs.length>1?tabs:[]) {
      const tab = button(get(id)?.title || 'Untitled', () => openNote(id), 'note-tab');
      tab.dataset.tabId = id;
      tab.title = tab.textContent;
      tab.setAttribute('aria-pressed', String(active === id));
      strip.append(tab);
    }
    const plus = button('+', () => openNote(null),'note-toolbar-icon');
    plus.setAttribute('aria-label','New note');plus.title='New note';
    plus.disabled = tabs.length >= 5;
    const close = button('×', closeTab,'note-toolbar-icon');
    close.setAttribute('aria-label','Close current tab');
    if(tabs.length>1)strip.append(close);
    left.append(strip,plus);
    const title = element('input', 'note-title');
    title.maxLength = 100;
    title.setAttribute('aria-label','Note title');
    title.placeholder = 'Untitled';
    title.value = note.title;
    editorBody = element('textarea', 'note-body');
    editorBody.setAttribute('aria-label','Note text');
    editorBody.placeholder = 'Start writing or dictate a note…';
    editorBody.value = note.body;
    const onChange = () => save({...get(active), title: title.value, body: editorBody.value});
    title.addEventListener('input', onChange);
    editorBody.addEventListener('input', onChange);
    actions = element('div', 'note-editor-actions');
    actions.hidden = !all().some(n => n.id === active);
    const menu=element('div','note-more-menu');menu.hidden=true;
    const more=button('•••',()=>{menu.hidden=!menu.hidden;more.setAttribute('aria-expanded',String(!menu.hidden));},'note-toolbar-icon');
    more.setAttribute('aria-label','Note options');more.setAttribute('aria-expanded','false');more.title='Note options';
    menu.append(button('Copy', async () => {
      menu.hidden=true;more.setAttribute('aria-expanded','false');
      try {await api.copy(editorBody.value); api.toast('Note copied');}
      catch {api.toast('Copy failed');}
    }),button('Version history', () => {menu.hidden=true;history(active);}),button('Delete', () => {menu.hidden=true;removeNote(active);}));
    actions.append(more,menu);
    const footer = element('footer', 'note-footer');
    status = element('span','note-save-status', actions.hidden ? 'Draft' : 'Saved locally');
    footer.append(status, actions);
    root.append(left, title, editorBody, footer);
  }

  function render() {
    if (modal) modal.close();
    root.replaceChildren();
    editorBody = status = actions = null;
    root.classList.toggle('note-editing', Boolean(active));
    if (active) renderEditor();
    else renderList();
  }

  function keydown(event) {
    if (disposed || modal || document.querySelector('dialog[open]')) return;
    const key = event.key.toLowerCase();
    const command = event.metaKey || event.ctrlKey;
    const editable = event.target.closest?.('input,textarea,[contenteditable=true]');
    if (active && command && key === 'w') { event.preventDefault(); closeTab(); return; }
    if (active && command && key === 't') { event.preventDefault(); openNote(null); return; }
    if (active || editable || event.altKey || event.shiftKey) return;
    if ((!command && key === 'c') || (command && key === 'n')) {event.preventDefault(); openNote(null); return;}
    if ((!command && key === '/') || (command && key === 'f')) {
      event.preventDefault(); root.querySelector('.notes-search').focus(); return;
    }
    const buttons = [...root.querySelectorAll('[data-open-id]')];
    const i = buttons.findIndex(b => b.dataset.openId === selected);
    if (command || !buttons.length) return;
    if (['j','k','arrowdown','arrowup'].includes(key)) {
      event.preventDefault();
      const forward = key === 'j' || key === 'arrowdown';
      buttons[Math.max(0,Math.min(buttons.length - 1, i + (forward ? 1 : -1)))].focus();
    }
  }

  // Open directly to the writing surface, even when there are no saved notes.
  const recent=all().slice().sort(byRecency)[0];
  openNote(recent?.id||null);
  window.addEventListener('keydown', keydown);
  window.addEventListener('scratchpad-transcript', insertAtCursor);
  return () => {
    disposed = true;
    window.removeEventListener('keydown', keydown);
    window.removeEventListener('scratchpad-transcript', insertAtCursor);
    if (modal) modal.close();
  };
}
