PAGE = r"""<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Boring Notch Companion</title>
<style>
:root{--ink:#10121a;--slate:#181b27;--raise:#1f2333;--edge:#2b3047;--mist:#e9ebf4;--dim:#8d95ad;--signal:#8ea2ff;--signal-d:#5b6dd6;--ember:#ffb86b;--good:#5ed6a3;--bad:#ff7d8c;
--display:"Bahnschrift","Segoe UI Variable Display","Segoe UI",sans-serif;--body:"Segoe UI Variable Text","Segoe UI",system-ui,sans-serif}
*{box-sizing:border-box;margin:0}
html,body{height:100%;background:var(--ink);color:var(--mist);font:14px/1.5 var(--body);overflow:hidden;-webkit-font-smoothing:antialiased}
button{font:inherit;color:inherit;cursor:pointer;background:none;border:0}
:focus-visible{outline:2px solid var(--signal);outline-offset:2px;border-radius:6px}
.app{display:grid;grid-template-columns:200px 1fr;height:100%}
nav{background:var(--slate);border-right:1px solid var(--edge);padding:22px 12px;display:flex;flex-direction:column;gap:2px}
.brand{display:flex;align-items:center;gap:10px;padding:0 10px 22px;font:600 15px var(--display);letter-spacing:.2px}
.brand i{width:26px;height:26px;border-radius:8px;background:var(--ink);border:2px solid var(--mist);position:relative;flex:none}
.brand i::after{content:"";position:absolute;left:50%;top:50%;width:6px;height:6px;margin:-3px;border-radius:50%;background:var(--good)}
nav button{text-align:left;padding:9px 12px;border-radius:8px;color:var(--dim);font-weight:500;position:relative}
nav button:hover{color:var(--mist);background:var(--raise)}
nav button[aria-current=page]{color:var(--mist);background:var(--raise)}
nav button[aria-current=page]::before{content:"";position:absolute;left:-12px;top:9px;bottom:9px;width:3px;border-radius:0 3px 3px 0;background:var(--signal)}
nav .foot{margin-top:auto;padding:0 12px;color:var(--dim);font-size:12px}
main{overflow:auto;padding:30px 36px 40px;scrollbar-width:thin;scrollbar-color:var(--edge) transparent}
h1{font:600 26px/1.2 var(--display);letter-spacing:.2px}
h2{font:600 16px var(--display);margin:30px 0 10px;letter-spacing:.2px}
p.sub{color:var(--dim);margin-top:4px;max-width:60ch}
.btn{padding:9px 16px;border-radius:9px;background:var(--raise);border:1px solid var(--edge);font-weight:600;transition:background .15s,border-color .15s}
.btn:hover{background:#262b40;border-color:#3a4162}
.btn.primary{background:var(--signal);color:#0d1020;border-color:var(--signal)}
.btn.primary:hover{background:#a3b3ff}
.btn.danger{color:var(--bad)}
.btn:disabled{opacity:.4;cursor:default}
.row{display:flex;gap:10px;flex-wrap:wrap;align-items:center}
/* link diagram */
.link{display:grid;grid-template-columns:150px 1fr 150px;align-items:center;margin:26px 0 8px;gap:0}
.dev{border:2px solid var(--mist);border-radius:14px;padding:16px 14px 12px;text-align:center;background:var(--slate);min-width:0}
.dev.off{border-color:var(--edge);color:var(--dim)}
.dev b{display:block;font:600 15px var(--display);overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.dev small{color:var(--dim);font-size:12px}
.dev .screen{height:46px;border-radius:6px;background:var(--ink);border:1px solid var(--edge);margin-bottom:10px;position:relative;overflow:hidden}
.dev .screen::after{content:"";position:absolute;inset:6px 10px auto;height:4px;border-radius:2px;background:var(--edge);box-shadow:0 10px 0 var(--edge),0 20px 0 -0px var(--edge)}
.wire{height:46px;position:relative;margin:0 -2px}
.wire svg{width:100%;height:100%;overflow:visible}
.wire path{fill:none;stroke-width:3;stroke-linecap:round}
.wire .base{stroke:var(--edge)}
.wire .flow{stroke:var(--signal);stroke-dasharray:3 14;animation:flow 1.1s linear infinite}
.wire.off .flow{display:none}
.wire.paused .flow{stroke:var(--ember);animation-duration:3s}
@keyframes flow{to{stroke-dashoffset:-34}}
@media (prefers-reduced-motion:reduce){.wire .flow{animation:none}}
.readout{display:flex;gap:34px;align-items:baseline;margin:6px 0 0;flex-wrap:wrap}
.readout .big{font:600 34px/1 var(--display)}
.readout .big small{font:500 13px var(--body);color:var(--dim);margin-left:6px}
.status{font-weight:600}
.status.ok{color:var(--good)}.status.warn{color:var(--ember)}.status.bad{color:var(--dim)}
/* lists */
.list{border-top:1px solid var(--edge)}
.item{display:flex;align-items:center;gap:16px;padding:13px 0;border-bottom:1px solid var(--edge)}
.item .t{flex:1;min-width:0}
.item .t b{display:block;font-weight:600}
.item .t span{color:var(--dim);font-size:13px}
.sw{position:relative;width:42px;height:24px;border-radius:12px;background:var(--edge);flex:none;transition:background .15s}
.sw::after{content:"";position:absolute;left:3px;top:3px;width:18px;height:18px;border-radius:50%;background:var(--mist);transition:transform .15s}
.sw[aria-checked=true]{background:var(--signal-d)}
.sw[aria-checked=true]::after{transform:translateX(18px)}
.seg{display:inline-flex;background:var(--slate);border:1px solid var(--edge);border-radius:10px;padding:3px}
.seg button{padding:7px 18px;border-radius:7px;color:var(--dim);font-weight:600}
.seg button[aria-pressed=true]{background:var(--raise);color:var(--mist);box-shadow:inset 0 0 0 1px var(--edge)}
/* pairing */
.code{display:flex;gap:10px;margin:18px 0 8px}
.code span{width:62px;height:84px;display:grid;place-items:center;border-radius:12px;background:var(--slate);border:1px solid var(--edge);font:600 54px/1 var(--display);color:var(--ember)}
.timer{height:4px;border-radius:2px;background:var(--edge);max-width:410px;overflow:hidden}
.timer i{display:block;height:100%;background:var(--ember);transition:width 1s linear}
.dropzone{border:2px dashed var(--edge);border-radius:16px;padding:44px 20px;text-align:center;color:var(--dim);transition:border-color .15s,background .15s;margin-top:20px}
.dropzone.hot,.dropzone:hover{border-color:var(--signal);background:rgba(142,162,255,.06);color:var(--mist)}
.dropzone b{display:block;font:600 18px var(--display);color:var(--mist);margin-bottom:4px}
.bar{height:6px;border-radius:3px;background:var(--edge);overflow:hidden;margin-top:10px}
.bar i{display:block;height:100%;background:var(--signal);transition:width .3s}
.log .item{padding:9px 0}.log time{color:var(--dim);font-variant-numeric:tabular-nums;width:76px;flex:none;font-size:13px}
.empty{color:var(--dim);padding:16px 0}
.thumb{max-width:260px;max-height:110px;border-radius:8px;border:1px solid var(--edge);display:block;margin-bottom:6px;background:var(--slate)}
.clipText{display:-webkit-box;-webkit-line-clamp:3;-webkit-box-orient:vertical;overflow:hidden;white-space:pre-wrap;word-break:break-word;font-weight:500}
.sheet{position:fixed;inset:0;background:rgba(8,9,14,.7);display:none;place-items:center;z-index:5}
.sheet.on{display:grid}
.sheet .box{background:var(--slate);border:1px solid var(--edge);border-radius:16px;padding:24px;max-width:380px}
.sheet h3{font:600 18px var(--display);margin-bottom:6px}
.sheet p{color:var(--dim);margin-bottom:18px}
.over{position:fixed;inset:0;display:none;place-items:center;background:rgba(16,18,26,.88);z-index:4;font:600 22px var(--display);pointer-events:none}
.over.on{display:grid}
</style></head>
<body>
<div class="app">
<nav aria-label="Sections">
  <div class="brand"><i></i>Companion</div>
  <button data-v="overview">Overview</button>
  <button data-v="pairing">Pairing</button>
  <button data-v="files">Files</button>
  <button data-v="clipboard">Clipboard</button>
  <button data-v="activity">Activity</button>
  <button data-v="settings">Settings</button>
  <div class="foot" id="foot"></div>
</nav>
<main id="main" tabindex="-1"></main>
</div>
<div class="over" id="over">Drop files to send them to the Mac</div>
<div class="sheet" id="sheet" role="dialog" aria-modal="true"><div class="box"><h3 id="sh-t"></h3><p id="sh-p"></p><div class="row"><button class="btn danger" id="sh-yes"></button><button class="btn" id="sh-no">Cancel</button></div></div></div>
<script>
const $=s=>document.querySelector(s);
let S=null,view=location.hash.slice(1)||localStorage.getItem('view')||'overview',lastHTML='';
async function api(path,body){const r=await fetch(path,{method:'POST',headers:{'X-BN':'1','Content-Type':'application/json'},body:JSON.stringify(body||{})});return r.json().catch(()=>({}))}
async function poll(){try{if(view==='clipboard')await loadClips();const r=await fetch('/api/state');S=await r.json();render()}catch(e){S=null;$('#main').innerHTML='<h1>Companion stopped</h1><p class="sub">Open it again from the tray icon.</p>'}}
function ago(sec){sec=Math.max(0,Math.round(sec));if(sec<60)return sec+' s';if(sec<3600)return Math.floor(sec/60)+' min';return Math.floor(sec/3600)+' h '+Math.floor(sec%3600/60)+' min'}
function clock(t){return new Date(t*1000).toLocaleTimeString([],{hour:'2-digit',minute:'2-digit',second:'2-digit'})}
function esc(s){return String(s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]))}
function sw(key,label,desc,on,extra){return `<div class="item"><div class="t"><b>${label}</b><span>${desc}</span></div><button class="sw" role="switch" aria-checked="${on}" aria-label="${label}" data-set="${key}" data-val="${!on}"${extra||''}></button></div>`}
function statusOf(){if(S.paused)return['warn','Sharing is paused'];if(S.connected)return['ok','Connected to '+esc(S.mac)];if(S.paired.length)return['bad','Waiting for your Mac'];return['bad','No Mac paired yet']}
function overview(){const [cls,text]=statusOf();const wire=S.connected?(S.paused?'paused':''):'off';
return `<h1>Overview</h1><p class="sub">${S.connected?'Your PC and Mac are linked over your network, encrypted.':'Open Boring Notch on your Mac and it will connect by itself once paired.'}</p>
<div class="link"><div class="dev ${S.connected?'':'off'}"><div class="screen"></div><b>${esc(S.pc)}</b><small>This PC</small></div>
<div class="wire ${wire}"><svg viewBox="0 0 300 46" preserveAspectRatio="none"><path class="base" d="M0 23H300"/><path class="flow" d="M0 23H300"/></svg></div>
<div class="dev ${S.connected?'':'off'}"><div class="screen"></div><b>${S.connected?esc(S.mac):'Your Mac'}</b><small>${S.connected?'Connected':'Not connected'}</small></div></div>
<div class="readout"><div class="status ${cls}">${text}</div>${S.connected&&S.since?`<div class="big">${ago(S.now-S.since)}<small>connected</small></div>`:''}</div>
<div class="row" style="margin-top:18px"><button class="btn primary" data-act="openmac" ${S.connected&&!S.paused?'':'disabled'}>Open my Mac's screen</button>
${S.macWatchingThis?'<span class="status ok">Your Mac is watching this PC</span>':''}</div>
<h2>Picture quality when you watch the Mac</h2>
<div class="seg" role="group" aria-label="Picture quality">${['auto','sharp','balanced','fast'].map(q=>`<button data-q="${q}" aria-pressed="${S.quality===q}">${q[0].toUpperCase()+q.slice(1)}</button>`).join('')}</div>
<p class="sub" style="margin-top:8px">${{auto:'Picks the sharpest picture your network can keep up with.',sharp:'Crisp text. Uses the most network.',balanced:'Good for most networks.',fast:'Lightest. For weak Wi-Fi or slow links.'}[S.quality]}</p>
<h2>Sharing</h2><div class="list">
${sw('paused','Pause sharing','Disconnects the Mac and refuses it until you resume',S.paused)}
${sw('allowControl','Let the Mac control this PC','Its mouse, keyboard, and lock, sleep, restart, shut down',S.allowControl)}
${sw('allowControlMac','Control the Mac from its window here','Clicks and keys in the Mac window go to the Mac',S.allowControlMac)}
${sw('clipboard','Share copied text','Text you copy appears on the other machine',S.clipboard)}
${sw('sound','Sound with the screen','The Mac hears this PC while it watches, and you hear the Mac',S.sound)}
${sw('allowFiles','Accept files from the Mac','They land in your Downloads folder',S.allowFiles)}</div>
<h2>Mac power</h2><div class="row">${[['lock','Lock'],['sleep','Sleep'],['restart','Restart'],['shutdown','Shut down']].map(([a,l])=>`<button class="btn ${a==='shutdown'||a==='restart'?'danger':''}" data-power="${a}" data-label="${l}" ${S.connected&&!S.paused?'':'disabled'}>${l}</button>`).join('')}</div>
<p class="sub" style="margin-top:8px">A sleeping or shut-down Mac can’t be woken from here.</p>`}
function pairing(){const p=S.pairing;let box='';
if(p.locked)box='<p class="sub">Too many wrong codes. Pairing is locked for a few minutes.</p>';
else if(p.open&&p.code){const left=Math.max(0,p.expires-S.now);box=`<div class="code" aria-label="Pairing code ${p.code.split('').join(' ')}">${p.code.split('').map(d=>`<span>${d}</span>`).join('')}</div><div class="timer"><i style="width:${Math.min(100,left/120*100)}%"></i></div>
<p class="sub" style="margin-top:10px">Type this on your Mac in Boring Notch settings, My PC. It works for ${Math.ceil(left)} more seconds.</p><div class="row" style="margin-top:14px"><button class="btn" data-act="pairclose">Cancel</button></div>`}
else box='<div class="row" style="margin-top:16px"><button class="btn primary" data-act="pairopen">Show a pairing code</button></div>';
return `<h1>Pairing</h1><p class="sub">A Mac needs a six-digit code the first time. After that it reconnects by itself.</p>${box}
<h2>Paired Macs</h2>${S.paired.length?`<div class="list">${S.paired.map(m=>`<div class="item"><div class="t"><b>${esc(m.name)}</b><span>${m.paired?'Paired '+new Date(m.paired*1000).toLocaleDateString():'Paired earlier'}${m.seen?' · last seen '+new Date(m.seen*1000).toLocaleString([], {dateStyle:'medium',timeStyle:'short'}):''}</span></div><button class="btn danger" data-forget="${m.id}">Remove</button></div>`).join('')}</div>`:'<p class="empty">No Mac is paired.</p>'}
${S.paired.length>1?'<div class="row" style="margin-top:14px"><button class="btn danger" data-forget="all">Remove all</button></div>':''}`}
function files(){const t=S.transfer;return `<h1>Files</h1><p class="sub">Send files to your Mac, or drag them onto this window. Files from the Mac arrive in Downloads.</p>
<div class="dropzone" id="drop" tabindex="0" role="button"><b>Drop files here</b>or click to choose</div><input type="file" id="pick" multiple hidden>
${t?`<div class="item" style="margin-top:18px"><div class="t"><b>${esc(t.text)}</b>${t.fraction!=null?`<div class="bar"><i style="width:${Math.round(t.fraction*100)}%"></i></div>`:''}</div>${S.received&&t.text.startsWith('Received')?'<button class="btn" data-act="reveal">Show in folder</button>':''}</div>`:''}`}
let CLIPS=[];
async function loadClips(){try{const r=await fetch('/api/clips');CLIPS=await r.json()}catch(e){}}
function ago2(t){const s=Math.max(0,S?S.now-t:0);if(s<60)return 'just now';if(s<3600)return Math.floor(s/60)+' min ago';return Math.floor(s/3600)+' h ago'}
function clipboard(){return `<h1>Clipboard</h1><p class="sub">The last things copied on this PC or the Mac. Pick one to copy it again here.</p>
<div class="row" style="margin-top:14px"><button class="btn" data-act="clipclear" ${CLIPS.length?'':'disabled'}>Clear history</button></div>
<div class="list" style="margin-top:16px">${CLIPS.length?CLIPS.map(c=>`<div class="item"><div class="t">${c.kind==='image'?(c.gone?'<span>Picture (no longer kept)</span>':`<img class="thumb" src="/clip/${c.id}.png" alt="Copied picture">`):`<b class="clipText">${esc(c.text)}</b>`}<span>${c.source==='mac'?'From the Mac':'From this PC'} · ${ago2(c.time)}</span></div><button class="btn" data-clip="${c.id}" ${c.gone?'disabled':''}>Copy</button></div>`).join(''):'<p class="empty">Nothing copied yet.</p>'}</div>`}
function activity(){return `<h1>Activity</h1><p class="sub">What has happened since this companion started.</p><div class="list log" style="margin-top:16px">${S.activity.length?S.activity.map(a=>`<div class="item"><time>${clock(a.t)}</time><div class="t">${esc(a.text)}</div></div>`).join(''):'<p class="empty">Nothing yet.</p>'}</div>`}
function settings(){return `<h1>Settings</h1><div class="list" style="margin-top:20px">
${S.autostart===null?'<div class="item"><div class="t"><b>Start with Windows</b><span>The startup task isn’t set up on this PC.</span></div></div>':sw('autostart','Start with Windows','Opens quietly in the tray when you sign in',S.autostart)}
${sw('allowUpdates','Updates from the Mac','The paired Mac can install a newer companion here. It goes back to this one by itself if the new one doesn’t start.',S.allowUpdates)}
<div class="item"><div class="t"><b>Version</b><span>${S.build?esc(S.build):'unknown'}${S.lastUpdate?(S.lastUpdate.result==='ok'?' · updated from the Mac '+ago2(S.lastUpdate.t):' · the last update didn’t start, so the old version was kept ('+esc(S.lastUpdate.reason||'')+')'):''}</span></div></div>
<div class="item"><div class="t"><b>Log folder</b><span>For troubleshooting</span></div><button class="btn" data-act="logs">Open</button></div>
<div class="item"><div class="t"><b>Quit the companion</b><span>The Mac can’t connect until you start it again</span></div><button class="btn danger" data-act="quit">Quit</button></div></div>`}
const VIEWS={overview,pairing,files,clipboard,activity,settings};
function render(){if(!S)return;document.querySelectorAll('nav button').forEach(b=>b.setAttribute('aria-current',b.dataset.v===view?'page':'false'));
$('#foot').textContent=S.connected?'Linked':'Not linked';
const html=VIEWS[view]();if(html===lastHTML)return;const main=$('#main'),y=main.scrollTop;lastHTML=html;main.innerHTML=html;main.scrollTop=y;bind()}
function confirmSheet(title,text,yes,fn){$('#sh-t').textContent=title;$('#sh-p').textContent=text;$('#sh-yes').textContent=yes;$('#sheet').classList.add('on');$('#sh-yes').onclick=()=>{$('#sheet').classList.remove('on');fn()};$('#sh-no').onclick=()=>$('#sheet').classList.remove('on')}
function bind(){const m=$('#main');
m.querySelectorAll('[data-set]').forEach(b=>b.onclick=async()=>{const key=b.dataset.set,val=b.dataset.val==='true';if(key==='autostart')await api('/api/autostart',{on:val});else await api('/api/set',{key,value:val});poll()});
m.querySelectorAll('[data-q]').forEach(b=>b.onclick=async()=>{await api('/api/set',{key:'quality',value:b.dataset.q});poll()});
m.querySelectorAll('[data-power]').forEach(b=>b.onclick=()=>{const a=b.dataset.power,l=b.dataset.label;if(a==='lock')return api('/api/power',{action:a});confirmSheet(l+' the Mac?','Anything unsaved on the Mac may be lost. A Mac that is asleep or shut down can’t be woken from here.',l,()=>api('/api/power',{action:a}))});
m.querySelectorAll('[data-clip]').forEach(b=>b.onclick=async()=>{await api('/api/clip/copy',{id:+b.dataset.clip});b.textContent='Copied';setTimeout(()=>{lastHTML='';poll()},900)});
m.querySelectorAll('[data-forget]').forEach(b=>b.onclick=()=>confirmSheet('Remove this Mac?','It will have to pair again with a new code.','Remove',async()=>{await api('/api/forget',{id:b.dataset.forget});poll()}));
m.querySelectorAll('[data-act]').forEach(b=>b.onclick=async()=>{const a=b.dataset.act;
if(a==='quit')return confirmSheet('Quit the companion?','Your Mac will be disconnected and can’t reconnect until you start it again.','Quit',()=>api('/api/quit'));
if(a==='clipclear'){await api('/api/clip/clear');CLIPS=[];lastHTML='';return poll()}
const map={openmac:'/api/openmac',pairopen:'/api/pair/open',pairclose:'/api/pair/close',reveal:'/api/reveal',logs:'/api/logs'};await api(map[a]);poll()});
const drop=$('#drop'),pick=$('#pick');if(drop){drop.onclick=()=>pick.click();drop.onkeydown=e=>{if(e.key==='Enter'||e.key===' '){e.preventDefault();pick.click()}};pick.onchange=()=>{sendFiles(pick.files);pick.value=''}}}
let sending=Promise.resolve();
function sendFiles(list){for(const f of list){sending=sending.then(()=>fetch('/api/send',{method:'POST',headers:{'X-BN':'1','X-Name':encodeURIComponent(f.name)},body:f}).catch(()=>{}))}view='files';localStorage.setItem('view',view);lastHTML='';poll()}
document.querySelectorAll('nav button').forEach(b=>b.onclick=()=>{view=b.dataset.v;localStorage.setItem('view',view);lastHTML='';render()});
let depth=0;addEventListener('dragenter',e=>{e.preventDefault();depth++;$('#over').classList.add('on')});addEventListener('dragleave',()=>{if(--depth<=0){depth=0;$('#over').classList.remove('on')}});
addEventListener('dragover',e=>e.preventDefault());addEventListener('drop',e=>{e.preventDefault();depth=0;$('#over').classList.remove('on');if(e.dataTransfer.files.length)sendFiles(e.dataTransfer.files)});
poll();setInterval(poll,1000);
</script></body></html>"""
