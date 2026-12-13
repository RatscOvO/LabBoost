const test=require('node:test'),assert=require('node:assert/strict'),{spawn}=require('node:child_process'),{once}=require('node:events'),WS=require('ws');
test('Loopback session, host checks, network plan and command results',{timeout:12000},async t=>{
 const child=spawn(process.execPath,['server.js'],{cwd:__dirname,env:{...process.env,LAB_TEST:'1'}});
 t.after(()=>child.kill());
 const u=new URL((await once(child.stdout,'data'))[0].toString().trim().split(/\s+/)[2]);
 const addr=u.origin.replace('http','ws')+'/link';
 const rejected=new WS(addr,'invalid',{origin:u.origin});
 await once(rejected,'error');
 const ws=new WS(addr,u.hash.slice(1),{origin:u.origin});
 t.after(()=>ws.terminate());await once(ws,'open');
 let n=0;const request=a=>new Promise(resolve=>{
  const num=++n;
  function handle(raw){const m=JSON.parse(raw);if(m.n===num){ws.off('message',handle);resolve(m)}}
  ws.on('message',handle);ws.send(JSON.stringify({n:num,...a}));
 });
 assert.ok((await request({op:'host'})).result.name);
 assert.ok((await request({op:'connect',host:'203.0.113.1',user:'student',port:22})).error);
 const {Server,utils}=require('ssh2'),keys=utils.generateKeyPairSync('ed25519');
 let auth=0;
 const ssh=new Server({hostKeys:[keys.private]},c=>{
  c.on('error',()=>{}).on('authentication',a=>{
   if(a.method!=='password')return a.reject();
   auth++;a.accept()
  }).on('ready',()=>c.on('session',accept=>accept().on('exec',(accept,_,info)=>{
   const ch=accept();ch.write('received '+info.command);ch.exit(0);ch.end()
  })))
 });
 ssh.listen(0,'127.0.0.1');await once(ssh,'listening');t.after(()=>ssh.close());
 const config={op:'connect',host:'127.0.0.1',port:ssh.address().port,user:'student'};
 const probe=await request(config);assert.match(probe.result.fp,/^SHA256:/);
 assert.ok((await request({...config,password:'example',fp:'wrong'})).error);assert.equal(auth,0);
 const {id}=(await request({...config,password:'example',fp:probe.result.fp})).result;
 assert.equal(auth,1);
 const plan={op:'plan',id,dev:'ens33',mode:'manual',ip:'192.168.5.8/24'};
 assert.match((await request(plan)).result.cmd,/autoconnect no/);
 assert.ok((await request({...plan,ip:'192.168.5.9/42'})).error);
 assert.equal((await request({op:'exec',cmd:'hostname',id})).result.out,'received hostname');
 await request({op:'bye',id});assert.ok((await request({op:'stats',id})).error)
});
