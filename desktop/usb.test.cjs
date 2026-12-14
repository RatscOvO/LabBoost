'use strict';
const {test}=require('node:test'),assert=require('node:assert/strict');
const {storage}=require('./storage.cjs');
function setup(veto=3){
 const calls=[],confirms=[];
 const disk={letters:['Z:'],model:'Test Drive',partitions:1};
 const app={number:2222222,exe:'Example.exe',started:'1234',image:'C:\\Example.exe'};
 const mock={accept:true,calls,confirms};
 const {run}=storage({
  app:{getPath:()=>'/tmp'},pool:{files:new Map()},transfers:{rows:[]},
  dialog:{showMessageBox:async(_,q)=>{confirms.push(q);return {response:mock.accept?1:0}}},
  requestUsb:async(device,choice)=>{
   if(!device)return [disk];
   if(!choice)return {veto,code:23,reason:'busy',apps:[app]};
   calls.push(choice);return {code:0}
  }
 });
 return Object.assign(mock,{run,async start(){const [d]=await run('usbList');return run('usbEject',d.id)}})
}
test('force uses confirmed app identity once, never accepts renderer PID',async()=>{
 const t=setup();const {apps:[app]}=await t.start();
 await assert.rejects(t.run('usbResolve',{id:'fake',mode:'force'}));
 t.accept=false;assert.equal(await t.run('usbResolve',{id:app.id,mode:'force'}),null);assert.equal(t.calls.length,0);
 t.accept=true;const request={id:app.id,mode:'force',number:10};
 assert.match((await t.run('usbResolve',request)).message,/已接受/);
 assert.equal(t.calls[0].number,2222222);assert.equal(t.calls[0].mode,'force');
 assert.match(t.confirms.at(-1).detail,/未保存/);assert.equal(t.confirms.at(-1).defaultId,0);
 await assert.rejects(t.run('usbResolve',request));assert.equal(t.calls.length,1)
});
test('system veto and refreshed sessions cannot offer force',async()=>{
 const a=setup(7);assert.deepEqual((await a.start()).apps,[]);
 const b=setup();const {apps:[app]}=await b.start();await b.run('usbList');
 await assert.rejects(b.run('usbResolve',{id:app.id,mode:'force'}));assert.equal(b.calls.length,0)
});
test('normal close never escalates',async()=>{
 const t=setup();const {apps:[app]}=await t.start();
 await t.run('usbResolve',{id:app.id,mode:'close'});
 assert.deepEqual(t.calls.map(x=>x.mode),['close'])
})
test('Explorer uses a separate window-only action for matching volumes',async()=>{
 let chosen;
 const {run}=storage({app:{getPath:()=>'/tmp'},pool:{files:new Map()},transfers:{rows:[]},dialog:{showMessageBox:async()=>({response:1})},
  requestUsb:async(d,a)=>{
   if(!d)return [{letters:['Z:'],model:'test'}];
   if(!a)return {code:23,veto:3,folders:[{hwnd:'120',folder:'Z:\\Test'},{hwnd:'12',folder:'C:\\Other'}]};
   chosen=a;return {code:0}
  }});
 const [disk]=await run('usbList'),r=await run('usbEject',disk.id);
 assert.equal(r.folders.length,1);
 const id=r.folders[0].id;
 await assert.rejects(run('usbResolve',{id,mode:'force'}));
 await run('usbResolve',{id,mode:'folder'});assert.equal(chosen.hwnd,'120');assert.equal(chosen.mode,'folder')
});
