const {test}=require('node:test'),assert=require('node:assert/strict');
const {Pool}=require('./pool.cjs'),fs=require('node:fs/promises'),os=require('node:os'),path=require('node:path');
test('4 digit PIN, opt-in public access without pairing, rate limit and lock',async t=>{
 const a=new Pool({testIP:'127.0.0.20'}),b=new Pool({testIP:'127.0.0.21'});
 const dir=await fs.mkdtemp(path.join(os.tmpdir(),'nene-')),file=n=>path.join(dir,n);
 t.after(async()=>{await Promise.all([a.close(),b.close()]);await fs.rm(dir,{recursive:true,force:true})});
 await a.create(a.testIP);assert.match(a.code,/^\d{4}$/);
 a.discovery.send=buf=>b.receive(buf,a.local);
 await fs.writeFile(file('private'),'do not share');await fs.writeFile(file('visible'),'public');
 await a.publish([file('private')]);await a.publish([file('visible')],10,true);a.announce();
 assert.deepEqual(b.state().publicFiles.map(x=>x.name),['visible']);
 const f=b.state().publicFiles[0];
 await b.download(f.id,file('copy'));assert.equal(b.state().downloads,1);assert.equal(await fs.readFile(file('copy'),'utf8'),'public');
 await assert.rejects(b.fetch({...f,id:a.state().files.find(x=>!x.visible).id},0));
 await a.remove(f.id);await assert.rejects(b.fetch(f,0));
 for(let i=0;i<5;i++)await assert.rejects(b.join(a.host,a.code==='0000'?'0001':'0000'));
 await assert.rejects(b.join(a.host,a.code));
 const gate=()=>require('./entry.cjs').gate(file('state'));
 assert.equal(gate().verify('Ratsc'),'ok');assert.equal(gate().verify('x'),'retry');
 assert.equal(gate().verify('x'),'locked');assert.equal(gate().verify('Ratsc'),'locked');
 assert.equal(await fs.readFile(file('private'),'utf8'),'do not share')
});
