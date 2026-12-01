// Barre de favoris : glisser (avant / après, deux favoris → dossier, dans un dossier), clic sur un favori, menu d'un dossier.
// Lancement : xvfb-run -a node test/bar-e2e.mjs (Linux) ou node test/bar-e2e.mjs (Windows).
import { spawn } from 'node:child_process'; import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path';
const root=new URL('..', import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1'); const port=9337; const ud=fs.mkdtempSync(path.join(os.tmpdir(), 'qafila-bar-'));
const child=spawn(root+'/node_modules/.bin/electron' + (process.platform === 'win32' ? '.cmd' : ''),['.',`--remote-debugging-port=${port}`,`--user-data-dir=${ud}`,'--no-sandbox'],{cwd:root});
const sleep=ms=>new Promise(r=>setTimeout(r,ms)); const J=()=>fetch(`http://127.0.0.1:${port}/json`).then(r=>r.json()).catch(()=>[]);
async function connect(u){const ws=new WebSocket(u);await new Promise((r,j)=>{ws.onopen=r;ws.onerror=j});let id=0;const p=new Map();const ev=[];ws.onmessage=m=>{const d=JSON.parse(m.data);if(d.id&&p.has(d.id)){p.get(d.id)(d);p.delete(d.id)} else if(d.method) ev.push(d)};const send=(method,params={})=>new Promise(r=>{const i=++id;p.set(i,r);ws.send(JSON.stringify({id:i,method,params}));setTimeout(()=>r({error:'timeout'}),8000)});return {send,events:ev,ev:async e=>(await send('Runtime.evaluate',{expression:e,returnByValue:true,awaitPromise:true})).result?.result?.value}}
let list=[];for(let i=0;i<60&&!list.some(t=>t.url.includes('renderer/index.html'));i++){await sleep(500);list=await J();}
const c=await connect(list.find(t=>t.url.includes('renderer/index.html')).webSocketDebuggerUrl); await sleep(2000);
for (const [t,u] of [['Alpha','https://example.com/a'],['Beta','https://example.com/b'],['Gamma','https://example.com/c'],['Delta','https://example.com/d']]) await c.ev(`window.qafila.bookmarks.add(${JSON.stringify(t)},${JSON.stringify(u)})`);
await sleep(1500);
const order=()=>c.ev(`[...document.querySelectorAll('#bmbar [data-bm],#bmbar [data-bmfolder]')].map(e=>(e.dataset.bmfolder?'📁':'')+(e.querySelector('bdi')?.textContent||'').trim()).join(',')`);
console.log('barre', await order());
const pos=(n)=>c.ev(`(()=>{const e=[...document.querySelectorAll('#bmbar [data-bm],#bmbar [data-bmfolder]')].find(e=>(e.querySelector('bdi')?.textContent||'').trim()===${JSON.stringify(n)});const r=e.getBoundingClientRect();return [r.left,r.top,r.width,r.height]})()`);
await c.send('Input.setInterceptDrags',{enabled:true});
async function drag(a,b,fx){const [ax,ay,aw,ah]=await pos(a);const [bx,by,bw,bh]=await pos(b);const sx=ax+aw/2,sy=ay+ah/2,tx=bx+bw*fx,ty=by+bh/2;
 c.events.length=0;
 await c.send('Input.dispatchMouseEvent',{type:'mousePressed',x:sx,y:sy,button:'left',buttons:1,clickCount:1});
 for(let i=1;i<=6;i++) await c.send('Input.dispatchMouseEvent',{type:'mouseMoved',x:sx+(tx-sx)*i/6,y:sy+(ty-sy)*i/6,button:'left',buttons:1});
 await sleep(300); const di=c.events.find(e=>e.method==='Input.dragIntercepted');
 if(!di){console.log('pas de glisser intercepté');return}
 for (const type of ['dragEnter','dragOver']) await c.send('Input.dispatchDragEvent',{type,x:tx,y:ty,data:di.params.data});
 await c.send('Input.dispatchDragEvent',{type:'drop',x:tx,y:ty,data:di.params.data});
 await c.send('Input.dispatchMouseEvent',{type:'mouseReleased',x:tx,y:ty,button:'left',buttons:0,clickCount:1});
 await sleep(1500);}
await drag('Alpha','Delta',0.1); console.log('Alpha avant Delta', await order());
await drag('Beta','Gamma',0.5); await c.ev(`document.activeElement.blur()`); await c.send('Input.dispatchKeyEvent',{type:'keyDown',key:'Escape'}); await sleep(800); console.log('Beta sur Gamma → dossier', await order());
console.log('fenêtre ouverte :', await c.ev(`[...document.querySelectorAll('.sheet:not([hidden]),#sheet:not([hidden]),[role=dialog]:not([hidden])')].map(e=>e.id||e.className).join(',')`));
const fname=await c.ev(`document.querySelector('#bmbar [data-bmfolder] bdi')?.textContent.trim()`);
await drag('Delta',fname,0.5); console.log('Delta dans le dossier', await order());
// clic gauche sur un favori : ouvre la page
const [x,y,w,h]=await pos('Alpha'); for (const type of ['mousePressed','mouseReleased']) await c.send('Input.dispatchMouseEvent',{type,x:x+w/2,y:y+h/2,button:'left',buttons:1,clickCount:1});
await sleep(2500); console.log('clic Alpha →', await c.ev(`window.qafila.tabs.list().then(x=>x.find(t=>t.selected).url)`));
// clic sur le dossier : menu déroulant
const [fx2,fy2,fw,fh]=await pos(fname); for (const type of ['mousePressed','mouseReleased']) await c.send('Input.dispatchMouseEvent',{type,x:fx2+fw/2,y:fy2+fh/2,button:'left',buttons:1,clickCount:1});
await sleep(800); console.log('menu du dossier :', await c.ev(`[...document.querySelectorAll('[data-bmm-open]')].map(e=>(e.querySelector('bdi')?.textContent||'').trim()).join(',')`));
child.kill(); process.exit(0);
