'use strict';
const $=id=>document.getElementById(id), all=q=>[...document.querySelectorAll(q)];
const historyList=new Map(),activities=[];let loginVersion=0;
const peers=new Map(),pending=new Map(),secret=location.hash.slice(1)||sessionStorage.getItem('studio-token');
if(!secret){document.querySelector('main').textContent='本机连接已过期，请重新运行启动-LabBoost.bat 并按 1。';throw Error('请用启动器打开页面')}
sessionStorage.setItem('studio-token',secret);history.replaceState(null,'','/');
const ws=new WebSocket('ws://'+location.host+'/link',secret);
let seq=0,current=null,page='shell',busy=0,local={},lastAction=Date.now(),toastTimer,follow=false,transferring=false;
function say(msg,mood='happy'){$('pet').dataset.mood=mood;$('bubble').textContent=msg;lastAction=Date.now()}
function notify(msg,error=false){
 clearTimeout(toastTimer);$('toast').textContent=msg;$('toast').hidden=false;
 toastTimer=setTimeout(()=>$('toast').hidden=true,4800);say(error?'遇到问题啦，看看提示':'完成啦 ✦',error?'warn':'happy')
}
function guarded(fn){return async(...args)=>{try{await fn(...args)}catch(e){notify(e.message,true)}}}
function click(id,fn){$(id).onclick=guarded(fn)}
function rpc(op,p={},args={}){
 return new Promise((resolve,reject)=>{
  if(ws.readyState!==1)return reject(Error('本机服务未连接，请重新启动'));
  const n=++seq,timer=setTimeout(()=>{pending.delete(n);reject(Error('请求超时，请核对远端状态'))},op==='ask'?96000:36000);
  pending.set(n,{resolve,reject,timer});ws.send(JSON.stringify({...args,n,op,id:p.id}));
 });
}
function selected(){if(!current||!peers.has(current.id))throw Error('先选择一台已连接的 Linux');return current}
function removePeer(p){
 if(!p)return;peers.delete(p.id);addEvent(p.title,'已断开');p.term?.dispose();p.pane?.remove();
 if(current===p)select(peers.values().next().value||null);
 render();notify(p.title+' 已断开',true)
}
ws.onmessage=e=>{
 const a=JSON.parse(e.data),p=peers.get(a.id);
 if(a.event==='output')p?.term?.write(a.data);
 if(a.event==='end'&&p){p.open=false;p.term?.writeln('\r\n会话已结束，点「开启终端」重新连接。')}
 if(a.event==='closed')removePeer(p);
 const wait=pending.get(a.n);
 if(wait){clearTimeout(wait.timer);pending.delete(a.n);a.error?wait.reject(Error(a.error)):wait.resolve(a.result)}
};
ws.onclose=()=>{
 for(const t of pending.values()){clearTimeout(t.timer);t.reject(Error('连接已关闭'))}pending.clear();
 for(const p of peers.values())removePeer(p);
 $('island').textContent='已离线 · 请用启动器重新打开';notify('本机服务已断开',true)
};
function card(title,stats,p){
 const el=document.createElement(p?'button':'div');el.className='card'+(p&&current===p?' sel':'');
 const head=document.createElement('b');head.textContent=title;el.append(head);
 const sub=document.createElement('small');el.append(sub);
 sub.textContent=p?.error?'数据过期 · '+p.error:stats.up!=null?'运行 '+Math.floor(stats.up/3600)+'h '+Math.floor(stats.up%3600/60)+'m'+(stats.disk?'　根分区 '+stats.disk:''):'等待采样';
 for(const [key,label] of [['cpu','CPU'],['mem','RAM']]){
  const v=stats[key],row=document.createElement('div');row.className='metric';
  const bar=document.createElement('span'),i=document.createElement('i');bar.className='bar';i.style.width=(Number.isFinite(v)?Math.max(0,Math.min(100,v)):0)+'%';
  bar.append(i);row.append(label,bar,Number.isFinite(v)?v+'%':'—');el.append(row)
 }
 if(p&&stats.addresses?.length){
  const detail=document.createElement('small');detail.textContent=stats.addresses.join(' · ');el.append(detail)
 }
 if(p?.samples?.length>1&&$('showTrend').checked){
  const graph=document.createElementNS('http://www.w3.org/2000/svg','svg');
  graph.setAttribute('viewBox','0 0 240 32');graph.setAttribute('class','spark');
  for(const k of ['cpu','mem']){
   const line=document.createElementNS(graph.namespaceURI,'polyline');
   line.setAttribute('points',p.samples.map((item,i)=>Number.isFinite(item[k])?((36-p.samples.length+i)*6.8)+','+(31-item[k]*.3):'').join(' '));
   line.setAttribute('stroke',k==='cpu'?'#238d81':'#9275b9');graph.append(line)
  }
  el.append(graph)
 }
 if(p)el.onclick=()=>{if(p!==current)select(p)};return el
}
function render(){
 $('welcome').hidden=!!peers.size;
 $('fleet').replaceChildren(...($('showLocal').checked?[card(local.name||'Windows · 本机',local)]:[]),...[...peers.values()].map(p=>card(p.title,p.data||{},p)));
 $('island').textContent=busy?'●  '+busy+' 项任务执行中':'●  '+peers.size+' 台虚拟机在线　·　'+new Date().toLocaleTimeString('zh-CN',{hour12:false});
 $('bye').hidden=!current;
}
function stopFollow(){follow=false;$('follow').textContent='持续刷新'}
function select(p){
 current=p;stopFollow();$('rate').textContent='';if(!transferring)$('progress').value=0;$('sent').hidden=!p?.kit;$('sent').textContent=p?.kit||'';
 $('target').textContent=p?p.title:'还没有选中虚拟机';
 for(const id of ['slog','nlog','planOut','brief','answer','listing'])$(id).replaceChildren();
 for(const id of ['ip','gw','dns','dev','question'])$(id).value='';
 $('path').value=p?.dir||'.';
 for(const item of peers.values())if(item.pane)item.pane.hidden=item!==p;
 render();tab(page);
}
function tab(name){
 page=name;stopFollow();
 for(const b of all('[data-tab]')){$(b.dataset.tab).hidden=b.dataset.tab!==page;b.classList.toggle('active',b.dataset.tab===page)}
 if(page==='files'&&current)guarded(()=>list(current,current.dir||'.'))();
 if(page==='network'&&current)$('interfaces').click();
 if(page==='shell')fit();
 if(page==='batch'){
  $('checks').replaceChildren();
  for(const p of peers.values()){
   const label=document.createElement('label'),box=document.createElement('input');box.type='checkbox';box.value=p.id;
   label.append(box,p.title);$('checks').append(label)
  }
 }
 if(page==='ai')summary();
}
for(const b of all('[data-tab]'))b.onclick=()=>tab(b.dataset.tab);
function fit(){const p=current;if(p?.term&&page==='shell')requestAnimationFrame(()=>{if(p===current&&p.pane.isConnected){p.fit.fit();p.term.focus();resize(p)}})}
function resize(p){if(p.open)rpc('resize',p,{cols:p.term.cols,rows:p.term.rows}).catch(()=>{})}
window.addEventListener('resize',fit);
async function launch(){
 const p=selected();
 if(!p.term){
  p.term=new Terminal({cursorBlink:true,fontSize:14,fontFamily:'Consolas, monospace',scrollback:3000,theme:{background:'#24243a',foreground:'#eef1ff',cursor:'#91e4cd'}});
  p.fit=new FitAddon.FitAddon();p.term.loadAddon(p.fit);
  p.pane=document.createElement('div');p.pane.className='pane';$('terms').append(p.pane);p.term.open(p.pane);
  p.term.onData(text=>{if(current===p&&p.open)rpc('input',p,{text}).catch(e=>notify(e.message,true))});
 }
 if(!p.open&&!p.opening){p.opening=true;try{await rpc('shell',p);p.open=true;addEvent(p.title,'交互终端已开启')}finally{p.opening=false}}
 fit()
}
click('start',launch);click('paste',async()=>{const p=selected();if(!p.open)throw Error('请先开启终端');const txt=await navigator.clipboard.readText();if(p===current&&confirm('粘贴到 '+p.title+'？包含换行的内容可能执行。'))p.term.paste(txt)});
click('bye',async()=>{const p=selected();if(confirm('断开 '+p.title+'？终端和传输都会关闭。'))await rpc('bye',p)});
function login(record){if(peers.size>=8)throw Error('最多 8 台虚拟机');loginVersion++;
 $('alias').value=record?.alias||'';
 if(record?.host){$('host').value=record.host;$('user').value=record.user;$('port').value=record.port}
 $('reason').textContent='';$('login').showModal()}
click('add',login);click('first',login);click('cancel',()=>$('login').close());
$('login').onclose=()=>{loginVersion++;$('password').value='';$('key').value=''};
$('join').onsubmit=async e=>{
 e.preventDefault();$('enter').disabled=true;$('reason').textContent='读取指纹中…';
 const version=loginVersion,alias=$('alias').value.trim();
 const host=$('host').value.trim(),port=Number($('port').value),user=$('user').value.trim(),base={host,port,user};
 try{
  const {fp,kind}=await rpc('connect',{},base);
  if(version!==loginVersion||!$('login').open)return;
  const stored=[...historyList.values()].find(v=>v.host===host&&v.port===port);
  if(stored&&stored.fp!==fp)throw Error('主机指纹发生变化，已中止。确认重装或换机后再忘记旧记录。');
  const type=kind.includes('ed25519')?'ed25519':kind.includes('rsa')?'rsa':'ecdsa';
  if(!confirm(host+':'+port+'　'+kind+'\n'+fp+'\n\n请在虚拟机运行并核对：\nssh-keygen -lf /etc/ssh/ssh_host_'+type+'_key.pub -E sha256\n\n确认完全相同后登录？')){$('reason').textContent='已取消';return}
  $('reason').textContent='正在登录…';
  const file=$('key').files[0],pw=$('password').value;
  if(file&&file.size>64000)throw Error('请选择 SSH 私钥文件');
  const auth=file?{key:await file.text(),passphrase:pw}:{password:pw};
  const {id}=await rpc('connect',{}, {...base,fp,...auth});
  if(version!==loginVersion||!$('login').open){await rpc('bye',{id});return}
  const p={id,title:(alias?alias+' · ':'')+user+'@'+host+':'+port,user,host,port,samples:[]};
  historyList.set(user+'@'+host+':'+port,{host,user,port,alias,fp,title:p.title});addEvent(p.title,'登录成功');
  peers.set(id,p);$('login').close();select(p);refresh(p);say('连接成功，开工啦 ✦')
 }catch(err){$('reason').textContent=err.message}finally{$('enter').disabled=false}
};
async function refresh(p){
 if(p.loading)return;p.loading=true;
 try{p.data=await rpc('stats',p);p.samples.push(p.data);if(p.samples.length>36)p.samples.shift();p.error='';if(p.data.mem>=90||p.data.cpu>=95)say('负载有点高，请保存作业','warn')}
 catch(e){p.error=e.message}finally{p.loading=false;render()}
}
async function tick(){
 if(ws.readyState!==1)return;
 for(const p of peers.values())refresh(p);
 local=await rpc('host');render();
 if(follow&&!document.hidden&&!logBusy)$('logs').click();
 if(Date.now()-lastAction>120000){$('bubble').textContent='休息一下吧… zZ';$('pet').dataset.mood='sleep'}
}
ws.onopen=guarded(tick);setInterval(guarded(tick),5000);
function result(r){return r.out+r.err+'\n退出码 '+(r.code??'未知')}
async function job(fn){busy++;render();say('正在处理哦…','busy');try{return await fn()}finally{busy--;render();if(!busy)say('任务已结束，看看结果吧')}}
click('run',async()=>{
 const targets=all('#checks input:checked').map(b=>peers.get(b.value)).filter(Boolean),cmd=$('cmd').value.trim();
 if(!targets.length||!cmd)throw Error('请选择目标并填写命令');
 if(!confirm('将直接执行，请逐条核对\n'+targets.map(p=>p.title).join('\n')+'\n\n'+cmd))return;
 $('run').disabled=true;$('results').replaceChildren();
 try{await job(()=>Promise.all(targets.map(async p=>{
  const line=document.createElement('div');$('results').append(line);line.textContent=p.title+'…';
  try{const r=await rpc('exec',p,{cmd});line.textContent=p.title+'\n'+result(r)+'\n';addEvent(p.title,'批量命令 · 退出码 '+(r.code??'未知'),result(r))}catch(e){line.textContent=p.title+'　'+e.message;addEvent(p.title,'命令失败',e.message)}
 })))}finally{$('run').disabled=false}
});
let logBusy=false;
async function service(act){
 const p=selected(),name=$('service').value.trim();
 if(!/^[a-zA-Z0-9][a-zA-Z0-9_@.-]{0,100}$/.test(name))throw Error('服务名无效');
 const unit=name.endsWith('.service')?name:name+'.service',modify=!['logs','status'].includes(act);
 if(modify&&/^(ssh|sshd|network|NetworkManager|systemd-networkd|firewalld)\b/i.test(unit))throw Error('远程连接所需服务仅供查看');
 const cmd=act==='logs'?'journalctl --no-pager -n 60 -u '+unit:(modify&&p.user!=='root'?'sudo -n ':'')+'systemctl --no-pager '+act+' '+unit;
 if(modify&&!confirm(p.title+'\n'+cmd))return;
 logBusy=true;
 try{const r=await rpc('exec',p,{cmd});if(modify)addEvent(p.title,act+' '+unit+' · '+r.code);if(p===current)$('slog').textContent=result(r)}finally{logBusy=false}
}
click('svc',()=>{stopFollow();return service('status')});click('logs',()=>service('logs'));
click('follow',()=>{follow=!follow;$('follow').textContent=follow?'停止刷新':'持续刷新';if(follow)$('logs').click()});
for(const b of all('[data-act]'))b.onclick=guarded(()=>{stopFollow();return service(b.dataset.act)});
click('interfaces',async()=>{const p=selected(),r=await rpc('exec',p,{cmd:'ip -br addr; ip route; nmcli device status'});if(p===current)$('nlog').textContent=result(r)});
click('plan',async()=>{
 const p=selected(),a=Object.fromEntries(['dev','mode','ip','gw','dns'].map(k=>[k,$(k).value.trim()]));
 const plan=await rpc('plan',p,a),cmd=(p.user==='root'?'':'sudo -n ')+plan.cmd;
 if(current!==p)return;$('planOut').textContent=cmd;
 if(!confirm(p.title+'\n'+cmd+'\n仅创建，不切换当前连接。'))return;
 const r=await rpc('exec',p,{cmd});
 addEvent(p.title,'创建备用配置 '+plan.name+' · '+r.code);if(current===p)$('planOut').textContent=cmd+'\n'+result(r)+(r.code===0?'\n在虚拟机本地启用：nmcli connection up '+plan.name:'')
});

let listing=0;
async function list(p,path){
 const tag=++listing;
 $('listing').replaceChildren();p.dir=null;
 const a=await rpc('ls',p,{path});
 if(p!==current||listing!==tag)return;
 p.dir=a.dir;$('path').value=a.dir;
 $('listing').textContent=a.total+' 项'+(a.total>2000?' · 只显示前 2000 项':'');
 for(const f of a.files.sort((a,b)=>Number(b.dir)-Number(a.dir)||a.name.localeCompare(b.name))){
  const b=document.createElement('button'),full=a.dir.replace(/\/$/,'')+'/'+f.name;
  b.textContent=(f.dir?'▸　':f.file?'↓　':'·　')+f.name+(f.file?'　'+(f.size/1024).toFixed(1)+' KiB':'');
  b.disabled=!f.file&&!f.dir;
  b.onclick=guarded(()=>f.dir?list(p,full):transfer(()=>download(p,full,f)));
  $('listing').append(b)
 }
}
click('load',()=>list(selected(),$('path').value));
click('up',()=>{const p=selected();if(p.dir)return list(p,p.dir+'/..')});
async function transfer(fn){
 if(transferring)throw Error('已有文件正在传输');
 transferring=true;$('progress').value=0;
 try{await job(fn);$('progress').value=100;notify('文件传输完成')}finally{transferring=false}
}
async function download(p,path,f){
 let target=null,writer=null;
 if(f.size>134217728){
  if(!window.showSaveFilePicker)throw Error('下载大文件需要支持直接存盘的浏览器，例如桌面 Edge');
  target=await window.showSaveFilePicker({suggestedName:f.name});
 }
 const key=await rpc('open',p,{path,write:false}),chunks=[];
 let size=0;const began=performance.now();
 try{
  if(target)writer=await target.createWritable();
  while(size<f.size){
   const raw=atob(await rpc('read',p,{key}));
   if(!raw.length||size+raw.length>f.size)throw Error('文件在传输中发生变化');
   const block=Uint8Array.from(raw,x=>x.charCodeAt(0));if(writer)await writer.write(block);else chunks.push(block);size+=raw.length;speed(p,size,began);
   $('progress').value=size*100/f.size;
  }
  if(writer)await writer.close()
 }catch(e){if(writer)await writer.abort().catch(()=>{});throw e}finally{await rpc('close',p,{key})}
 addEvent(p.title,'已下载 '+f.name+' · '+size+' B');
 if(writer)return;
 const link=document.createElement('a');link.href=URL.createObjectURL(new Blob(chunks,{type:'application/octet-stream'}));link.download=f.name;
 link.click();setTimeout(()=>URL.revokeObjectURL(link.href),30000)
}
async function upload(files){
 const p=selected(),dir=p.dir;if(!dir||!files.length)throw Error('请先打开远程目录并选择文件');
 if(!confirm('上传 '+files.length+' 个文件到 '+p.title+' '+dir+'？'))return;
 await transfer(async()=>{
  for(const file of files){
   const began=performance.now();
   const path=dir.replace(/\/$/,'')+'/'+file.name;
   const key=await rpc('open',p,{path,write:true});
   try{
    for(let off=0;off<file.size;off+=131072){
     const bytes=new Uint8Array(await file.slice(off,off+131072).arrayBuffer());
     let str='';for(let i=0;i<bytes.length;i+=8192)str+=String.fromCharCode(...bytes.subarray(i,i+8192));
     const n=await rpc('write',p,{key,data:btoa(str)});speed(p,n,began);$('progress').value=n*100/file.size;
     $('bubble').textContent=file.name+' '+Math.round(n*100/file.size)+'%';
    }
   }finally{await rpc('close',p,{key})}
   addEvent(p.title,'已上传 '+file.name+' · '+file.size+' B');
  }
 });
 if(current===p&&p.dir===dir)await list(p,dir);
}
$('upload').onchange=guarded(e=>{const list=Array.from(e.target.files);e.target.value='';return upload(list)});
$('drop').ondragover=e=>e.preventDefault();$('drop').ondrop=guarded(e=>{e.preventDefault();return upload(Array.from(e.dataTransfer.files))});
function summary(){
 $('brief').textContent=[...peers.values()].map((p,i)=>{
  const d=p.data||{},alerts=[];
  if(p.error)alerts.push('采样失败，检查 SSH');
  if(d.mem>=90)alerts.push('内存紧张');
  if(d.cpu>=95)alerts.push('CPU 忙');
  if(parseInt(d.disk)>=90)alerts.push('根分区空间紧张');
  if(!d.addresses?.length)alerts.push('未读到全局 IPv4，请检查 ip addr');
  return '主机 '+(i+1)+'　CPU '+(d.cpu??'—')+'%　内存 '+(d.mem??'—')+'%　根分区 '+(d.disk||'—')+'\n'+(alerts.join(' · ')||'已采样指标未触发告警')
 }).join('\n\n')||'还未连接 Linux。'
}
click('inspect',summary);
click('ask',async()=>{
 if(!$('model').value||!$('question').value.trim())throw Error('请填写本机模型名和问题');
 $('ask').disabled=true;$('answer').textContent='等待本机模型…';
 try{$('answer').textContent=await job(()=>rpc('ask',{}, {model:$('model').value.trim(),text:$('question').value+'\n'+$('brief').textContent}))}
 catch(e){$('answer').textContent='本机模型无法响应，请检查 Ollama 和模型名。'+e.message}finally{$('ask').disabled=false}
});
function option(id,label,fn){
 const el=document.createElement('label'),box=document.createElement('input');box.type='checkbox';box.id=id;box.checked=true;
 try{box.checked=localStorage.getItem('lb-'+id)!=='off'}catch{}
 box.onchange=()=>{try{localStorage.setItem('lb-'+id,box.checked?'on':'off')}catch{}fn(box.checked)};
 el.append(box,label);$('toggles').append(el);fn(box.checked)
}
option('showTrend','显示虚拟机 CPU 和内存趋势',()=>{if($('showLocal'))render()});
option('showLocal','显示本机资源卡',()=>render());
option('showPet','显示宁宁挂件',on=>$('pet').hidden=!on);
option('showIntro','显示欢迎卡片',on=>$('welcome').style.display=on?'':'none');
click('settings',()=>$('prefs').showModal());click('done',()=>$('prefs').close());
click('island',()=>{drawEvents();$('activity').showModal()});
click('hide',()=>{$('showPet').click();$('quick').hidden=true});
for(const b of all('[data-go]'))b.onclick=()=>{tab(b.dataset.go);$('quick').hidden=true};
$('petBtn').onkeydown=e=>{if(e.key==='Enter'||e.key===' '){e.preventDefault();$('quick').hidden=!$('quick').hidden}};
window.addEventListener('resize',()=>{Object.assign($('pet').style,{left:'',top:'',bottom:'',right:''})});
let drag;
$('petBtn').onpointerdown=e=>{
 const rect=$('pet').getBoundingClientRect();drag={x:e.clientX,y:e.clientY,l:rect.left,t:rect.top,moved:false};
 e.currentTarget.setPointerCapture(e.pointerId)
};
$('petBtn').onpointermove=e=>{
 if(!drag)return;
 const dx=e.clientX-drag.x,dy=e.clientY-drag.y;
 if(Math.abs(dx)+Math.abs(dy)<5)return;drag.moved=true;
 Object.assign($('pet').style,{bottom:'auto',right:'auto',left:Math.max(0,Math.min(innerWidth-120,drag.l+dx))+'px',top:Math.max(0,Math.min(innerHeight-155,drag.t+dy))+'px'})
};
$('petBtn').onpointerup=()=>{if(drag&&!drag.moved)$('quick').hidden=!$('quick').hidden;drag=null};
$('petBtn').onpointercancel=()=>drag=null;
tab('shell');render();
function speed(p,n,began){
 const elapsed=Math.max(0.01,(performance.now()-began)/1000);
 $('rate').textContent=p.title+'　'+(n/1048576).toFixed(2)+' MiB　平均 '+(n/1048576/elapsed).toFixed(2)+' MiB/s'
}
function addEvent(title,action,detail=''){
 activities.unshift({title,action,detail:detail.slice(0,8192)+(detail.length>8192?'\n… 仅保留前 8192 字符':''),at:new Date().toLocaleTimeString('zh-CN',{hour12:false})});
 if(activities.length>40)activities.pop();
 if($('activity').open)drawEvents();
}
function drawEvents(){
 $('events').replaceChildren();
 if(!activities.length)$('events').textContent='等待第一条活动…';
 for(const event of activities){
  const row=document.createElement('details'),head=document.createElement('summary');
  head.textContent=event.at+'　'+event.action;
  const info=document.createElement('small');info.textContent=event.title;head.append(info);row.append(head);
  const detail=document.createElement('pre');detail.textContent=event.detail||event.action;row.append(detail);$('events').append(row)
 }
}
click('clearTasks',()=>{activities.length=0;$('results').replaceChildren();drawEvents()});
click('closeLog',()=>$('activity').close());
function drawRecent(){
 $('saved').replaceChildren();
 if(!historyList.size)$('saved').textContent='还没有成功连接的设备。';
 for(const item of historyList.values()){
  const btn=document.createElement('button');
  const active=[...peers.values()].find(p=>p.host===item.host&&p.port===item.port&&p.user===item.user);
  btn.textContent=(active?'切换　':'重连　')+item.title;
  btn.onclick=guarded(()=>{$('history').close();active?select(active):login(item)});
  $('saved').append(btn)
 }
}
click('recent',()=>{drawRecent();$('history').showModal()});
click('closeRecent',()=>$('history').close());
click('forget',()=>{
 for(const [k,v] of historyList)if(![...peers.values()].some(p=>p.host===v.host&&p.port===v.port))historyList.delete(k);
 drawRecent()
});
const recipes={overview:'hostname\nuname -sr\nuptime\nfree -h',storage:'lsblk -f\ndf -h /',links:'ip -br address\nip route',failed:'systemctl --failed --no-pager'};
for(const button of all('[data-recipe]'))button.onclick=()=>$('cmd').value=recipes[button.dataset.recipe];
click('kit',async()=>{
 const p=selected();
 if(!confirm('向 '+p.title+' 的 SFTP 默认目录发送随包的 lab.sh？不会自动运行。'))return;
 const name=await job(()=>rpc('kit',p));p.kit='已发送到 SFTP 默认目录。在对应目录执行：bash '+name;
 if(current===p){$('sent').textContent=p.kit;$('sent').hidden=false}
 addEvent(p.title,'Linux 工具箱已发送',p.kit);notify('工具箱已发送')
});
