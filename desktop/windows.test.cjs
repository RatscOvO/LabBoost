const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),os=require('node:os');
const {openTools,modes}=require('./windows.cjs');
test('Windows bundle includes original app and only fixed launcher actions',async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'宁宁 Test '));
 t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 require('./windows-bundle.cjs')(root);
 const dir=path.join(root,'WindowsTools'),files=[];
 const env={root,platform:'win32',shell:{openPath:async p=>{files.push(p);return ''}}};
 const flags={web:'-WebUI',download:'-DownloadOnly',check:'-DryRun',menu:'-Cli',admin:'Elevate.ps1'};
 for(const [mode,cmd] of Object.entries(modes)){
  await openTools(mode,env);const file=path.join(dir,cmd);assert.equal(files.at(-1),file);
  const s=fs.readFileSync(file,'utf8');assert.ok(s.includes(flags[mode]));assert.doesNotMatch(s,/-Yes|-Auto|-SelfDestruct/i)
 }
 assert.equal(fs.readdirSync(path.join(dir,'app/modules')).length,15);
 assert.ok(!fs.existsSync(path.join(dir,'app/cache')));
 await assert.rejects(openTools('../file.cmd',env));await assert.rejects(openTools('constructor',env));
 fs.unlinkSync(path.join(dir,'app/config.json'));await assert.rejects(openTools('web',env));assert.equal(files.length,5)
});
