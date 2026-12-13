'use strict';
const os=require('node:os'),fs=require('node:fs/promises'),net=require('node:net');
const http=require('node:http'),udp=require('node:dgram'),path=require('node:path');
const {createHash,randomBytes,createCipheriv,createDecipheriv}=require('node:crypto');
const PORT=43187,CHUNK=1024*1024,LIMIT=32,HEAD=4,TTL=16000;
const hex=v=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const json=x=>Buffer.from(JSON.stringify(x));
const addr=ip=>net.isIPv4(ip)&&/^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|127\.)/.test(ip);
const ok=(v,m='共享池数据无效')=>{if(!v)throw Error(m)};
const safeName=s=>String(s).replace(/[\x00-\x1f<>:"/\\|?*\u202a-\u202e\u2066-\u2069]/g,'_').slice(0,180).replace(/[. ]+$/,'').replace(/^(con|prn|aux|nul|com\d|lpt\d)(\.|$)/i,'_$&')||'download';
function interfaces(){
 let cards;try{cards=os.networkInterfaces()}catch{return []}
 return Object.entries(cards).flatMap(([name,list])=>list.filter(i=>!i.internal&&addr(i.address)).map(i=>({
  name,ip:i.address,broadcast:i.address.split('.').map((b,k)=>Number(b)|(255^Number(i.netmask.split('.')[k]))).join('.')
 })))
}
function seal(key,data,aad){
 const iv=randomBytes(12),c=createCipheriv('aes-256-gcm',key,iv);
 c.setAAD(aad);const body=Buffer.concat([c.update(data),c.final()]);
 return Buffer.concat([iv,c.getAuthTag(),body])
}
function open(key,b,aad){
 const c=createDecipheriv('aes-256-gcm',key,b.subarray(0,12));c.setAAD(aad);c.setAuthTag(b.subarray(12,28));
 return Buffer.concat([c.update(b.subarray(28)),c.final()])
}
async function body(stream,max){
 const parts=[];let n=0;
 for await(const b of stream){n+=b.length;ok(n<=max);parts.push(b)}
 return Buffer.concat(parts)
}
function request(ip,msg,key,localAddress){
 ok(addr(ip));const payload=seal(key,json({...msg,at:Date.now()}),Buffer.from('LB1'));
 return new Promise((resolve,reject)=>{
  const req=http.request({host:ip,port:PORT,method:'POST',path:'/pool',agent:false,localAddress,
   headers:{'Content-Length':payload.length}},async res=>{
   try{ok(res.statusCode===200,'共享码不正确，或文件已取消共享');
    resolve(open(key,await body(res,CHUNK+128),payload.subarray(0,12)))
   }catch(e){reject(e)}
  });
  const timer=setTimeout(()=>req.destroy(Error('连接超时，请检查网络和防火墙')),msg.op==='read'?30000:8000);
  req.on('close',()=>clearTimeout(timer));req.on('error',reject);req.end(payload)
 })
}
function clean(list){
 ok(Array.isArray(list)&&list.length<=LIMIT);
 return list.map(({id,name,size})=>{
  ok(hex(id)&&Number.isSafeInteger(size)&&size>=0&&typeof name==='string');
  return {id,name:safeName(name),size}
 })
}
async function digest(file,check){
 const hash=createHash('sha256');
 for await(const b of file.createReadStream({autoClose:false,start:0,highWaterMark:CHUNK})){check(b.length);hash.update(b)}
 return hash.digest('hex')
}
class Pool{
 constructor({testIP}={}){
  this.saved=new Map();this.testIP=testIP;this.found=new Map();this.files=new Map();this.cache=new Map();this.catalog=new Map();
  this.nodes=new Map();this.replays=new Map();this.notice='';this.active=0;this.serial=0;
  this.discovery=udp.createSocket({type:'udp4',reuseAddr:true});
  this.discovery.on('error',()=>{this.warning='自动发现不可用，请用房主 IP 加入'}).on('message',(buf,r)=>{
   if(buf.length>150||!addr(r.address))return;
   try{const a=JSON.parse(buf);if(a.lb==='NENE1'&&this.found.size<128)this.found.set(r.address,Date.now())}catch{}
  });
  this.discovery.bind(PORT,testIP||'0.0.0.0',()=>{try{this.discovery.setBroadcast(true)}catch{}});
  this.timer=setInterval(()=>this.pulse(),3000)
 }
 addresses(){return this.testIP?[{ip:this.testIP,name:'test',broadcast:this.testIP}]:interfaces()}
 state(){
  const now=Date.now();for(const [ip,t] of this.found)if(now-t>10000)this.found.delete(ip);
  const j=this.job;
  let job=null;
  if(j){
   const speed=j.downloading&&!j.paused?(j.done-j.base)*1000/Math.max(1,now-j.since):0;
   job={label:j.label,done:j.done,total:j.total,paused:j.paused,reason:j.reason,downloading:j.downloading,speed,eta:speed>0?Math.ceil((j.total-j.done)/speed):null}
  }
  return {addresses:this.addresses(),found:[...this.found.keys()],warning:this.warning,host:this.host,owner:this.owner,
   code:this.owner?this.code:undefined,count:this.count||0,notice:this.notice,online:!!this.key&&!this.offline,
   warm:this.prefetch,cached:this.cached||0,job,
   files:[...this.catalog.values()].map(({name,id,size,sources,helpers})=>({name,id,size,mine:this.files.has(id),saved:this.saved.has(id),copies:sources.length,helpers:helpers.length,localCache:this.cache.has(id)}))}
 }
 async start(ip,code,owner){
  ok(!this.key&&!this.job&&!this.starting,'请先退出当前共享池');ok(addr(ip)&&(!ip.startsWith('127.')||this.testIP),'请输入局域网 IPv4 地址');
  ok(/^[A-Za-z0-9_-]{16}$/.test(code),'请输入完整的 16 位共享码');
  this.starting=true;
  try{
   const key=createHash('sha256').update('LabBoost-v1/'+code).digest();
   const local=owner?ip:this.testIP||await new Promise((resolve,reject)=>{
    const s=udp.createSocket('udp4');s.on('error',e=>{s.close();reject(e)});
    s.connect(PORT,ip,()=>{resolve(s.address().address);s.close()})
   });
   ok(this.addresses().some(i=>i.ip===local),'请选择有效的局域网网卡');
   const server=http.createServer({requestTimeout:9000,headersTimeout:8000,maxHeaderSize:2048},(req,res)=>this.handle(req,res,key));
   server.maxConnections=32;server.setTimeout(35000,s=>s.destroy());
   await new Promise((yes,no)=>server.once('error',no).listen(PORT,local,yes));
   Object.assign(this,{local,server,host:ip,owner,key,code,offline:false,notice:'',prefetch:false,cached:0});
   try{await this.sync();this.announce()}catch(e){this.leave();throw e}
  }finally{this.starting=false}
 }
 create(ip){return this.start(ip,randomBytes(12).toString('base64url'),true)}
 join(ip,code){return this.start(ip,code,false)}
 announce(){
  if(!this.owner)return;
  const b=this.addresses().find(i=>i.ip===this.local)?.broadcast;
  if(b)try{this.discovery.send(json({lb:'NENE1'}),PORT,b,()=>{})}catch{}
 }
 async handle(req,res,key){
  const ip=req.socket.remoteAddress;
  if(req.method!=='POST'||req.url!=='/pool'||!addr(ip)||this.key!==key||this.active>=12)return res.writeHead(403).end();
  this.active++;
  try{
   const raw=await body(req,32768),nonce=raw.subarray(0,12),tag=nonce.toString('hex');
   const a=JSON.parse(open(key,raw,Buffer.from('LB1')));
   ok(key===this.key&&Number.isSafeInteger(a.at)&&Math.abs(Date.now()-a.at)<120000&&!this.replays.has(tag)&&this.replays.size<100000);
   this.replays.set(tag,Date.now());
   let out;
   if(a.op==='hello'&&this.owner){
    ok(this.nodes.size<24||this.nodes.has(ip),'池已满');
    this.nodes.set(ip,{ip,files:clean(a.files),heads:this.heads(a.heads),at:Date.now()});
    out=json(this.roster())
   }else{
    ok(!this.offline&&a.op==='read'&&hex(a.id)&&Number.isSafeInteger(a.n)&&a.n>=0);
    out=await this.chunk(a.id,a.n)
   }
   ok(this.key===key);res.end(seal(key,out,nonce))
  }catch{res.writeHead(403).end()}finally{this.active--}
 }
 heads(list){ok(Array.isArray(list)&&list.length<=8);return list.filter(hex)}
 mine(){return {files:clean([...this.files.values()]),heads:[...this.cache.keys()]}}
 roster(){
  for(const [ip,v] of this.nodes)if(Date.now()-v.at>TTL)this.nodes.delete(ip);
  return [{ip:this.local,...this.mine()},...[...this.nodes.values()]]
 }
 async sync(){
  const key=this.key;if(!key)return;
  for(const [id,f] of this.files)if(f.online&&!f.online())this.files.delete(id);
  const ticket=++this.serial;
  const nodes=this.owner?this.roster():JSON.parse(await request(this.host,{op:'hello',...this.mine()},key,this.local));
  if(key!==this.key||ticket!==this.serial)return;
  ok(Array.isArray(nodes)&&nodes.length<=25);
  const catalog=new Map();
  for(const node of nodes){
   ok(addr(node.ip)&&(!node.ip.startsWith('127.')||this.testIP));
   for(const f of clean(node.files)){
    if(!catalog.has(f.id))catalog.set(f.id,{...f,sources:[],helpers:[]});
    const file=catalog.get(f.id);if(file.size===f.size)file.sources.push(node.ip)
   }
  }
  for(const node of nodes)for(const id of this.heads(node.heads))catalog.get(id)?.helpers.push(node.ip);
  this.catalog=catalog;this.count=nodes.length;this.offline=false;
  for(const [id,parts] of this.cache)if(!catalog.has(id)){
   this.cache.delete(id);for(const part of parts)this.cached-=part.length
  }
 }
 async pulse(){
  if(!this.key||this.starting||this.polling)return;
  for(const [n,t] of this.replays)if(Date.now()-t>250000)this.replays.delete(n);
  this.polling=true;const key=this.key;
  try{this.announce();await this.sync();if(key===this.key&&this.prefetch&&!this.job)await this.prime()}
  catch{if(key===this.key)this.offline=true}finally{this.polling=false}
 }
 async chunk(id,n){
  const f=this.files.get(id);
  if(!f){ok(this.catalog.has(id));const data=this.cache.get(id)?.[n];ok(data);return data}
  const pos=n*CHUNK;ok(pos<f.size);
  if(f.read){
   const data=await f.read(pos,Math.min(CHUNK,f.size-pos));ok(this.files.get(id)===f);return data
  }
  const handle=await fs.open(f.file,'r');
  try{
   const stat=await handle.stat();ok(stat.size===f.size&&stat.mtimeMs===f.mtime&&stat.ino===f.ino,'源文件已变化');
   const b=Buffer.alloc(Math.min(CHUNK,f.size-pos));const {bytesRead}=await handle.read(b,0,b.length,pos);
   ok(bytesRead===b.length&&this.files.get(id)===f);return b
  }finally{await handle.close()}
 }
 get(id){const f=this.catalog.get(id);ok(f,'文件已离线');return f}
 async fetch(f,n,helpers=true){
  const key=this.key;const sources=f.sources.filter(ip=>ip!==this.local);
  if(helpers&&n<HEAD)sources.push(...f.helpers.filter(ip=>ip!==this.local));
  for(let j=0;j<sources.length;j++){
   ok(key&&key===this.key);const ip=sources[(n+j)%sources.length];
   try{const b=await request(ip,{op:'read',id:f.id,n},this.key,this.local);
    ok(b.length===Math.min(CHUNK,f.size-n*CHUNK));return b
   }catch{}
  }
  throw Error('源文件已变化或设备离线，请重新共享')
 }
 warm(on){this.prefetch=on;if(!on){this.cache.clear();this.cached=0}}
 async prime(){
  if(this.cache.size>=8)return;
  const f=[...this.catalog.values()].find(v=>v.size&&!this.files.has(v.id)&&!this.cache.has(v.id));
  if(!f)return;
  const key=this.key,parts=[];
  try{
   for(let n=0;n<HEAD&&n*CHUNK<f.size;n++){
    if(this.job||!this.prefetch||key!==this.key)return;
    parts.push(await this.fetch(f,n,false))
   }
   if(!this.prefetch||key!==this.key||!this.catalog.has(f.id)||this.cache.has(f.id))return;
   this.cache.set(f.id,parts);for(const b of parts)this.cached+=b.length
  }catch{}
 }
 pause(reason='已暂停'){
  const j=this.job;if(!j?.downloading||j.stop||j.paused)return;
  j.paused=true;j.reason=reason;
  j.gate=new Promise(resolve=>{j.release=resolve})
 }
 resume(){
  const j=this.job;if(!j?.paused)return;
  ok(!this.offline&&this.catalog.has(j.id),'请等待房主和文件来源重新上线');
  j.base=j.done;j.since=Date.now();j.paused=false;j.reason='';j.release()
 }
 cancel(){if(this.job){this.job.stop=true;this.job.release?.()}}
 async relay(id){
  const saved=this.saved.get(id);ok(saved,'请先下载该文件');
  await this.task('接力前重新校验',async(job,check)=>{
   ok(this.files.size<LIMIT,'每人最多共享 32 个文件');
   const stat=await fs.lstat(saved.file);
   ok(stat.isFile()&&stat.size===saved.size,'本地文件已变化，请重新下载');
   const handle=await fs.open(saved.file,'r');
   try{
    job.total=stat.size;
    const hash=await digest(handle,n=>{check();job.done+=n});check();
    ok(hash===id,'本地文件已变化，未接力共享');
    this.files.set(id,{...saved,id,mtime:stat.mtimeMs,ino:stat.ino});
   }finally{await handle.close()}
   await this.sync();this.notice='已接力共享。原提供者可以停止共享，房主仍需保持在线。'
  })
 }
 async task(label,fn){
  ok(this.key&&!this.job&&!this.starting&&!this.offline,'请先连接共享池或等待任务结束');
  const job=this.job={label,done:0,total:0};
  this.notice='';
  try{await fn(job,()=>ok(!job.stop&&this.key,'任务已取消'))}
  finally{this.job=null}
 }
 async publishRemote(source){
  await this.task('读取虚拟机文件 · '+source.name,async(job,check)=>{
   ok(this.files.size<LIMIT,'每人最多共享 32 个文件');
   const hash=createHash('sha256');job.total=source.size;
   while(job.done<job.total){
    check();const len=Math.min(CHUNK,job.total-job.done);
    const b=await source.read(job.done,len);ok(b.length===len,'虚拟机文件读取不完整');
    hash.update(b);job.done+=len
   }
   check();ok(source.online(),'SSH 已断开');
   const id=hash.digest('hex');this.files.set(id,{...source,id});
   await this.sync();this.notice='已从虚拟机共享，请保持 SSH 连接。'
  })
 }
 async publish(paths){
  await this.task('准备共享',async(job,check)=>{
   ok(paths.length+this.files.size<=LIMIT,'每人最多共享 32 个文件');
   const staged=new Map();
   for(const file of paths){
    check();const info=await fs.lstat(file);
    if(info.isDirectory()){
     job.total=job.done=0;job.label='扫描文件夹';
     const zip=await require('./folder.cjs').folder(file,job,check);
     staged.set(zip.id,zip);continue
    }
    ok(info.isFile()&&Number.isSafeInteger(info.size),'请选择可读取的普通文件');
    const handle=await fs.open(file,'r');
    try{
     const stat=await handle.stat();job.total=stat.size;job.done=0;job.label='校验 '+path.basename(file);
     const id=await digest(handle,n=>{check();job.done+=n});check();
     staged.set(id,{id,name:path.basename(file),file,size:stat.size,mtime:stat.mtimeMs,ino:stat.ino})
    }finally{await handle.close()}
   }
   check();for(const [id,f] of staged)this.files.set(id,f);
   await this.sync();this.notice='已发布，保持客户端开启即可供同学下载。'
  })
 }
 async remove(id){this.files.delete(id);await this.sync();this.notice='已停止提供源文件。已下载的副本不会被删除。'}
 async download(id,target){
  const f=this.get(id);ok(!this.files.has(id),'这是你已共享的文件');
  await this.task('下载 '+f.name,async(job,check)=>{
   job.total=f.size;
   const existing=await fs.lstat(target).catch(e=>{if(e.code!=='ENOENT')throw e});
   ok(!existing,'同名文件已存在，请另选名称');
   const space=await fs.statfs(path.dirname(target)).catch(()=>null);
   if(space&&space.blocks>0)ok(space.bavail*space.bsize>=f.size,'目标磁盘空间不足，请换一个保存位置');
   const temp=path.join(path.dirname(target),'.labboost-'+randomBytes(12).toString('hex')+'.part');
   const handle=await fs.open(temp,'wx+',0o600);
   try{
    Object.assign(job,{downloading:true,id,since:Date.now(),base:0});
    let next=0,failed;
    const worker=async()=>{
     try{
      while(!failed){
       check();
       if(job.paused){await job.gate;continue}
       const n=next++;if(n*CHUNK>=f.size)return;
       let b;
       while(!b&&!failed){
        check();
        if(job.paused){await job.gate;continue}
        try{b=this.cache.get(id)?.[n]||await this.fetch(this.get(id),n)}
        catch(e){
         check();if(failed)return;
         if(!job.done&&!job.paused)throw e;
         this.pause('来源暂不可用，恢复后点继续')
        }
       }
       if(failed)return;
       check();const {bytesWritten}=await handle.write(b,0,b.length,n*CHUNK);
       ok(bytesWritten===b.length,'磁盘写入不完整');job.done+=b.length
      }
     }catch(e){failed=e;job.release?.()}
    };
    await Promise.all([worker(),worker(),worker()]);if(failed)throw failed;
    job.downloading=false;
    job.label='验证 SHA-256';check();
    ok(await digest(handle,check)===id,'校验未通过，已丢弃临时文件。请关闭预缓存并重试');
    await handle.close();check();
    try{await fs.link(temp,target)}catch(e){
     if(e.code==='EEXIST')throw Error('同名文件已存在，请另选名称');
     await fs.copyFile(temp,target,1)
    }
    this.saved.set(id,{file:target,name:f.name,size:f.size});
    this.notice='下载完成，SHA-256 校验通过。可点「接力共享」为同学提供完整副本。'
   }finally{await handle.close();await fs.unlink(temp).catch(()=>{})}
  })
 }
 leave(){
  ok(!this.job,'请先取消任务并等待结束');this.key=null;this.host=null;this.owner=false;this.code=null;
  this.server?.close();this.server?.closeAllConnections();this.server=null;
  this.saved.clear();this.files.clear();this.catalog.clear();this.nodes.clear();this.replays.clear();this.warm(false);this.count=0;this.notice=''
 }
 async close(){
  clearInterval(this.timer);this.cancel();try{this.discovery.close()}catch{}
  this.server?.close();this.server?.closeAllConnections();
  while(this.job)await new Promise(r=>setTimeout(r,40));
  this.leave()
 }
}
module.exports={Pool,safeName};
