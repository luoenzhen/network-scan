import Foundation

enum SharePage {
    static let html = """
    <!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <title>NetScan · Local sharing</title>
    <style>
    body{font:16px system-ui;background:#eef4f6;color:#152e39;max-width:720px;margin:36px auto;padding:0 16px}
    section{padding:20px;margin:14px 0;border-radius:20px;background:white}h2{font-size:18px;margin:0 0 14px}
    a,button{font:inherit;color:#006965;cursor:pointer;overflow-wrap:anywhere}a{display:block;padding:8px 0}
    button{border:0;border-radius:10px;background:#006965;color:white;padding:10px 16px;margin:6px 4px 0 0}
    input,textarea{font:inherit;max-width:100%;box-sizing:border-box}textarea{width:100%;padding:10px;border:1px solid #abc;border-radius:10px}
    pre{white-space:pre-wrap;overflow-wrap:anywhere;font:inherit;max-height:230px;overflow:auto}img{width:100%;border-radius:12px}small{color:#476773}
    </style><h1>NetScan</h1><small id="status">Connecting…</small>
    <section><h2>Shared files</h2><div id="files"></div><div id="upload" hidden><input id="pick" type="file"><button id="send">Upload</button></div></section>
    <section><h2>Clipboard</h2><textarea id="clip" rows="3" maxlength="4000" placeholder="Paste text here"></textarea>
    <button id="copy">Copy</button><button id="push">Share text</button><button id="read">Load latest</button></section>
    <section><h2>Conversation</h2><pre id="chat"></pre><textarea id="message" maxlength="4000" rows="2" placeholder="Write a message"></textarea><button id="post">Send</button></section>
    <section id="camera" hidden><h2>Live camera</h2><img id="frame" alt="Camera feed"></section><p role="alert" id="error"></p>
    <script>
    const el=id=>document.getElementById(id);
    let state={}, previous='', running=true;
    async function call(path,body){
      const r=await fetch(path,body===undefined?{cache:'no-store'}:{method:'POST',headers:{'X-NetScan':'1'},body});
      if(!r.ok) throw Error('Request failed ('+r.status+'). Check the session or file size.');
      return r;
    }
    function action(id,fn){el(id).onclick=async()=>{el('error').textContent='';try{await fn()}catch(e){el('error').textContent=e.message}}}
    action('copy',async()=>{el('clip').select();if(navigator.clipboard)await navigator.clipboard.writeText(el('clip').value);else if(!document.execCommand('copy'))throw Error('Use Ctrl+C to copy selected text.')});
    action('push',()=>call('clip',el('clip').value));
    action('read',()=>{el('clip').value=state.clip||''});
    action('post',async()=>{await call('chat',el('message').value);el('message').value=''});
    action('send',async()=>{let f=el('pick').files[0];if(!f||f.size>16777216)throw Error('Choose one file up to 16 MiB.');el('send').disabled=true;try{await call('upload/'+encodeURIComponent(f.name),f);el('pick').value=''}finally{el('send').disabled=false}});
    async function refresh(){
      try{
        state=await (await call('state')).json();
        el('status').textContent='Local session · '+state.seconds+' seconds remaining';
        el('upload').hidden=!state.upload;
        const current=JSON.stringify(state.files);
        if(previous!==current){previous=current;el('files').replaceChildren();for(const f of state.files){let a=document.createElement('a');a.href='file/'+f.id;a.textContent=f.name+' · '+f.bytes+' bytes';a.download=f.name;el('files').append(a)}}
        el('chat').textContent=state.chat.join(String.fromCharCode(10));
        el('camera').hidden=!state.camera;
        if(state.camera&&el('frame').complete)el('frame').src='frame?'+Date.now();
        if(!state.camera)el('frame').removeAttribute('src');
      }catch(e){el('status').textContent='Session ended or unreachable';el('camera').hidden=true;running=false}
      if(running)setTimeout(refresh,state.camera?500:1600)
    }refresh();
    </script></html>
    """
}
