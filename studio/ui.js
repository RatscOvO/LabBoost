'use strict';
const $=id=>document.getElementById(id), all=q=>[...document.querySelectorAll(q)];
const historyList=new Map(),activities=[];let loginVersion=0;
const peers=new Map(),pending=new Map(),secret=location.hash.slice(1)||sessionStorage.getItem('studio-token');
if(!secret){document.querySelector('main').textContent='本机连接已过期，请重新运行启动-LabBoost.bat 并按 1。';throw Error('请用启动器打开页面')}
sessionStorage.setItem('studio-token',secret);history.replaceState(null,'','/');
const ws=new WebSocket('ws://'+location.host+'/link',secret);
let seq=0,current=null,page='home',busy=0,local={},lastAction=Date.now(),toastTimer,follow=false,transferring=false;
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
 updateHome();$('island').textContent='已离线 · 请用启动器重新打开';notify('本机服务已断开',true)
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
let poolView=null, poolChecked=0, lastInput=Date.now(), moment=null;
for(const name of ['pointerdown','keydown','wheel'])document.addEventListener(name,()=>{const wake=Date.now()-lastInput>120000;lastInput=Date.now();if(wake)updateHome()},{passive:true});
try{
 const scene=localStorage.getItem('lb-scene');
 if([...$('scene').options].some(o=>o.value===scene))$('scene').value=scene
}catch{}
function sensePool(s){
 const held=s.queue.rows.filter(r=>r.state==='held').length;
 const shared=s.files.filter(f=>f.mine);
 const summary={downloads:s.downloads,held,paused:s.job?.paused,active:!!s.job,online:s.online,host:!!s.host,
  mine:shared.length,public:shared.filter(f=>f.visible).length,clips:s.clips.filter(c=>c.mine).length,
  incoming:s.clips.filter(c=>!c.mine).length,nearby:s.publicFiles.length,
  temp:s.files.filter(f=>!f.mine&&f.expires).length,queue:s.queue.rows.length,
  percent:s.job?.total?Math.min(100,Math.floor(s.job.done/s.job.total*100)):null};
 if(poolView){
  const report=(message,action)=>{
   moment={message,until:Date.now()+15000};
   addEvent('共享池',action);say(message)
  };
  if(summary.downloads>poolView.downloads)report('校验通过，文件收好啦。','下载校验通过');
  else if(summary.incoming>poolView.incoming)report('收到了共享文字，复制前先核对一下哦。','收到共享文字');
  else if(summary.temp>poolView.temp)report('临时区有新文件，记得在到期前保存。','收到临时文件');
  else if(summary.nearby>poolView.nearby)report('附近有新文件，先看看是谁发的吧。','发现公开文件')
 }
 poolChecked=Date.now();poolView=summary;
 updateHome()
}
function neneStatus(h){
 const s=Date.now()-poolChecked<12000?poolView:null;
 if(ws.readyState>=2)return ['warn','连接断开','本机服务已断开，请重新启动工作台。'];
 if(ws.readyState===0)return ['busy','准备中','正在连接本机服务…'];
 if(current?.error)return ['warn','检查连接','暂时读不到 '+current.title+' 的状态，请检查连接。'];
 if(current?.data?.mem>=90||current?.data?.cpu>=95)return ['warn','负载较高',current.title+' 有点忙，先保存一下作业吧。'];
 if(s?.paused||s?.held&&!s.active)return ['warn','等待续传','有文件还没传完，去下载队列看看来源是否在线吧。'];
 if(s?.host&&!s.online)return ['warn','等待重连','暂时联系不上房主，我会继续尝试。'];
 if(s?.active)return ['busy','传输中','我在处理共享文件'+(s.percent===null?'…':'，当前进度 '+s.percent+'%。')+' 请保持工作台开启。'];
 if(busy)return ['busy','专注中','正在处理 '+busy+' 项任务，点顶部状态条查看记录。'];
 if(moment?.until>Date.now())return ['happy','新消息',moment.message];
 if(s?.public)return ['happy','公开分享中','你有 '+s.public+' 份文件可免码下载，下课前记得停止共享。'];
 if(s?.temp||s?.incoming)return ['happy','有新内容','池里有 '+s.temp+' 份限时文件、'+s.incoming+' 条同学发来的文字。'];
 if(Date.now()-lastInput>120000)return ['sleep','小憩中　zZ','我眯一小会儿……回来后点一下工作台就好。'];
 if(current)return ['happy','已连接','已选中 '+current.title+'，我陪你一起检查实验环境。'];
 if(s?.nearby)return ['happy','附近分享','附近有 '+s.nearby+' 份公开文件。点下方共享池就能查看。'];
 return h<5||h>=22?['sleep','夜读中　☾','还在做实验呀？收工前，我陪你检查一遍。']:
 h>=11&&h<14?['happy','午间休息','先把作业保存好，再去吃饭吧。下午见。']:
 ['happy','准备就绪','在 Linux 中运行 ip -br a 查看地址，再连接虚拟机。']
}
function showChecks(){
 const box=$('checkRows');box.replaceChildren();
 const row=(text,alert=false)=>{const el=document.createElement('p');el.textContent=text;if(alert)el.className='attention';box.append(el)};
 row(peers.size?'还有 '+peers.size+' 台虚拟机连接中，退出前请保存远端工作。':'当前没有 SSH 连接。',!!peers.size);
 row(busy||transferring?'工作台仍有任务在处理，请等待结束。':'当前没有正在处理的工作台任务。',!!busy||transferring);
 if(window.nenePool){
  const s=poolView;
  if(!s||Date.now()-poolChecked>12000)row('无法确认共享状态，请打开共享池核实。',true);
  else{
   row((s.active?'正在处理共享文件。':'')+'下载队列 '+s.queue+' 项，其中 '+s.held+' 项待恢复。',!!s.queue||s.active);
   row('我提供的文件 '+s.mine+' 份，其中免码公开 '+s.public+' 份。已发布文字 '+s.clips+' 条。',!!s.mine||!!s.clips);
   if(s.host)row('仍在共享池中。退出前先确认同学已经下载完成。',true)
  }
 }
 $('checkPool').hidden=!window.nenePool
}
async function inspectDesk(){
 $('quick').hidden=true;
 if(!$('checklist').open)$('checklist').showModal();
 if(window.nenePool){
  $('checkRows').textContent='正在核对共享池…';
  try{sensePool(await window.nenePool.call('state'))}catch{poolChecked=0}
 }
 showChecks()
}
for(const id of ['wrapUp','petCheck','recheck'])click(id,inspectDesk);
click('prefsCheck',()=>{$('prefs').close();return inspectDesk()});
click('checkClose',()=>$('checklist').close());
click('checkPool',()=>{$('checklist').close();tab('pool')});
function updateHome(){
 const now=new Date(),h=now.getHours();
 const period=h<5||h>=19?'night':h<8?'dawn':h<17?'day':'sunset';
 document.body.classList.toggle('paper',$('scene').value==='paper');
 document.body.dataset.scene=['auto','paper'].includes($('scene').value)?period:$('scene').value;
 $('day').textContent=now.toLocaleDateString('zh-CN',{month:'long',day:'numeric',weekday:'long'})+'　 /　 NENE OS';
 const greeting=h<5?'夜深了':h<11?'早上好':h<14?'中午好':h<18?'下午好':'晚上好';
 $('hello').textContent=greeting+'，'+(current?'继续实训吧':'准备好了吗？');
 const lost=ws.readyState>=2;
 const [state,label,message]=neneStatus(h);
 $('feeling').dataset.state=state;$('feeling').textContent=label;
 $('tip').textContent=message;
 if(Date.now()-lastAction>8000){
  $('pet').dataset.mood=state;
  $('bubble').textContent=state==='happy'&&!(moment?.until>Date.now())?'点我打开快捷菜单':message
 }
 $('first').textContent=current?'进入终端 →':'＋ 连接虚拟机';
 $('add').disabled=$('first').disabled=lost;
}
function latest(){
 const box=$('latest');box.replaceChildren();
 if(!activities.length)box.textContent='连接、传输和任务记录会显示在这里。';
 for(const item of activities.slice(0,3)){
  const line=document.createElement('div');
  line.textContent=item.at+'　'+item.title+' · '+item.action;
  box.append(line)
 }
}
$('scene').onchange=()=>{try{localStorage.setItem('lb-scene',$('scene').value)}catch{}updateHome()};
setInterval(updateHome,30000);
click('resume',()=>$('recent').click());
click('more',()=>$('island').click());
click('sendKit',()=>{if(!current){tab('shell');return login()}tab('shell');$('kit').click()});
for(const b of all('[data-open]'))b.onclick=guarded(()=>{
 if(!current&&b.dataset.open!=='ai'){tab(b.dataset.open);return login()}
 tab(b.dataset.open)
});
latest();
function render(){
 updateHome();
 $('fleet').replaceChildren(...($('showLocal').checked?[card(local.name||'Windows · 本机',local)]:[]),...[...peers.values()].map(p=>card(p.title,p.data||{},p)));
 $('island').textContent=ws.readyState>=2?'已离线 · 重新启动工作台':ws.readyState===0?'连接本机中…':busy?'●  '+busy+' 项任务执行中':'●  '+peers.size+' 台虚拟机在线　·　'+new Date().toLocaleTimeString('zh-CN',{hour12:false});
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
 document.body.dataset.page=name;
 $('vmTarget').hidden=name==='pool'||name==='windowsTools'||name==='storageTools';if(name==='pool')refreshPool();
 $('desk').hidden=name!=='home';
 document.querySelector('article').hidden=name==='home';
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
click('add',login);click('first',()=>current?tab('shell'):login());click('cancel',()=>$('login').close());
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
  if(window.nenePool&&f.file){
   const line=document.createElement('div'),share=document.createElement('button');
   line.className='row remoteShare';share.textContent='共享到池';
   share.onclick=()=>{tab('pool');poolDo('remote',{id:p.id,path:full})};
   line.append(b,share);$('listing').append(line)
  }else $('listing').append(b)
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
option('showIntro','显示欢迎卡片',on=>{document.body.classList.toggle('noIntro',!on);$('welcome').style.display=on?'':'none'});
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
tab('home');render();
function speed(p,n,began){
 const elapsed=Math.max(0.01,(performance.now()-began)/1000);
 $('rate').textContent=p.title+'　'+(n/1048576).toFixed(2)+' MiB　平均 '+(n/1048576/elapsed).toFixed(2)+' MiB/s'
}
function addEvent(title,action,detail=''){
 activities.unshift({title,action,detail:detail.slice(0,8192)+(detail.length>8192?'\n… 仅保留前 8192 字符':''),at:new Date().toLocaleTimeString('zh-CN',{hour12:false})});
 if(activities.length>40)activities.pop();latest();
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
click('clearTasks',()=>{activities.length=0;latest();$('results').replaceChildren();drawEvents()});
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

// The isolated desktop bridge exposes pool actions only. Browser Studio stays local.
let openMarker=null;
let poolPending=false,lastFiles='',lastNetworks='',lastNearby='',poolReading=false;
const poolBytes=n=>n<1024?n+' B':n<1048576?(n/1024).toFixed(1)+' KiB':n<1073741824?(n/1048576).toFixed(1)+' MiB':(n/1073741824).toFixed(2)+' GiB';
async function poolDo(op,arg){
 const control=['pause','resume','cancel','clip','copyClip'].includes(op);
 if(poolPending&&!control)return;
 if(!control)poolPending=true;
 $('poolError').textContent='';
 try{
  const publish=['drop','temporary','folder','publish'].includes(op);
  const visible=publish&&$('publicOnce').checked;
  if(publish)$('publicOnce').checked=false;
  if(op==='drop')await window.nenePool.drop(arg,visible);else await window.nenePool.call(op,publish?{visible,payload:arg}:arg);
  if(op==='clip'){$('clipText').value='';notify(arg?'文字已共享':'已撤回')}
  if(op==='copyClip')notify('已复制，执行命令前请先核对内容');
  if(['create','join','leave'].includes(op)){
   $('clipText').value='';
   $('poolFind').value='';$('poolCode').value='';$('publicOnce').checked=false;$('poolIp').value='';lastNearby='';
   addEvent('共享池',({create:'已创建',join:'已加入',leave:'已退出'})[op])
  }
 }catch(e){$('poolError').textContent=e.message.replace(/^.*?Error: /,'')+'　请核对网络、共享码、系统时间和文件状态。'}
 finally{if(!control)poolPending=false;refreshPool()}
}
function poolFiles(files){
 const q=$('poolFind').value.trim().toLowerCase();
 files=files.filter(f=>f.expires||f.name.toLowerCase().includes(q));
 $('poolTotal').textContent=files.length+' 个文件 · 去重后 '+poolBytes(files.reduce((n,f)=>n+f.size,0));
 const marker=q+'|'+JSON.stringify(files);
 if(lastFiles===marker)return;
 lastFiles=marker;
 const list=$('poolList');list.replaceChildren();$('tempList').replaceChildren();
 if(!files.length)list.textContent=q?'没有符合条件的文件。':'池里还没有文件，点「共享文件」放入第一份作业吧。';
 for(const f of files){
  const row=document.createElement('div'),name=document.createElement('strong'),detail=document.createElement('small'),btn=document.createElement('button');
  row.className='row';name.textContent=f.name;name.title='SHA-256 '+f.id;
  detail.textContent=poolBytes(f.size)+' · '+(f.mine?(f.visible?'我已公开 · 免配对':'我提供的 · 仅池内'):f.copies+' 个来源'+(f.localCache?' · 已预缓存':'')+(f.helpers?' · '+f.helpers+' 台缓存':''));
  btn.textContent=f.mine?'停止共享':'下载';btn.onclick=()=>poolDo(f.mine?'remove':'download',f.id);
  row.append(name,detail,btn);speedButton(row,f);
  if(!f.mine&&!f.expires&&/\.(vmdk|vhdx?|vdi|ova|qcow2|img|iso|zip)$/i.test(f.name)){
   const delta=document.createElement('button');delta.textContent='增量另存';
   delta.title='先选旧文件，再另存完整副本。仅复用相同位置的匹配块。';
   delta.onclick=()=>poolDo('delta',f.id);row.append(delta)
  }
  if(f.saved&&!f.mine&&!f.expires){
   const relay=document.createElement('button');relay.textContent='接力共享';
   relay.onclick=()=>{if(confirm('将已下载的「'+f.name+'」重新校验后共享给全池成员？即使原提供者停止共享，其他人仍可从你这里下载。'))poolDo('relay',f.id)};
   row.append(relay)
  }
  if(f.expires){detail.textContent+=' · '+new Date(f.expires).toLocaleTimeString()+' 到期';$('tempList').append(row)}
  else list.append(row)
 }
}
let lastClips='';
function showSharedText(clips){
 const marker=JSON.stringify(clips);if(marker===lastClips)return;lastClips=marker;
 const box=$('clipList');box.replaceChildren();
 for(const c of clips){
  const line=document.createElement('div'),label=document.createElement('small'),copy=document.createElement('button'),pre=document.createElement('pre');
  label.textContent=(c.mine?'我':c.ip)+' · '+new Date(c.until).toLocaleTimeString()+' 到期';
  copy.textContent='复制';copy.onclick=()=>poolDo('copyClip',c);pre.textContent=c.text;
  line.append(label,pre,copy);box.append(line)
 }
}
let queueKey='';
function showQueue(q){
 const key=JSON.stringify(q);if(key===queueKey)return;
 queueKey=key;$('queueBox').hidden=!q.rows.length&&!q.warning;
 const box=$('queueRows');box.textContent=q.warning;
 for(const [index,r] of q.rows.entries()){
  const line=document.createElement('div'),name=document.createElement('strong'),status=document.createElement('small');
  line.className='row';name.textContent=r.name;
  status.textContent=r.state==='active'?'正在处理':r.state==='waiting'?'排队中':(r.error||'待恢复')+' · 已保留 '+poolBytes(r.done);
  line.append(name,status);
  function option(text,op){
   const btn=document.createElement('button');btn.textContent=text;
   btn.onclick=()=>{if(op!=='discard'||confirm('移除该任务并删除对应的未完成数据？'))poolDo(op,r.token)};
   line.append(btn)
  }
  if(r.state==='held'){
   if(r.available)option('继续','continue');else status.textContent+=' · 等待来源'
  }
  if(r.state!=='active'){
   if(index>0&&q.rows[index-1].state!=='active')option('上移','up');
   option('移除','discard')
  }
  box.append(line)
 }
}
async function refreshPool(){
 if(poolReading||!window.nenePool)return;
 poolReading=true;
 try{
  const s=await window.nenePool.call('state');
  sensePool(s);
  const temps=s.files.filter(f=>f.expires).length;
  $('nearbyHint').textContent='附近公开 '+s.publicFiles.length+' 份 · '+(s.host?'临时文件 '+temps+' 份 · 共享文字 '+s.clips.length+' 条':'发现 '+s.found.length+' 个池 · 配对查看临时文件和文字');
  if(s.publicFiles.length)$('nearbyHint').textContent+=' · '+s.publicFiles[0].name.slice(0,36);
  if(page!=='pool')return;
  const marker=JSON.stringify(s.publicFiles.map(f=>[f.id,f.name,f.size,f.sources[0],f.expires]));
  $('publicPanel').hidden=!!s.host&&!s.publicFiles.length;
  if(marker!==openMarker){
   openMarker=marker;const box=$('publicRows');box.textContent=s.publicFiles.length?'':'还没有人公开文件。';
   for(const f of s.publicFiles){
    const row=document.createElement('div'),title=document.createElement('strong'),meta=document.createElement('small'),btn=document.createElement('button');
    row.className='row';title.textContent=f.name;meta.textContent=f.sources[0]+' · '+poolBytes(f.size)+(f.expires?' · '+new Date(f.expires).toLocaleTimeString()+' 到期':'');
    btn.textContent='下载';btn.onclick=()=>poolDo('download',f.id);row.append(title,meta,btn);speedButton(row,f);box.append(row)
   }
  }
  $('poolNotice').textContent=s.notice;$('poolTask').hidden=!s.job;
  if(s.job){
   const j=s.job,ratio=j.done/(j.total||1);
   $('poolPause').hidden=!j.downloading;$('poolPause').textContent=j.paused?'继续':'暂停';
   $('poolPause').disabled=!!j.paused&&!!s.host&&!s.online&&!j.guest;
   const eta=j.eta==null?'':j.eta>60?Math.ceil(j.eta/60)+' 分钟':j.eta+' 秒';
   const status=j.paused?j.reason:j.speed?poolBytes(j.speed)+'/s · '+(j.speed*8/1e6).toFixed(1)+' Mbps · 预计剩余 '+eta:'';
   $('poolLabel').textContent=j.label+'　'+Math.floor(ratio*100)+'% · '+poolBytes(j.done)+' / '+poolBytes(j.total)+'　'+status+(j.reused?' · 本地复用 '+poolBytes(j.reused):'');
   $('poolProgress').value=ratio
  }
  showSharedText(s.clips);showQueue(s.queue);$('poolLobby').hidden=!!s.host;$('poolRoom').hidden=$('poolLeave').hidden=!s.host;
  $('poolStatus').textContent=s.host?(s.online?s.count+' 台在线 · '+s.files.length+' 个文件':'房主暂时离线，正在重试'):'本地发现中';
  $('poolToken').textContent=s.code||'';
  if(!s.host){
   const nets=JSON.stringify(s.addresses);
   if(nets!==lastNetworks){
    lastNetworks=nets;$('poolNic').replaceChildren(...s.addresses.map(a=>new Option(a.name+' · '+a.ip,a.ip)));
    if(!s.addresses.length)$('poolNic').add(new Option('请先连接局域网',''))
   }
   const nearby=JSON.stringify(s.found);
   if(nearby!==lastNearby){
    lastNearby=nearby;
    if(s.found.length===1&&!$('poolIp').value)$('poolIp').value=s.found[0];
    $('poolNearby').textContent=s.found.length?'发现共享池　':s.warning||'正在查找附近的共享池，也可以手动填写地址。';
    for(const ip of s.found){const b=document.createElement('button');b.textContent=ip;b.onclick=()=>{$('poolIp').value=ip;$('poolCode').focus()};$('poolNearby').append(b)}
   }
   $('poolCreate').disabled=poolPending||!s.addresses.length;$('poolJoin').disabled=poolPending;return
  }
  $('poolAddress').textContent=(s.owner?'我是房主　':'房主　')+s.host;
  $('poolSecret').hidden=!s.owner;$('poolWarm').checked=!!s.warm;
  $('poolBytes').textContent=poolBytes(s.cached)+' / 32 MiB';
  poolFiles(s.files);
  $('poolLeave').disabled=poolPending||!!s.job;
  $('tempAdd').disabled=$('poolFolder').disabled=$('poolAdd').disabled=poolPending||!!s.job||!s.online;
  for(const b of all('#poolList button,#tempList button'))b.disabled=poolPending||(!!s.job&&!['下载','增量另存'].includes(b.textContent))||(!s.online&&b.textContent!=='停止共享')
 }catch(e){$('poolError').textContent=e.message}finally{poolReading=false}
}
if(window.nenePool){
 $('nearbyHome').hidden=false;$('nearbyHome').onclick=()=>tab('pool');
 $('poolCode').oninput=()=>{$('poolCode').value=$('poolCode').value.replace(/[^0-9]/g,'')};
 $('poolCode').onkeydown=e=>{if(e.key==='Enter')$('poolJoin').click()};
 refreshPool();
 $('clipSend').onclick=()=>{const msg=$('clipText').value;if(msg.trim())poolDo('clip',msg)};
 $('clipClear').onclick=()=>poolDo('clip','');
 $('tempAdd').onclick=()=>poolDo('temporary',Number($('tempMinutes').value));
 $('poolFind').oninput=refreshPool;
 $('poolPause').onclick=()=>poolDo($('poolPause').textContent==='继续'?'resume':'pause');
 $('poolTab').hidden=false;
 $('poolFolder').onclick=()=>poolDo('folder');
 const zone=$('poolDrop');
 zone.ondragover=e=>{e.preventDefault();zone.classList.add('over')};
 zone.ondragleave=()=>zone.classList.remove('over');
 zone.ondrop=e=>{
  e.preventDefault();zone.classList.remove('over');
  if(poolPending){notify('先完成当前传输，再拖入文件',true);return}
  poolDo('drop',Array.from(e.dataTransfer.files))
 };
 $('poolCreate').onclick=()=>poolDo('create',$('poolNic').value);
 $('poolJoin').onclick=()=>poolDo('join',{ip:$('poolIp').value.trim(),code:$('poolCode').value.trim()});
 $('poolLeave').onclick=()=>{if(confirm('退出将停止提供文件、清空内存缓存。房主退出将结束本次共享池。'))poolDo('leave')};
 $('poolWarm').onchange=()=>poolDo('warm',$('poolWarm').checked);
 $('poolAdd').onclick=()=>poolDo('publish');$('poolStop').onclick=()=>{if(confirm('取消当前任务？未完成的下载数据将被删除。'))poolDo('cancel')};
 setInterval(()=>{if(page==='pool')refreshPool()},800);
 setInterval(()=>{if(page!=='pool')refreshPool()},3000)
}

if(window.nenePool){
 $('windowsHome').hidden=$('windowsTab').hidden=false;
 $('windowsHome').onclick=()=>tab('windowsTools');
 const messages={
  web:'已请求打开原版浏览器控制台。保留命令窗口，无法打开时查看窗口内的提示。',
  admin:'请查看 Windows 权限提示。若取消授权，仍可使用普通模式。',
  download:'请在下载窗口中查看进度。缓存位于 WindowsTools 下的 app/cache。',
  menu:'请切换到原版菜单，按 5 进行系统优化，按 4 安装软件和运行库。',
  check:'体检已发起，请在命令窗口查看结果。'
 };
 const buttons=all('[data-windows]');
 for(const b of buttons)b.onclick=async()=>{
  const mode=b.dataset.windows;
  for(const el of buttons)el.disabled=true;
  try{
   const ok=await window.nenePool.call('windows',mode);
   $('windowsStatus').textContent=ok?messages[mode]:'已取消。';
   if(ok)addEvent('Windows 工具箱','请求打开 · '+(b.querySelector('b')||b).textContent.trim())
  }catch(e){$('windowsStatus').textContent=e.message}
  finally{setTimeout(()=>{for(const el of buttons)el.disabled=false},1200)}
 }
}

function speedButton(row,f){
 if(f.mine||!f.size)return;
 const b=document.createElement('button');b.textContent='测速';b.title='从该文件只读最多 16 MiB，不写本机磁盘';
 b.onclick=()=>poolDo('benchmark',f.id);row.append(b)
}
if(window.nenePool){
 $('storageTab').hidden=false;
 const call=(op,arg)=>window.nenePool.call(op,arg);
 const box=$('storageTools'),out=$('storageMessage');
 function bind(id,fn){$(id).onclick=()=>runStorage(fn)}
 async function runStorage(fn){
  if(box.dataset.pending)return;
  box.dataset.pending='yes';
  const buttons=[...box.querySelectorAll('button,input')].filter(x=>!x.disabled);
  for(const b of buttons)b.disabled=true;
  out.textContent='宁宁正在检查，请稍候…';
  const timer=setInterval(async()=>{try{const msg=await call('storageStatus');if(msg&&box.dataset.pending)out.textContent=msg}catch{}},700);
  try{out.textContent=await fn()||'已取消操作。'}
  catch(e){out.textContent=e.message.replace(/^.*?Error: /,'')}
  finally{clearInterval(timer);delete box.dataset.pending;for(const b of buttons)b.disabled=false}
 }
 const el=(tag,text)=>{const node=document.createElement(tag);node.textContent=text;return node};
 let picks=[];
 async function scan(mode){
  const result=await call('vmScan',mode);if(!result)return;
  picks=[];$('vmRows').replaceChildren();
  for(const r of result.rows){
   const card=el('div','');card.className='vmCard';
   const chk=el('input','');chk.type='checkbox';chk.disabled=!!r.problem;
   const title=el('label','');title.append(chk,' '+r.config);
   card.append(title,el('small',r.root));
   if(r.problem)card.append(el('p','已拦截 · '+r.problem));
   else{
    const input=el('input','');input.value=r.name;input.maxLength=180;input.setAttribute('aria-label','目标文件夹名称');
    const label=el('label','新目录名　');label.append(input);
    card.append(el('small',poolBytes(r.bytes)+' · '+r.disks+' 个磁盘相关文件'),label);
    picks.push({id:r.id,chk,input})
   }
   $('vmRows').append(card)
  }
  return '找到 '+result.rows.length+' 台，可选 '+picks.length+' 台。'+(result.skipped?'有 '+result.skipped+' 处无法读取。':'')+(result.limited?'已达到扫描上限，请缩小目录。':'')+' 没找到时请选择具体目录。'
 }
 bind('scanCommon',()=>scan('common'));bind('scanDir',()=>scan('choose'));
 bind('chooseDest',async()=>{
  const dir=await call('vmDest');if(dir)$('destText').textContent=dir;
  return dir?'已选择目标位置。可填写新文件夹名，将选中的虚拟机一起放进去。':''
 });
 bind('moveMachines',async()=>{
  const items=picks.filter(p=>p.chk.checked).map(p=>({id:p.id,name:p.input.value}));
  const result=await call('vmMove',{items,folder:$('groupName').value,recycle:$('recycleOriginal').checked});
  if(result){$('vmRows').replaceChildren();picks=[];$('groupName').value='';addEvent('虚拟机整理','请核对整理结果',result)}
  $('recycleOriginal').checked=false;
  return result
 });
 async function handleEject(op,arg,d){
  const result=await call(op,arg);
  if(!result)return '已取消操作。';
  const rows=$('usbRows');rows.replaceChildren();
  addEvent('USB 磁盘','弹出请求结果',result.message);
  if(result.folders.length){
   rows.append(el('h3','本盘文件夹窗口'),el('small','这些窗口可能与占用有关。关闭窗口可能影响同一窗口的其他标签页。'));
   for(const f of result.folders){
    const line=el('div','');line.className='row';
    const close=el('button','关闭此窗口…');
    close.onclick=()=>runStorage(()=>handleEject('usbResolve',{id:f.id,mode:'folder'},d));
    line.append(el('b',f.folder),close);rows.append(line)
   }
  }
  if(result.apps.length){
   rows.append(el('h3',d.letters.join('、')+' · 占用程序'),el('small','先保存所有窗口里的工作。建议先正常关闭，强制结束可能丢失未保存的内容。'));
   for(const a of result.apps){
    const line=el('div','');line.className='row';
    const close=el('button','正常关闭'),force=el('button','强制结束…');force.className='endApp';
    for(const [button,mode] of [[close,'close'],[force,'force']]){
     button.onclick=()=>runStorage(()=>handleEject('usbResolve',{id:a.id,mode},d))
    }
    line.append(el('b',a.exe+' · PID '+a.pid),close,force);rows.append(line)
   }
  }
  return result.message
 }
 bind('usbRefresh',async()=>{
  const devices=await call('usbList');$('usbRows').replaceChildren();
  for(const d of devices){
   const line=el('div','');line.className='row';
   const action=el('button','安全弹出');
   action.onclick=()=>runStorage(()=>handleEject('usbEject',d.id,d));
   line.append(el('strong',d.letters.join('  ')+' · '+d.model),el('small',poolBytes(d.bytes)+' · '+d.partitions+' 个分区'),action);
   $('usbRows').append(line)
  }
  return devices.length?'请核对设备和所有盘符。弹出将影响整块磁盘。':'没有检测到可安全请求弹出的 USB 磁盘。'
 });
}
