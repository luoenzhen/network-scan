const fs = require('node:fs');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const source = fs.readFileSync('NetScan/Views/SharePage.swift', 'utf8').split('<script>')[1].split('</script>')[0];
const nodes = new Map();
function getElementById(id) {
  if (!nodes.has(id)) nodes.set(id, {
    value: '', complete: true, children: [],
    replaceChildren() { this.children = []; },
    append(child) { this.children.push(child); },
    removeAttribute(key) { delete this[key]; }
  });
  return nodes.get(id);
}
const calls = [];
let again;
const data = { files: [{id:'a',name:'<b>sample</b>',bytes:42}], chat:['<script>'], camera:false,
               seconds:30, upload:false, clip:'sample' };
const sandbox = {
  document: { getElementById, createElement: () => ({}) },
  setTimeout(fn) { again = fn; },
  async fetch(path,request) {
    calls.push({path,request});
    return {ok:true,json:async()=>data};
  }
};
(async () => {
  await vm.runInNewContext(source, sandbox);
  assert.equal(getElementById('upload').hidden, true);
  assert.equal(getElementById('files').children[0].href, 'file/a');
  assert.equal(getElementById('chat').textContent, '<script>');
  await getElementById('read').onclick();
  assert.equal(getElementById('clip').value, 'sample');
  data.camera = data.upload = true;
  await again();
  assert.match(getElementById('frame').src, /^frame\?/);
  getElementById('pick').files = [{name:'a b.jpg',size:42}];
  await getElementById('send').onclick();
  assert.equal(calls.at(-1).path, 'upload/a%20b.jpg');
  assert.equal(calls.at(-1).request.headers['X-NetScan'], '1');
  data.camera = false;
  data.files = [];
  await again();
  assert.equal(getElementById('frame').src, undefined);
  assert.equal(getElementById('files').children.length, 0);
  console.log('Browser sharing controls passed.');
})().catch(error => { console.error(error); process.exitCode = 1; });
