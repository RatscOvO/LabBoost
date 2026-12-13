'use strict';
const http=require('node:http'), fs=require('node:fs'), os=require('node:os'), path=require('node:path');
const {randomBytes,createHash}=require('node:crypto'), {execFile}=require('node:child_process');
const {Client,utils}=require('ssh2'), {WebSocketServer}=require('ws');
const token=randomBytes(32).toString('hex'), files={
 '/':'index.html','/ui.js':'ui.js','/style.css':'style.css','/nene.png':'Nene.png',
 '/term.js':'node_modules/@xterm/xterm/lib/xterm.js','/fit.js':'node_modules/@xterm/addon-fit/lib/addon-fit.js',
 '/term.css':'node_modules/@xterm/xterm/css/xterm.css'
};
let origin;
const server=http.createServer((req,res)=>{
 res.setHeader('Content-Security-Policy',"default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; connect-src 'self' "+origin.replace('http:','ws:')+"; frame-ancestors 'none'; base-uri 'none'; object-src 'none'");
 res.setHeader('Cache-Control','no-store');res.setHeader('Referrer-Policy','no-referrer');
 if('http://'+req.headers.host!==origin || req.method!=='GET'||!Object.hasOwn(files,req.url))return res.writeHead(404).end();
 const file=files[req.url];res.setHeader('Content-Type',({'.js':'application/javascript','.css':'text/css','.html':'text/html; charset=utf-8','.png':'image/png'})[path.extname(file)]);
 fs.createReadStream(path.join(__dirname,file)).on('error',()=>res.destroy()).pipe(res);
});
const wss=new WebSocketServer({noServer:true,maxPayload:512*1024});
server.on('upgrade',(req,s,head)=>{
 if(req.headers.origin!==origin || 'http://'+req.headers.host!==origin || req.url!=='/link'||req.headers['sec-websocket-protocol']!==token)return s.destroy();
 wss.handleUpgrade(req,s,head,ws=>wss.emit('connection',ws));
});
const id=()=>randomBytes(12).toString('hex');
function check(x,msg='参数无效'){if(!x)throw Error(msg)}
function local(ip){return require('node:net').isIPv4(ip)&&/^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|127\.0\.0\.1$)/.test(ip)}
function bounded(p,ms=18000){
 let timer;return Promise.race([p,new Promise((_,reject)=>timer=setTimeout(()=>reject(Error('等待响应超时，请核对目标状态')),ms))]).finally(()=>clearTimeout(timer))
}
const call=(obj,method,...args)=>bounded(new Promise((ok,no)=>obj[method](...args,(e,out)=>e?no(e):ok(out))));
function run(c,cmd){
 return new Promise((ok,no)=>{
  let ch,done=false,out='',err='';
  const timer=setTimeout(()=>{finish(Error('命令超时，远端可能仍在执行'));ch?.close()},30000);
  function finish(e,code){if(done)return;done=true;clearTimeout(timer);e?no(e):ok({out,err,code})}
  c.exec(cmd,(e,s)=>{
   if(e)return finish(e);if(done)return s.close();ch=s;
   s.setEncoding('utf8');s.stderr.setEncoding('utf8');
   s.on('data',v=>{out+=v;if(out.length>100000){finish(Error('输出过长，请改用终端'));s.close()}});
   s.stderr.on('data',v=>err=(err+v).slice(-12000));
   s.on('error',finish).on('close',(code,signal)=>finish(null,code??(signal?128:null)));
  });
 });
}
const monitor=String.raw`LC_ALL=C; export LC_ALL
hostname
awk '/^cpu /{for(i=2;i<=9;i++) t+=$i; printf "%.0f %.0f\n",t,$5+$6;exit}' /proc/stat
awk '/MemTotal:/{m=$2}/MemAvailable:/{a=$2}END{if(m&&a) print int(100-100*a/m);else print "-"}' /proc/meminfo
df -P / | awk 'NR==2{print $5}'
cut -d' ' -f1 /proc/uptime
ip -o -4 address show scope global 2>/dev/null | awk '{print $2,$4}'
`;
const hostCpu=()=>os.cpus().reduce(([sum,idle],cpu)=>[sum+Object.values(cpu.times).reduce((a,b)=>a+b),idle+cpu.times.idle],[0,0]);
function cpuUsage(prev,pair){return prev&&pair[0]>prev[0]?Math.max(0,Math.min(100,Math.round(100-100*(pair[1]-prev[1])/(pair[0]-prev[0])))):null}
function networkPlan(a){
 const ipv4=require('node:net').isIPv4;
 check(/^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,31}$/.test(a.dev)&&a.dev!=='lo','网卡名无效');
 check(['auto','manual'].includes(a.mode));
 if(a.mode==='manual'){
 const [ip,bits,...rest]=a.ip.split('/');
 check(!rest.length&&ipv4(ip)&&/^(?:[1-9]|[12][0-9]|3[0-2])$/.test(bits),'请填写 IPv4/前缀长度');
 check(!a.gw||ipv4(a.gw),'网关无效');
 }
 check(!a.dns||ipv4(a.dns),'DNS 无效');
 const name='LabBoost-'+id().slice(0,8);
 let cmd='nmcli connection add type ethernet ifname '+a.dev+' con-name '+name+' connection.autoconnect no ipv4.method '+a.mode;
 if(a.mode==='manual')cmd+=' ipv4.addresses '+a.ip+(a.gw?' ipv4.gateway '+a.gw:'');
 if(a.dns)cmd+=' ipv4.dns '+a.dns+' ipv4.ignore-auto-dns yes';
 return {name,cmd};
}
const sessions=new Map();
async function remoteSource(id,file){
 const p=sessions.get(id);check(p?.ready&&p.sftp&&typeof file==='string','请先打开已连接的虚拟机文件页');
 const s=await p.sftp;
 const stat=await call(s,'lstat',file);
 check(stat.isFile()&&Number.isSafeInteger(stat.size)&&stat.size>=0,'只支持普通文件');
 const online=()=>sessions.get(id)===p;
 return {name:path.posix.basename(file),size:stat.size,online,async read(pos,len){
  check(online(),'SSH 已断开');
  const h=await call(s,'open',file,'r');
  try{
   const now=await call(s,'fstat',h);check(now.size===stat.size&&now.mtime===stat.mtime,'虚拟机文件已变化');
   const b=Buffer.alloc(len);let next=0;
   const worker=async()=>{
    while(next<len){
     let at=next;const end=next=Math.min(len,at+32768);
     while(at<end){
      const count=await call(s,'read',h,b,at,end-at,pos+at);
      check(count>0,'文件已变化或读取失败');at+=count
     }
    }
   };
   await Promise.all(Array.from({length:8},worker));
   return b
  }finally{await call(s,'close',h)}
 }}
}
wss.on('connection',ws=>{
 const peers=new Map();let previous=hostCpu();
 function send(x){if(ws.readyState===1)ws.send(JSON.stringify(x))}
 function disconnect(p){
  if(!peers.delete(p.id))return;sessions.delete(p.id);
  p.terminal?.destroy();p.c.destroy();send({event:'closed',id:p.id});
 }
 function connect(a){
  check(peers.size<8,'最多同时连接 8 台');
  check(local(a.host)&&Number.isInteger(a.port)&&a.port>=1&&a.port<=65535,'请使用实验网中的私有 IPv4 地址和有效端口');
  check(/^[a-zA-Z_][a-zA-Z0-9_.-]{0,63}$/.test(a.user),'用户名不正确');
  const p={id:id(),c:new Client(),handles:new Map(),user:a.user,host:a.host};
  peers.set(p.id,p);
  return new Promise((ok,no)=>{
   let changed=false;
   p.c.on('error',e=>{no(Error(changed?'主机指纹不同，已拒绝连接，请在虚拟机核对':e.message));disconnect(p)});
   p.c.on('close',()=>{no(Error('SSH 连接已结束'));disconnect(p)});
   p.c.once('ready',()=>{p.ready=true;sessions.set(p.id,p);ok({id:p.id})});
   try{
    p.c.connect({host:a.host,port:a.port,username:a.user,password:a.password||undefined,privateKey:a.key||undefined,passphrase:a.passphrase||undefined,readyTimeout:16000,keepaliveInterval:12000,keepaliveCountMax:3,
     hostVerifier:key=>{
      const fp='SHA256:'+createHash('sha256').update(key).digest('base64').replace(/=+$/,'');
      if(!a.fp){ok({fp,kind:utils.parseKey(key).type});return false}
      changed=a.fp!==fp;return !changed;
     }});
   }catch(e){disconnect(p);no(e)}
  });
 }
 async function route(a){
  if(a.op==='connect')return connect(a);
  if(a.op==='host'){
   const pair=hostCpu(),cpu=cpuUsage(previous,pair); previous=pair;
   return {name:os.hostname(),cpu,mem:Math.round(100*(1-os.freemem()/os.totalmem())),up:os.uptime()};
  }
  if(a.op==='ask'){
   check(typeof a.text==='string'&&a.text.length<5000&&/^[a-zA-Z0-9._:/-]{1,100}$/.test(a.model));
   const r=await fetch('http://127.0.0.1:11434/api/generate',{method:'POST',redirect:'error',signal:AbortSignal.timeout(90000),headers:{'Content-Type':'application/json'},body:JSON.stringify({model:a.model,stream:false,system:'你是宁宁，简短解释 Linux 实训问题。仅提供建议，不声称已经执行操作。',prompt:a.text})});
   const b=await r.json();check(r.ok,b.error||'请检查 Ollama');return b.response;
  }
  const p=peers.get(a.id);check(p?.ready,'请先连接虚拟机');
  if(a.op==='bye'){disconnect(p);return true}
  if(a.op==='stats'){
   const r=await run(p.c,monitor);
   const [name,line,mem,disk,up,...addresses]=r.out.trim().split('\n');
   const pair=(line||'').split(' ').map(Number),cpu=cpuUsage(p.prev,pair);p.prev=pair;
   return {name,cpu,mem:Number(mem),disk,up:Number(up),addresses};
  }
  if(a.op==='shell'){
   if(!p.terminal){
    const t=await bounded(new Promise((ok,no)=>p.c.shell({term:'xterm-256color',cols:100,rows:26},(e,ch)=>e?no(e):ok(ch))));
    p.terminal=t;t.setEncoding('utf8');
    t.on('data',data=>{if(ws.bufferedAmount>4194304)return t.close();send({event:'output',id:p.id,data})});
    t.on('error',()=>{}).on('close',()=>{p.terminal=null;send({event:'end',id:p.id})});
   }
   return true;
  }
  if(a.op==='input'){check(p.terminal,'终端已结束');p.terminal.write(a.text);return true}
  if(a.op==='resize'){if(p.terminal)p.terminal.setWindow(Math.min(200,a.rows),Math.min(400,a.cols),0,0);return true}
  if(a.op==='exec'){check(typeof a.cmd==='string'&&a.cmd.length<=4096);return run(p.c,a.cmd)}
  if(a.op==='plan')return networkPlan(a);
  if(!p.sftp)p.sftp=call(p.c,'sftp').catch(e=>{p.sftp=null;throw e});
  const s=await p.sftp;
  if(a.op==='kit'){
   const candidate=[path.join(__dirname,'..','linux','lab.sh'),path.join(__dirname,'..','..','lab.sh')].find(file=>fs.existsSync(file));
   check(candidate,'找不到 lab.sh，请完整解压。');
   const data=fs.readFileSync(candidate);
   check(data.length<1048576 && createHash('sha256').update(data).digest('hex')==='4cdbc20bd553b5d86c8fb731cea2368d91c1e1a1db57e113221a8b8e02370379','本地工具箱内容与当前版本不符');
   const name='LabBoost-'+id().slice(0,8)+'.sh';
   const h=await call(s,'open',name,'wx',0o600);
   try{await call(s,'write',h,data,0,data.length,0)}finally{await call(s,'close',h)}
   check((await call(s,'stat',name)).size===data.length,'传输不完整');
   return name;
  }
  if(a.op==='ls'){
   const dir=await call(s,'realpath',a.path||'.');
   const list=await call(s,'readdir',dir);
   return {dir,files:list.slice(0,2000).map(f=>({name:f.filename,dir:f.attrs.isDirectory(),file:f.attrs.isFile(),size:f.attrs.size})),total:list.length};
  }
  if(a.op==='open'){
   check(p.handles.size<6,'同时打开的文件过多');
   const write=a.write===true;
   const h=await call(s,'open',a.path,write?'wx':'r',0o600);
   const k=id();p.handles.set(k,{h,write,at:0});return k;
  }
  const f=p.handles.get(a.key);check(f);
  if(a.op==='close'){p.handles.delete(a.key);await call(s,'close',f.h);return f.at}
  if(a.op==='write'&&f.write){
   const data=Buffer.from(a.data,'base64');
   await call(s,'write',f.h,data,0,data.length,f.at);f.at+=data.length;return f.at;
  }
  if(a.op==='read'&&!f.write){
   const b=Buffer.alloc(131072),n=await call(s,'read',f.h,b,0,b.length,f.at);f.at+=n;return b.subarray(0,n).toString('base64');
  }
  throw Error('请求不支持');
 }
 ws.on('message',async data=>{
  let a;try{a=JSON.parse(data);send({n:a.n,result:await route(a)})}catch(e){send({n:a?.n,error:e.message})}
 });
 ws.on('error',()=>ws.terminate());ws.on('close',()=>{for(const p of peers.values())disconnect(p)});
});
module.exports=new Promise((resolve,reject)=>server.once('error',reject).listen(0,'127.0.0.1',()=>{
 origin='http://127.0.0.1:'+server.address().port;
 const url=origin+'/#'+token;
 resolve({url,server,wss,remoteSource});if(process.versions.electron)return;
 console.log('Nene OS   '+url+'\n仅本机使用。关闭此窗口会断开所有会话。');
 if(process.platform==='win32'&&!process.env.LAB_TEST)execFile(path.join(process.env.SystemRoot,'System32','rundll32.exe'),['url.dll,FileProtocolHandler',url],()=>{});
}));
