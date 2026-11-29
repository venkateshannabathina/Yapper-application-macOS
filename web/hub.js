// All user text enters the page through textContent or form values.
function node(tag, cls, text) {
  const el = document.createElement(tag);
  if (cls) el.className = cls;
  if (text != null) el.textContent = text;
  return el;
}

function button(label, action, cls = 'hub-button') {
  const el = node('button', cls, label);
  el.type = 'button';
  el.addEventListener('click', action);
  return el;
}

function icon(name) {
  const paths = {
    search:'M21 21l-5-5m2-6a8 8 0 1 1-16 0 8 8 0 0 1 16 0',
    copy:'M8 8h12v13H8zM4 16H3V3h12v2',
    mic:'M9 5a3 3 0 0 1 6 0v6a3 3 0 1 1-6 0zm-4 6a7 7 0 0 0 14 0m-7 7v4m-4 0h8',
    clock:'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0m-9-5v5l3 2',
    words:'M4 5h16M4 11h13M4 17h9',speed:'M4 17a9 9 0 1 1 16 0m-8-4 4-4',
    fire:'M13 2c1 5-4 6-2 10 2 0 3-2 4-4 4 4 5 6 4 9-1 4-5 5-8 5-5-1-7-4-6-8 0-3 2-5 4-7 0 3 1 4 2 4-1-4 1-6 2-9',
    back:'m14 4-8 8 8 8'
  };
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('aria-hidden', 'true');
  const line = document.createElementNS(svg.namespaceURI, 'path');
  line.setAttribute('d', paths[name]);
  svg.append(line);
  return svg;
}

function iconButton(name, label, action) {
  const el = button('', action, 'hub-icon');
  el.append(icon(name));
  el.setAttribute('aria-label', label);
  el.title = label;
  return el;
}

function confirmChoice(host, title, body, yes, apply) {
  const dlg = node('dialog', 'hub-dialog');
  dlg.setAttribute('aria-label', title);
  const footer = node('div', 'hub-footer');
  const cancel = button('Cancel', () => dlg.close());
  cancel.autofocus = true;
  footer.append(cancel, button(yes, () => { if (apply()) dlg.close(); }, 'hub-button hub-danger'));
  dlg.append(node('h2', '', title), node('p', '', body), footer);
  dlg.addEventListener('click', e => {
    if (e.target === dlg) {
      const b = dlg.getBoundingClientRect();
      if (e.clientX < b.left || e.clientX > b.right || e.clientY < b.top || e.clientY > b.bottom) dlg.close();
    }
  });
  dlg.addEventListener('close', () => dlg.remove(), {once:true});
  host.append(dlg);
  dlg.showModal();
}

function commit(api, action) {
  try { api.change(action); return true; }
  catch (error) { api.toast(error.message || 'Could not save this change.'); return false; }
}

function dateLabel(time) {
  const date = new Date(time);
  const now = new Date();
  if (date.toDateString() === now.toDateString()) return 'Today';
  now.setDate(now.getDate() - 1);
  if (date.toDateString() === now.toDateString()) return 'Yesterday';
  return date.toLocaleDateString(undefined, {month:'long', day:'numeric', year:'numeric'});
}

function home(page, api, signal) {
  page.classList.add('hub-dictate');
  const activity = node('div', 'hub-activity');
  const search = node('input', 'hub-search');
  search.type = 'search';
  search.placeholder = 'Search transcripts';
  search.setAttribute('aria-label', 'Search transcripts');
  search.hidden = true;
  const openSearch = () => {
    search.hidden = false;
    searchToggle.setAttribute('aria-expanded','true');
    search.focus(); search.select();
  };
  const closeSearch = () => {
    search.value = '';
    search.hidden = true;
    searchToggle.setAttribute('aria-expanded','false');
    renderRows();
  };
  const searchToggle = iconButton('search', 'Search history', () => {
    if (!search.hidden && !search.value) closeSearch();
    else openSearch();
  });
  searchToggle.setAttribute('aria-expanded', 'false');
  activity.append(search, searchToggle);
  const list = node('div', 'hub-history');
  list.setAttribute('aria-label', 'Dictation history');
  list.setAttribute('role','region');
  page.append(activity, list);

  let menu;
  function closeMenu() { menu?.remove(); menu = null; }
  document.addEventListener('click', e => {
    if (menu && !menu.parentElement?.contains(e.target)) closeMenu();
  }, {signal});

  async function copyText(entry) {
    try { await api.copy(entry.text); api.toast('Transcript copied'); }
    catch { api.toast('Could not copy the transcript.'); }
  }
  function remove(entry) {
    closeMenu();
    confirmChoice(page, 'Are you sure you want to delete this transcript?', 'This removes the transcript from this device.', 'Yes, delete it', () => {
      if (!commit(api, s => { s.history = s.history.filter(item => item.id !== entry.id); })) return false;
      renderRows(); api.toast('Transcript deleted'); return true;
    });
  }
  function openMenu(controls, entry) {
    const reopen = menu?.parentElement !== controls;
    closeMenu();
    if (!reopen) return;
    menu = node('div', 'hub-menu');
    menu.append(button('Copy transcript', () => { closeMenu(); copyText(entry); }),
      button('Delete transcript', () => remove(entry)));
    controls.append(menu);
    menu.firstElementChild.focus();
  }

  function renderRows() {
    closeMenu();
    const {history, settings} = api.read();
    list.replaceChildren();
    searchToggle.disabled = !settings.saveHistory || history.length === 0;
    if (searchToggle.disabled && !search.hidden) {
      search.hidden = true; search.value = ''; searchToggle.setAttribute('aria-expanded','false');
    }
    const query = search.value.trim().toLocaleLowerCase();
    const matches = history.filter(entry => entry.text.toLocaleLowerCase().includes(query))
      .sort((a,b) => Date.parse(b.createdAt)-Date.parse(a.createdAt));
    if (!settings.saveHistory || !matches.length) {
      const empty = node('div', 'hub-empty');
      const label = !settings.saveHistory ? 'History disabled' : query ? 'No matching transcripts' : 'No dictations yet';
      const detail = !settings.saveHistory ? 'You turned off local history in Settings.' :
        query ? 'Try a different search.' : 'Your finished dictations will appear here.';
      empty.append(icon('clock'),node('strong','',label),node('p','',detail));
      list.append(empty); return;
    }
    let lastLabel, group;
    for (const entry of matches) {
      const label = dateLabel(entry.createdAt);
      if (label !== lastLabel) {
        group = node('div', 'hub-group');
        list.append(node('h3', 'hub-date', label), group);
        lastLabel = label;
      }
      const row = node('div', 'hub-row');
      const copy = button('', () => copyText(entry), 'hub-entry');
      copy.append(node('time','',new Date(entry.createdAt).toLocaleTimeString(undefined,{hour:'numeric',minute:'2-digit'})),node('span','',entry.text));
      const controls = node('div', 'hub-actions');
      const more = button('⋮', () => openMenu(controls, entry), 'hub-icon hub-more');
      more.setAttribute('aria-label','More options'); more.title = 'More options';
      controls.append(iconButton('copy','Copy transcript',() => copyText(entry)),more);
      row.append(copy,controls);
      row.addEventListener('contextmenu', e => { e.preventDefault(); openMenu(controls, entry); });
      group.append(row);
    }
  }
  function updateSpeech() {
    const {state} = api.speech();
    const active = state === 'recording', waiting = state === 'processing' || state === 'requesting';
    if (!active && !waiting) renderRows();
  }
  search.addEventListener('input', renderRows);
  search.addEventListener('keydown', e => {
    if (e.key === 'Escape') { e.preventDefault(); closeSearch(); searchToggle.focus(); }
  });
  window.addEventListener('keydown', e => {
    if (e.defaultPrevented || page.querySelector('dialog[open]')) return;
    if (menu) {
      if (e.key === 'Escape') { const trigger = menu.parentElement.querySelector('.hub-more'); closeMenu(); trigger.focus(); e.preventDefault(); }
      return;
    }
    if (e.target?.matches?.('input,textarea,select,[contenteditable="true"]') || e.altKey) return;
    if ((e.key === '/' || ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'f')) && !searchToggle.disabled) {
      e.preventDefault(); openSearch(); return;
    }
    if (e.metaKey || e.ctrlKey || e.shiftKey) return;
    const keys = ['ArrowDown','j','ArrowUp','k'];
    if (keys.includes(e.key)) {
      const rows = [...list.querySelectorAll('.hub-entry')];
      if (!rows.length) return;
      const current = rows.indexOf(document.activeElement?.closest('.hub-row')?.querySelector('.hub-entry'));
      const delta = keys.indexOf(e.key)<2 ? 1 : -1;
      e.preventDefault(); rows[Math.min(rows.length-1,Math.max(0,current+delta))].focus();
    } else if (e.key === 'Escape' && list.contains(document.activeElement)) document.activeElement.blur();
  }, {signal});
  window.addEventListener('speechstate',updateSpeech,{signal});
  renderRows(); updateSpeech();
}

const languages = {'en-US':'English (United States)','en-IN':'English (India)','en-GB':'English (United Kingdom)',
  'hi-IN':'हिन्दी · Hindi','ja-JP':'日本語 · Japanese','fr-FR':'Français · French','de-DE':'Deutsch · German','es-ES':'Español · Spanish'};

function settings(page, api, signal) {
  page.classList.add('hub-settings');
  const pane = node('div','hub-settings-pane');
  page.append(pane);
  function row(label, hint, control) {
    const wrap = node('div','hub-pref-row'), body = node('div');
    body.append(node('strong','',label)); if (hint) body.append(node('p','',hint));
    wrap.append(body,control); pane.append(wrap);
  }
  function section(label) {pane.append(node('h2','hub-section-label',label));}
  function show() {
    pane.replaceChildren(node('h1','','Settings'));
    const state = api.read().settings;
    {
      section('Shortcuts');
      row('Push to talk','Hold the shortcut while speaking. Release it to finish.',node('kbd','hub-shortcut','⌃ ⌥ D'));
      const fn = button('',()=>{
        const next=!api.read().settings.functionKey;
        if(commit(api,s=>{s.settings.functionKey=next}))fn.setAttribute('aria-checked',String(next));
      },'hub-switch');
      fn.setAttribute('role','switch');fn.setAttribute('aria-label','Use Fn key');
      fn.setAttribute('aria-checked',String(!!state.functionKey));
      row('Use Fn key','Optional push-to-talk. Quit Wispr Flow first to avoid shortcut conflicts.',fn);
      row('Hands-free','Press again to stop.',node('kbd','hub-shortcut','⌃ ⌥ ⇧ D'));
      if (api.permissions) {
        section('Permissions');
        const access = button('Allow Accessibility…',()=>api.requestAccessibility());
        const monitor = button('Allow Input Monitoring…',()=>api.requestInputMonitoring());
        const permissionRow = node('div','hub-pref-row');
        const permissionText = node('div');
        const permissionHint = node('p');
        permissionText.append(node('strong','','Insert into other apps'),permissionHint);
        permissionRow.append(permissionText,access); pane.append(permissionRow);
        row('Fn key permissions','Input Monitoring may be needed to detect Fn while another app receives keyboard input.',monitor);
        const updatePermissions=()=>{
          const {accessibility,inputMonitoring}=api.permissions();
          permissionHint.textContent=accessibility?'Accessibility granted. The current app stays in focus.':'Accessibility is required for automatic insertion.';
          access.textContent=accessibility?'Granted':'Allow Accessibility…';
          access.disabled=accessibility;
          monitor.disabled=inputMonitoring; monitor.textContent=inputMonitoring?'Granted':'Allow Input Monitoring…';
        };
        updatePermissions();api.refreshPermissions();
        window.addEventListener('permissionsstate',updatePermissions,{signal});
        row('Test insertion','After clicking Test, focus an empty text field in another app within 5 seconds.',button('Test',()=>{api.testInsertion();api.toast('Focus an empty text field in another app now.');}));
      }
      section('Dictation');
      const select = node('select','hub-select');
      select.setAttribute('aria-label','Language');
      const entries = Object.entries(languages);
      if (state.locale && !Object.hasOwn(languages,state.locale)) entries.push([state.locale,state.locale]);
      for (const [code,label] of entries) select.add(new Option(label,code));
      select.value = state.locale;
      select.addEventListener('change',()=>{if(!commit(api,s=>{s.settings.locale=select.value;}))select.value=state.locale;});
      row('Language','Language used for new dictations.',select);
    }
    {
      const toggle = button('',()=>{
        const next = !api.read().settings.showBar;
        if (commit(api,s=>{s.settings.showBar=next;})) toggle.setAttribute('aria-checked',String(next));
      },'hub-switch');
      toggle.setAttribute('role','switch');toggle.setAttribute('aria-label','Show Flow Bar');
      toggle.setAttribute('aria-checked',String(state.showBar));
      row('Recording indicator','Show the floating indicator during dictation.',toggle);
    }
    {
      section('History');
      const select = node('select','hub-select');
      select.setAttribute('aria-label','Local data storage');
      select.add(new Option('Store data locally','store')); select.add(new Option('Never store data locally','never'));
      select.value = state.saveHistory ? 'store' : 'never';
      select.addEventListener('change',()=>{
        if(select.value === 'store') {
          if (!commit(api,s=>{s.settings.saveHistory=true;})) select.value='never';
          return;
        }
        select.value='store';
        confirmChoice(page,'Delete local dictation history?','Saved transcripts will be removed. New dictations will no longer appear in history.','Delete all data',()=>{
          if(!commit(api,s=>{s.settings.saveHistory=false;s.history=[];}))return false;
          select.value='never';api.toast('History disabled');return true;
        });
      });
      row('Local data storage','Choose whether to keep transcripts on this Mac.',select);
    }
  }
  show();
}

export function mountHub(host, page, api) {
  const section = node('section','hub-page');
  const ctl = new AbortController();
  host.replaceChildren(section);
  if (page === 'settings') settings(section,api,ctl.signal);
  else home(section,api,ctl.signal);
  return () => { ctl.abort(); section.querySelector('dialog[open]')?.close(); section.remove(); };
}
