import assert from 'node:assert/strict';
import {test} from 'node:test';
import {createStore, initialState, formatTranscript, commitTranscript, newID} from '../web/store.js';
import {parseCatalogFile, availableImports} from '../web/catalog-import.js';

function fixture() {
  let raw = null;
  const driver = {load:()=>raw, save:(text, revision)=>{
    assert.equal(raw ? JSON.parse(raw).revision : 0, revision);
    raw = text;
  }};
  return {driver, store:createStore(driver)};
}

test('new profile persists across store instances',()=>{
  const {driver,store} = fixture();
  store.change(s=>{s.settings.name='Venky';s.setup=2});
  assert.equal(createStore(driver).read().settings.name,'Venky');
  assert.equal(createStore(driver).read().revision,1);
  const copy=store.read();copy.settings.name='Not saved';
  assert.equal(store.read().settings.name,'Venky');
});

test('concurrent stores reload before modifying',()=>{
  const {driver,store}=fixture(), second=createStore(driver);
  store.change(s=>s.settings.name='Venky');
  second.change(s=>s.settings.style='casual');
  assert.equal(second.read().settings.name,'Venky');
  assert.equal(second.read().revision,2);
});

test('literal corrections, longest phrase and boundaries',()=>{
  const state=initialState();
  state.dictionary=[{from:'foo',word:'bar'},{from:'bar',word:'baz'}];
  state.snippets=[{trigger:'say foo',expansion:'Two lines\nHere'}];
  assert.equal(formatTranscript('Foo bar; foobar. Say foo.',state),'bar baz; foobar. Two lines\nHere.');
});

test('styles do not lowercase snippet content',()=>{
  const state=initialState();state.settings.style='very-casual';
  state.snippets=[{trigger:'my signature',expansion:'VENKY\nDeveloper'}];
  assert.equal(formatTranscript('Hello MY SIGNATURE.',state),'hello VENKY\nDeveloper');
});

test('history records only nonempty results while enabled',()=>{
  const {store}=fixture();
  assert.equal(commitTranscript(store,' Hello ',1250),'Hello');
  assert.equal(store.read().history[0].durationMs,1250);
  commitTranscript(store,' ',5);
  store.change(s=>s.settings.saveHistory=false);
  assert.equal(commitTranscript(store,'Private text',100),'Private text');
  assert.equal(store.read().history.length,1);
});

test('dictionary CSV and snippet JSON with duplicate handling',()=>{
  const entries=parseCatalogFile('dictionary','"wrong, word","Right word"\nFlowDesk\nflowdesk\n');
  assert.deepEqual(entries[0],{word:'Right word',from:'wrong, word'});
  const state=initialState();state.dictionary=[{word:'FlowDesk',from:''}];
  assert.deepEqual(availableImports(entries,state),{rows:[entries[0]],duplicates:1});
  assert.deepEqual(parseCatalogFile('snippets','[{"name":"sign off","text":"Thanks!"}]'),[{trigger:'sign off',expansion:'Thanks!'}]);
  assert.throws(()=>parseCatalogFile('snippets','bad'),/JSON/);
});

test('IDs are distinct UUIDs',()=>{
  const a=newID(),b=newID();
  assert.match(a,/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
  assert.notEqual(a,b);
});
