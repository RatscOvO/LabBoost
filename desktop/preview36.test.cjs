const {test}=require('node:test'),assert=require('node:assert/strict');
const fs=require('node:fs/promises'),os=require('node:os'),p=require('node:path');
const {name,discover,relocate}=require('./machines.cjs'),{Pool}=require('./pool.cjs');
const {vetoText}=require('./storage.cjs');
async function setup(t){
 const root=await fs.mkdtemp(p.join(os.tmpdir(),'lb36-'));
 t.after(()=>fs.rm(root,{recursive:true,force:true}));
 const dir=p.join(root,'Linux 1');await fs.mkdir(dir);
 await fs.writeFile(p.join(dir,'Linux.vmx'),'config.version = "8"\nscsi0:0.fileName = "disk.vmdk"');
 await fs.writeFile(p.join(dir,'disk.vmdk'),'sample');
 return {dir,root,scan:async()=>(await discover([root,dir],[])).rows[0]}
}
test('rename enclosing folder, no overwrites, preserve snapshots',async t=>{
 const {root,dir,scan}=await setup(t);
 for(const bad of ['../x','con','X:','a/b','abc.',' '])assert.throws(()=>name(bad));
 await fs.writeFile(p.join(dir,'snap.vmsn'),'ok');
 const row=await scan();assert(!row.problem);
 const folder=p.join(root,'实训课');await fs.mkdir(folder);
 await assert.rejects(relocate(row,folder),/已存在/);
 const target=p.join(folder,'01');
 await relocate(row,target);
 assert.equal(await fs.readFile(p.join(target,'snap.vmsn'),'utf8'),'ok');await assert.rejects(fs.stat(dir))
});
test('locks, changed source, absolute disk references and unsafe trees blocked',async t=>{
 const {dir,scan}=await setup(t),row=await scan();
 await fs.writeFile(p.join(dir,'disk.vmdk'),'changed byte count');
 await assert.rejects(relocate(row,dir+'new'),/变化/);
 await fs.mkdir(p.join(dir,'test.lck'));assert.match((await scan()).problem,/锁/);await fs.rmdir(p.join(dir,'test.lck'));
 await fs.writeFile(p.join(dir,'disk.vmdk'),'parentFileNameHint="..\\outside.vmdk"');
 assert.match((await scan()).problem,/外部/);
 await fs.writeFile(p.join(dir,'Linux.vmx'),'config.version = "8"\nscsi0:0.fileName = "D:\\x.vmdk"');
 assert.match((await scan()).problem,/外部/);
 await assert.rejects(relocate(row,p.join(dir,'sub')),/源目录/)
});
test('cross-device path verifies copy before recycling, preserves source by default',async t=>{
 const {root,dir,scan}=await setup(t);
 await fs.rename(p.join(dir,'disk.vmdk'),p.join(dir,'os.vdi'));await fs.unlink(p.join(dir,'Linux.vmx'));
 await fs.writeFile(p.join(dir,'os.vbox'),'<VirtualBox><Machine name="os"><HardDisk location="os.vdi"/></Machine></VirtualBox>');
 const row=await scan();
 await relocate(row,p.join(root,'first'),{forceCopy:true});await fs.stat(dir);
 let called=false;const target=p.join(root,'copy');
 await relocate(row,target,{forceCopy:true,trash:async src=>{called=src===dir&&(await fs.readFile(p.join(target,'os.vdi'),'utf8'))==='sample'}});
 assert(called)
});
test('USB refusal never reports success',()=>{
 assert.match(vetoText({code:23,veto:5,reason:'Editor'}),/请勿拔出.*Editor/);
 assert.match(vetoText({code:0}),/已接受/)
});
test('read-only sample, real transfer and bounded connection reuse',async t=>{
 const {root}=await setup(t);const a=new Pool({testIP:'127.0.0.70'}),b=new Pool({testIP:'127.0.0.71'});
 t.after(async()=>{await a.close();await b.close()});
 const source=p.join(root,'large.bin');await fs.writeFile(source,Buffer.alloc(17*1024**2));
 await a.create(a.testIP);await b.join(a.host,a.code);await a.publish([source]);await b.sync();
 const f=b.state().files[0];let connections=0;a.server.on('connection',()=>connections++);
 await b.benchmark(f.id);assert.match(b.notice,/Mbps/);assert.equal(b.downloads,0);
 await b.download(f.id,p.join(root,'saved'));assert.equal(b.downloads,1);assert(connections<10)
});
