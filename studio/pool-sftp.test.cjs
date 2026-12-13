const test=require('node:test'),assert=require('node:assert/strict'),{once}=require('node:events');
const {Server,utils}=require('ssh2'),WS=require('ws');
const {randomBytes}=require('node:crypto');
const {Pool}=require('../desktop/pool.cjs'),fs=require('node:fs/promises'),path=require('node:path'),os=require('node:os');
test('SFTP virtual machine file into shared pool and disconnect',{timeout:15000},async t=>{
 process.env.LAB_TEST='1';
 const app=await require('./server.js'),data=randomBytes(1200000);
 const dir=await fs.mkdtemp(path.join(os.tmpdir(),'sftp-pool-'));
 const a=new Pool({testIP:'127.0.0.9'}),b=new Pool({testIP:'127.0.0.10'});
 const attrs={mode:0o100644,size:data.length,mtime:100,atime:100,uid:1,gid:1};
 const ssh=new Server({hostKeys:[utils.generateKeyPairSync('ed25519').private]},c=>{
  c.on('error',()=>{}).on('authentication',ctx=>ctx.accept()).on('ready',()=>c.on('session',accept=>{
   accept().on('sftp',accept=>{
    const s=accept();
    s.on('LSTAT',id=>s.attrs(id,attrs)).on('FSTAT',id=>s.attrs(id,attrs))
     .on('OPEN',id=>s.handle(id,Buffer.from('1'))).on('CLOSE',id=>s.status(id,0))
     .on('READ',(id,h,at,n)=>s.data(id,data.subarray(at,at+n)))
   })
  }))
 });
 ssh.listen(0,'127.0.0.1');await once(ssh,'listening');
 const url=new URL(app.url),ws=new WS(url.origin.replace('http','ws')+'/link',url.hash.slice(1),{origin:url.origin});
 t.after(async()=>{ws.terminate();app.server.close();ssh.close();await Promise.all([a.close(),b.close()]);await fs.rm(dir,{force:true,recursive:true})});
 await once(ws,'open');
 let seq=0;
 function rpc(msg){return new Promise((resolve,reject)=>{
  const n=++seq;
  const listener=buf=>{const r=JSON.parse(buf);if(r.n!==n)return;ws.off('message',listener);r.error?reject(Error(r.error)):resolve(r.result)};
  ws.on('message',listener);ws.send(JSON.stringify({...msg,n}))
 })}
 const connect={op:'connect',host:'127.0.0.1',port:ssh.address().port,user:'student'};
 const {fp}=await rpc(connect),{id}=await rpc({...connect,fp});
 const key=await rpc({op:'open',id,path:'/file',write:false});await rpc({op:'close',id,key});
 await a.create('127.0.0.9');await b.join(a.host,a.code);
 await a.publishRemote(await app.remoteSource(id,'/file'));await b.sync();
 const target=path.join(dir,'received');await b.download(b.state().files[0].id,target);
 assert.deepEqual(await fs.readFile(target),data);
 await rpc({op:'bye',id});await a.sync();assert.equal(a.files.size,0)
});
