import {createStore, commitTranscript} from './store.js';
import {mountHub} from './hub.js';
import {mountNotes} from './notes.js';

const native = window.webkit?.messageHandlers?.flow;
const send = (action, args = {}) => native?.postMessage({action, ...args});
const storeKey = 'FlowDesk.v1';
const content = document.getElementById('content');
const container = document.getElementById('app');
let page = '', cleanup = null, state = {state:'idle',message:''}, began = 0, ended = 0;
let lastText = '', toastTimer, store;
function toast(message) {
  const el = document.getElementById('toast');
  el.textContent = message;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { el.textContent = ''; }, 4000);
}
function bridge(op, args = {}) {
  const value = window.prompt('flowdesk.store', JSON.stringify({op,...args}));
  if (value == null) throw new Error('The local store did not respond.');
  const reply = JSON.parse(value);
  if (reply.error) throw new Error(reply.error);
  return reply;
}
const driver = native ? {
  load: () => bridge('load').value,
  save: (text, revision) => bridge('save',{text,revision})
} : {
  load: () => localStorage.getItem(storeKey),
  save: (text,revision) => {
    const old = JSON.parse(localStorage.getItem(storeKey) || 'null');
    if ((old?.revision ?? 0) !== revision) throw new Error('The profile changed. Try again.');
    localStorage.setItem(storeKey,text);
  }
};

function syncVoice() {
  const s = store.read();
  send('config',{words:[...s.dictionary.map(d=>d.word),...s.snippets.map(d=>d.trigger)],locale:s.settings.locale,showBar:s.settings.showBar,functionKey:!!s.settings.functionKey});
}
async function copy(text) {
  if (native) { send('copy',{text}); return; }
  if (navigator.clipboard?.writeText) return navigator.clipboard.writeText(text);
  const field=document.createElement('textarea');field.value=text;document.body.append(field);
  field.select();const ok=document.execCommand('copy');field.remove();
  if (!ok) throw new Error('Clipboard access is unavailable.');
}
function record(action) {
  if (native) send(action);
  else window.nativeSpeech('error', 'Open the macOS app to record with your microphone.');
}
let permissionState={accessibility:false,inputMonitoring:false};
window.nativePermissions=(accessibility,inputMonitoring)=>{
  permissionState={accessibility,inputMonitoring};
  window.dispatchEvent(new CustomEvent('permissionsstate',{detail:permissionState}));
};
const api = {read:()=>store.read(), change:fn=>{store.change(fn);syncVoice()}, copy,toast,go,record,speech:()=>({...state}),
  permissions:()=>({...permissionState}),requestAccessibility:()=>send('accessibility'),requestInputMonitoring:()=>send('inputMonitoring'),refreshPermissions:()=>send('permissions'),testInsertion:()=>send('testInsertion')};
const nav = [
  ['home','Dictate','M3 12h2m2-4v8m4-13v18m4-14v10m4-7v4m2-2h1'],
  ['notes','Scratchpad','M5 3h14v18H5z M8 8h8 M8 12h8 M8 16h5'],
  ['settings','Settings','M12 8.5a3.5 3.5 0 1 0 0 7 3.5 3.5 0 1 0 0-7 M10 2h4l.7 3 2 .9 2.7-1.2 2 3.5-2 2.1v2.5l2 2.1-2 3.5-2.7-1.2-2 .9-.7 3h-4l-.7-3-2-.9-2.7 1.2-2-3.5 2-2.1v-2.5l-2-2.1 2-3.5 2.7 1.2 2-.9z']
];
const micIcon='<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="9" y="3" width="6" height="12" rx="3"/><path d="M5 11a7 7 0 0 0 14 0M12 18v3M9 21h6"/></svg>';
const stopIcon='<svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><rect x="7" y="7" width="10" height="10" rx="2"/></svg>';
function updateDock() {
  const control=document.getElementById('dock-record');
  const active=state.state==='recording',waiting=['requesting','processing'].includes(state.state);
  const label=active?'Stop dictation':waiting?(state.state==='processing'?'Processing dictation':'Requesting access'):'Start dictation';
  control.innerHTML=active?stopIcon:waiting?'<span class="dock-spinner" aria-hidden="true"></span>':micIcon;
  control.classList.toggle('listening',active);control.disabled=waiting;control.title=label;control.setAttribute('aria-label',label);
  const status=document.getElementById('dock-state');
  status.hidden=!(active||waiting||state.state==='error');status.replaceChildren();
  if(!status.hidden){
    const message=document.createElement('span');message.textContent=state.message||(active?'Listening…':label);status.append(message);
    if(active||waiting){const cancel=document.createElement('button');cancel.type='button';cancel.textContent='×';cancel.title='Cancel dictation';cancel.setAttribute('aria-label','Cancel dictation');cancel.onclick=()=>record('cancel');status.append(cancel);}
  }
}
function buildNav() {
  for (const [id,label,d] of nav) {
    const button=document.createElement('button'); button.className='rail-btn';button.dataset.route=id;
    button.innerHTML='<svg viewBox="0 0 24 24" class="rail-icon" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="'+d+'"></path></svg>';
    button.setAttribute('aria-label',label);button.title=label;
    button.onclick=()=>go(id);
    document.getElementById(id==='settings'?'utilities':'pages').append(button);
  }
  const recordButton=document.getElementById('dock-record');
  // Clicking the microphone must not steal the Scratchpad insertion caret.
  recordButton.addEventListener('mousedown',event=>{if(page==='notes'&&content.querySelector('.note-body'))event.preventDefault();});
  recordButton.onclick=()=>{
    if(page==='notes')content.querySelector('.note-body')?.focus();
    record(state.state==='recording'?'stop':'start');
  };
  updateDock();
}
function go(next) {
  if (!nav.some(([id])=>id===next)) next='home';
  cleanup?.();cleanup=null;page=next;container.dataset.page=page;
  for (const b of document.querySelectorAll('.rail-btn')) {
    if(b.dataset.route===page)b.setAttribute('aria-current','page');else b.removeAttribute('aria-current');
  }
  content.replaceChildren();content.scrollTop=0;
  if(page==='notes') cleanup=mountNotes(content,api);
  else cleanup=mountHub(content,page,api);
}
window.openPage=go;
window.nativeSpeech=(next,message)=>{
  if (next==='recording'&&state.state!=='recording') {began=Date.now();ended=0}
  if (next==='processing'&&state.state==='recording') ended=Date.now();
  state={state:next,message};
  updateDock();
  window.dispatchEvent(new CustomEvent('speechstate',{detail:state}));
  if (next==='error'&&page!=='home')toast(message);
};
window.nativeFinal=(raw,canInsertInHub)=>{
  const text = commitTranscript(store,raw,began?(ended||Date.now())-began:0);
  began=ended=0;lastText=text;
  if (page==='home')go('home');
  if (canInsertInHub && page==='notes' && !window.dispatchEvent(new CustomEvent('scratchpad-transcript',{detail:{text},cancelable:true}))) return '';
  return text;
};
window.nativeCommitted=(text,canInsertInHub)=>{
  const consumed = canInsertInHub && page==='notes' && !window.dispatchEvent(new CustomEvent('scratchpad-transcript',{detail:{text},cancelable:true}));
  store.reload(); lastText=text; began=ended=0;
  const savedInHistory=canInsertInHub && page==='home' && store.read().settings.saveHistory;
  if (page==='home') go('home');
  return Boolean(consumed||savedInHistory);
};
window.nativeDelivery=(inserted,text)=>{
  if (inserted) return;
  if (typeof text==='string') lastText=text;
  if (native) {toast('Could not insert. Use the floating Copy text button.');return}
  if (store.read().settings.saveHistory) {toast('Saved to dictation history.');return}
  const dialog=document.createElement('dialog');dialog.className='result-card';
  dialog.innerHTML='<h2>Your dictation</h2><p>The text could not be inserted. Copy it before closing.</p><textarea readonly aria-label="Dictated text"></textarea><button>Copy</button><button>Close</button>';
  dialog.querySelector('textarea').value=lastText;dialog.querySelectorAll('button')[0].onclick=()=>copy(lastText).then(()=>toast('Copied'));
  dialog.querySelectorAll('button')[1].onclick=()=>dialog.close();dialog.onclose=()=>{lastText='';dialog.remove()};
  document.body.append(dialog);dialog.showModal();
};
// Called only by the native --check runner with an isolated data directory.
// The second run checks that real disk data survived a process restart.
window.nativeCheck=()=>{
  const require=(condition,label)=>{if(!condition)throw new Error(label)};
  try {
    require(document.querySelectorAll('.rail-btn').length===3,'exactly three navigation items');
    const marker='Hello from FlowDesk.';
    const persisted=store.read().history.some(h=>h.text===marker);
    go('home');
    if(!persisted) require(window.nativeFinal(marker,false)===marker,'transcript formatting');
    require(content.textContent.includes(marker),'history render');
    require(!content.textContent.includes('Welcome back'),'no welcome or personal name');
    go('notes'); require(content.querySelector('.notes-page'),'notes route');
    go('settings'); require(content.querySelector('.hub-settings-pane'),'settings route');
    go('dictionary'); require(container.dataset.page==='home','obsolete routes inaccessible');
    return persisted?'PASS native restart: transcript persisted and compact routes':'PASS native integration: compact routes, local history and notes';
  } catch(error) { return 'FAIL native integration: '+error.message; }
};
window.addEventListener('error',e=>toast(e.message));
window.addEventListener('unhandledrejection',e=>toast(e.reason?.message || 'The action could not finish.'));
document.addEventListener('keydown',e=>{
  if(e.defaultPrevented||document.querySelector('dialog[open]')||['INPUT','TEXTAREA','SELECT'].includes(e.target.tagName)||e.target.isContentEditable)return;
  if(e.metaKey&&e.key===','){e.preventDefault();go('settings')}
  if(e.altKey&&['ArrowDown','ArrowUp'].includes(e.key)&&page!=='settings'){
    e.preventDefault();const pages=nav.filter(([p])=>p!=='settings').map(([p])=>p);
    go(pages[Math.max(0,Math.min(pages.length-1,pages.indexOf(page)+(e.key==='ArrowDown'?1:-1)))]);
  }
});
try {
  store=createStore(driver);
  // The compact app opens directly to history, including on the first launch.
  if(store.read().setup<2)store.change(s=>{s.setup=2});
  buildNav();go('home');syncVoice();send('ready');
} catch(error) {
  content.textContent='FlowDesk could not open your local profile. '+error.message;
}
