import {parseCatalogFile, availableImports} from './catalog-import.js';
import {newID} from './store.js';

// The two personal libraries share their navigation, row actions and editor.
function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function button(label, className, action) {
  const node = element('button', className, label);
  node.type = 'button';
  node.addEventListener('click', action);
  return node;
}

const trim = value => value.replace(/^[\s\u200B-\u200D\uFEFF]+|[\s\u200B-\u200D\uFEFF]+$/gu, '');
const validTrigger = value => /[\p{L}\p{N}]/u.test(value);
const triggerOf = entry => entry.trigger ?? (entry.from || entry.word);

export function mountCatalog(host, kind, api) {
  const isWord = kind === 'dictionary';
  const title = isWord ? 'Dictionary' : 'Snippets';
  const noun = isWord ? 'word' : 'snippet';
  const tabs = ['All', 'Personal', 'Shared with team'];
  let tab = 0, query = '', searchOpen = false, dialog = null;
  const selected = new Set();
  let anchor = null;
  let visible = [];

  const page = element('section', 'cat-page');
  page.setAttribute('aria-label', title);
  const top = element('header', 'cat-header');
  const add = button('+  Add new', 'cat-button cat-primary', () => edit());
  const importButton = button('Import', 'cat-button', () => importFile());
  const topButtons = element('div', 'cat-actions');
  topButtons.append(importButton, add);
  top.append(element('h1', '', title), topButtons);
  const intro = element('section', isWord ? 'cat-hero cat-dictionary' : 'cat-hero cat-snippets');
  const heroText = element('div', 'cat-hero-text');
  heroText.append(element('h2', '', isWord ? 'Flow speaks the way you speak' : 'Say it once. Type it anywhere.'),
    element('p', '', isWord ? 'Teach Flow the names, terms and phrases you use every day.'
      : 'Create a short spoken phrase for a longer piece of text.'),
    button('Add new ' + noun, 'cat-button cat-primary', () => edit()));
  const art = element('div', 'cat-art');
  art.setAttribute('aria-hidden','true');
  if (isWord) {
    art.append(element('span', 'cat-art-field', 'Add a word…'));
    const chips = element('div','cat-art-chips');
    for (const example of ['FlowDesk','Kaito','Figma','Luma','FigJam']) chips.append(element('span','',example));
    art.append(chips);
  } else {
    const wave = element('span','cat-wave');
    for (const height of [5,12,7,17,10,21,15,6,13,8,17,9]) {
      const bar = element('i'); bar.style.height = height + 'px'; wave.append(bar);
    }
    art.append(wave,element('span','cat-art-bubble','Thanks for reaching out!'));
  }
  intro.append(heroText,art);
  const controls = element('div', 'cat-controls');
  const tabStrip = element('div', 'cat-tabs');
  tabStrip.setAttribute('role', 'tablist');
  const tabButtons = tabs.map((name, index) => {
    const t = button(name, 'cat-tab', () => switchTab(index));
    t.setAttribute('role', 'tab');
    tabStrip.append(t);
    return t;
  });
  const actions = element('div', 'cat-actions');
  controls.append(tabStrip, actions);
  const list = element('div', 'cat-list');
  const search = element('input', 'cat-search');
  search.type = 'search';
  search.placeholder = 'Search ' + title.toLowerCase();
  search.setAttribute('aria-label', search.placeholder);
  search.addEventListener('input', () => {
    query = search.value;
    intro.hidden = tab === 2 || Boolean(query);
    selected.clear();
    drawList();
  });
  search.addEventListener('keydown', event => {
    if (event.key === 'Escape') {
      event.preventDefault();
      event.stopPropagation();
      query = search.value = '';
      searchOpen = false;
      draw();
      actions.querySelector('button')?.focus();
    }
  });
  page.append(top, controls, intro, list);
  host.replaceChildren(page);

  function switchTab(index) {
    tab = index;
    selected.clear();
    anchor = null;
    query = search.value = '';
    searchOpen = false;
    draw();
    tabButtons[tab].focus();
  }

  function openSearch() {
    searchOpen = true;
    selected.clear();
    draw();
    search.focus();
  }

  function closeEditor() {
    dialog?.close();
  }

  function createDialog(heading, opener) {
    const box = element('dialog', 'cat-dialog');
    const h = element('h2', '', heading);
    h.id = 'cat-dialog-heading';
    box.setAttribute('aria-labelledby', h.id);
    box.append(h);
    const error = element('p', 'cat-error');
    error.setAttribute('role', 'alert');
    const form = element('form', 'cat-form');
    const footer = element('div', 'cat-footer');
    const back = button('Cancel', 'cat-button', closeEditor);
    footer.append(back);
    form.append(error, footer);
    box.append(form);
    box.addEventListener('close', () => {
      box.remove();
      dialog = null;
      (opener?.isConnected ? opener : add).focus();
    }, {once: true});
    page.append(box);
    dialog = box;
    return {box, form, error, footer};
  }

  function field(form, label, value, max, multiline = false) {
    const wrapper = element('label', 'cat-field');
    const input = element(multiline ? 'textarea' : 'input');
    input.value = value || '';
    input.maxLength = max;
    if (multiline) input.rows = 5;
    wrapper.append(element('span', '', label), input);
    form.insertBefore(wrapper, form.querySelector('.cat-error'));
    return {input, wrapper};
  }

  function edit(entry) {
    if (dialog || tab === 2) return;
    const editing = Boolean(entry);
    const correction = Boolean(entry?.from);
    const heading = editing ? 'Edit ' + (correction ? 'replacement' : noun) : 'Add new ' + noun;
    const {box, form, error, footer} = createDialog(heading, document.activeElement);
    const first = field(form, isWord ? (correction ? 'Correct spelling' : 'Word') : 'Snippet',
      isWord ? entry?.word : entry?.trigger, 60);
    const second = field(form, isWord ? 'Misspelling' : 'Expansion',
      isWord ? entry?.from : entry?.expansion, isWord ? 60 : 4000, !isWord);
    second.wrapper.hidden = isWord && !correction;
    if (isWord && !editing) {
      const toggleLabel = element('label', 'cat-toggle');
      const toggle = element('input');
      toggle.type = 'checkbox';
      toggleLabel.append(toggle, 'Correct a misspelling');
      form.insertBefore(toggleLabel, second.wrapper);
      toggle.addEventListener('change', () => {
        second.wrapper.hidden = !toggle.checked;
        validate();
      });
    }
    if (correction) form.insertBefore(second.wrapper, first.wrapper);
    const save = element('button', 'cat-button cat-primary', editing ? 'Save changes' : 'Add ' + noun);
    save.type = 'submit';
    footer.append(save);
    function validate() {
      save.disabled = isWord && (second.wrapper.hidden
        ? !validTrigger(first.input.value)
        : !validTrigger(second.input.value) || !trim(first.input.value));
    }
    form.addEventListener('input', validate);
    validate();
    form.addEventListener('keydown', event => {
      if (!isWord && event.key === 'Enter') {
        if (event.metaKey || event.ctrlKey) {
          event.preventDefault();
          form.requestSubmit();
        } else if (event.target === first.input) event.preventDefault();
      }
    });
    form.addEventListener('submit', event => {
      event.preventDefault();
      const a = trim(first.input.value);
      const b = isWord ? (second.wrapper.hidden ? '' : trim(second.input.value)) : second.input.value;
      if (!isWord && (!validTrigger(a) || !trim(b))) {
        error.textContent = 'Enter a snippet and its expansion.';
        return;
      }
      const next = isWord ? {word: a, from: b} : {trigger: a, expansion: b};
      try {
        api.change(state => {
          if (entry && Object.entries(next).every(([key, val]) => (entry[key] || '') === val))
            throw new Error('No changes made');
          const trigger = triggerOf(next);
          const conflict = [...state.dictionary, ...state.snippets].find(other =>
            other.id !== entry?.id && trim(triggerOf(other)).toLowerCase() === trigger.toLowerCase());
          const upgrade = !editing && isWord && b && conflict?.word && !conflict.from;
          if (conflict && !upgrade) throw new Error('An entry with this trigger already exists.');
          const id = entry?.id || (upgrade ? conflict.id : newID());
          state[kind] = [{...(entry || (upgrade ? conflict : {})), ...next, id, updatedAt: Date.now()},
            ...state[kind].filter(row => row.id !== id)];
        });
        closeEditor();
        draw();
        api.toast(editing ? 'Changes saved' : (isWord ? 'Word added' : 'Snippet added'));
      } catch (exception) {
        error.textContent = exception.message || 'Could not save. Try again.';
      }
    });
    box.showModal();
    first.input.focus();
  }

  function remove(ids) {
    if (dialog || !ids.length) return;
    const many = ids.length > 1;
    const {box, form, error, footer} = createDialog(
      many ? 'Delete ' + ids.length + ' entries?' : 'Delete ' + noun + '?', document.activeElement);
    form.prepend(element('p', 'cat-prompt', many ? 'These entries will be removed from your library.'
      : 'This entry will be removed from your library.'));
    const confirm = element('button', 'cat-button cat-danger', many ? 'Delete' : 'Yes, delete it');
    confirm.type = 'submit';
    footer.append(confirm);
    form.addEventListener('submit', event => {
      event.preventDefault();
      try {
        api.change(s => { s[kind] = s[kind].filter(item => !ids.includes(item.id)); });
        ids.forEach(id => selected.delete(id));
        closeEditor();
        draw();
        api.toast(many ? 'Entries deleted' : (isWord ? 'Word deleted' : 'Snippet deleted'));
      } catch (exception) { error.textContent = exception.message || 'Could not delete. Try again.'; }
    });
    box.showModal();
    footer.firstChild.focus();
  }

  function select(entry, event) {
    const wasOnly = selected.size === 1 && selected.has(entry.id);
    if (event.shiftKey && anchor) {
      const start = visible.findIndex(item => item.id === anchor);
      const end = visible.indexOf(entry);
      if (!(event.metaKey || event.ctrlKey)) selected.clear();
      visible.slice(Math.min(start, end), Math.max(start, end) + 1).forEach(item => selected.add(item.id));
    } else if (event.metaKey || event.ctrlKey) {
      if (selected.has(entry.id)) selected.delete(entry.id);
      else selected.add(entry.id);
      anchor = entry.id;
    } else {
      selected.clear();
      if (!wasOnly) selected.add(entry.id);
      anchor = entry.id;
    }
    draw();
    rowFor(entry.id)?.focus();
  }

  function rowFor(id) { return [...list.querySelectorAll('.cat-row')].find(n => n.dataset.id === id); }

  function drawList() {
    list.replaceChildren();
    const term = trim(query).toLocaleLowerCase();
    const source = tab === 2 ? [] : api.read()[kind];
    const sort = api.read().catalogOrder || 'Newest first';
    visible = source.filter(item => {
      const values = isWord ? [item.word, item.from] : [item.trigger, item.expansion];
      return values.some(value => (value || '').toLocaleLowerCase().includes(term));
    });
    if (sort === 'Alphabetical (A-Z)') visible.sort((a,b) => triggerOf(a).localeCompare(triggerOf(b)));
    else if (sort === 'Oldest first') visible.reverse();
    else if (sort === 'Starred first') visible.sort((a,b) => Number(!!b.starred) - Number(!!a.starred));
    list.classList.toggle('cat-has-rows', visible.length > 0);
    if (!visible.length) {
      const empty = element('div', 'cat-empty');
      if (term) empty.append(element('h3', '', 'No results found'), button('Clear search', 'cat-button', () => {
        search.value = query = ''; draw(); search.focus();
      }));
      else if (tab === 2) empty.append(element('h3', '', 'No shared ' + (isWord ? 'words' : 'snippets')),
        element('p', '', 'This library is stored on this Mac.'));
      else empty.append(element('h3', '', isWord ? 'Your personal dictionary' : 'Your personal snippets'),
        button('Add new ' + noun, 'cat-button', () => edit()));
      list.append(empty);
      return;
    }
    for (const item of visible) {
      const row = element('div', 'cat-row');
      row.dataset.id = item.id;
      row.classList.toggle('cat-selected', selected.has(item.id));
      row.tabIndex = 0;
      row.setAttribute('role', 'group');
      row.setAttribute('aria-label', triggerOf(item));
      const words = element('div', 'cat-copy');
      words.append(element('span', 'cat-name', triggerOf(item)));
      if (item.from || !isWord) words.append(element('span', 'cat-value', isWord ? '→  ' + item.word : item.expansion));
      if (item.imported) {
        const badge = element('span', 'cat-imported', '⇧');
        badge.title = 'Imported from file';
        badge.setAttribute('aria-label', badge.title);
        words.append(badge);
      }
      row.append(words);
      const actions = element('div', 'cat-row-actions');
      function rowAction(name, icon, action) {
        const b = button(icon, 'cat-icon', ev => { ev.stopPropagation(); action(); });
        b.setAttribute('aria-label', name);
        b.title = name;
        actions.append(b);
      }
      if (selected.size < 2 || !selected.has(item.id)) {
        if (isWord) rowAction(item.starred ? 'Unstar' : 'Star', item.starred ? '★' : '☆', () => {
          try {
            api.change(s => { const target = s[kind].find(row => row.id === item.id); if (target) target.starred = !target.starred; });
            draw(); rowFor(item.id)?.focus();
          } catch (exception) { api.toast(exception.message); }
        });
        rowAction('Edit', '✎', () => edit(item));
        rowAction('Delete', '×', () => remove([item.id]));
      }
      row.append(actions);
      row.addEventListener('click', event => select(item, event));
      list.append(row);
    }
  }

  function draw() {
    tabButtons.forEach((b,i) => b.setAttribute('aria-selected', String(i === tab)));
    add.disabled = importButton.disabled = tab === 2;
    intro.hidden = tab === 2 || Boolean(query);
    actions.replaceChildren();
    if (selected.size) {
      actions.append(button('Delete (' + selected.size + ')', 'cat-button', () => remove([...selected])));
    } else {
      const find = button('⌕', 'cat-icon cat-search-icon', openSearch);
      find.setAttribute('aria-label', 'Search');
      find.title = 'Search';
      actions.append(searchOpen ? search : find);
      const sort = element('select', 'cat-sort');
      sort.setAttribute('aria-label', 'Sort by');
      sort.title = 'Sort by';
      const choices = ['Newest first','Oldest first','Alphabetical (A-Z)'];
      if (isWord) choices.push('Starred first');
      for (const choice of choices) sort.append(new Option(choice, choice));
      sort.value = api.read().catalogOrder || 'Newest first';
      sort.addEventListener('change', () => {
        try { api.change(s => { s.catalogOrder = sort.value; }); drawList(); }
        catch (exception) { api.toast(exception.message); draw(); }
      });
      actions.append(sort);
    }
    drawList();
  }

  function keyboard(event) {
    if (event.defaultPrevented || dialog ||
        event.target.closest?.('input,textarea,select,[contenteditable=true],dialog')) return;
    const cmd = event.metaKey || event.ctrlKey;
    const key = event.key.toLowerCase();
    const row = event.target.closest?.('.cat-row');
    const position = row ? visible.findIndex(item => item.id === row.dataset.id) : -1;
    if ((cmd && key === 'f') || (!cmd && key === '/')) openSearch();
    else if ((cmd && key === 'n') || (!cmd && key === 'c')) edit();
    else if (cmd && key === 'backspace' && selected.size) remove([...selected]);
    else if (key === 'escape' && selected.size) { selected.clear(); draw(); }
    else if (key === 'enter' && row === event.target) edit(visible[position]);
    else if (!cmd && !event.altKey && ['arrowleft','arrowright'].includes(key))
      switchTab(Math.max(0, Math.min(2, tab + (key === 'arrowright' ? 1 : -1))));
    else if (!cmd && !event.altKey && ['arrowup','arrowdown','j','k'].includes(key) && visible.length) {
      const down = key === 'j' || key === 'arrowdown';
      const index = Math.max(0, Math.min(visible.length-1, position + (down ? 1 : -1)));
      if (event.shiftKey) { if (!anchor) anchor = visible[Math.max(0,position)].id; select(visible[index],event); }
      else rowFor(visible[index].id)?.focus();
    } else return;
    event.preventDefault();
  }
  function outside(event) {
    if (selected.size && !dialog && !event.target.closest('.cat-list,.cat-controls,.cat-dialog')) {
      selected.clear(); draw();
    }
  }
  document.addEventListener('keydown', keyboard);
  document.addEventListener('click', outside);
  draw();
  return () => {
    document.removeEventListener('keydown', keyboard);
    document.removeEventListener('click', outside);
    if (dialog?.open) dialog.close();
    page.remove();
  };
}
