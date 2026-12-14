// node package-win.cjs <clean unpacked Electron win32-x64> <new destination>
const fs=require('node:fs'),p=require('node:path');
const [runtime,out]=process.argv.slice(2);
if(!out||fs.existsSync(out)||!fs.existsSync(p.join(runtime,'electron.exe')))throw Error('需要 Electron 目录和未使用的输出路径');
const copy=(from,to)=>fs.cpSync(from,to,{recursive:true});
copy(runtime,out);
require('./windows-bundle.cjs')(out);
copy(p.join(__dirname,'QuickStart.txt'),p.join(out,'QuickStart.txt'));
fs.rmSync(p.join(out,'resources','default_app.asar'),{force:true});
const dest=p.join(out,'resources','app');
fs.mkdirSync(dest,{recursive:true});
for(const file of ['machines.cjs','storage.cjs','usb.ps1','entry.html','entry.cjs','entry-preload.cjs','entry-ui.js','main.cjs','windows.cjs','transfers.cjs','pool.cjs','folder.cjs','preload.cjs','package.json'])copy(p.join(__dirname,file),p.join(dest,file));
for(const file of ['studio','linux/lab.sh','LICENSE'])copy(p.join(__dirname,'..',file),p.join(dest,file));
const exe=p.join(out,'electron.exe'),target=p.join(out,'LabBoost.exe');
if(process.env.LABBOOST_ICON){
 const R=require('resedit');
 const pe=R.NtExecutable.from(fs.readFileSync(exe),{ignoreCert:true});
 const res=R.NtExecutableResource.from(pe);
 const ico=R.Data.IconFile.from(fs.readFileSync(p.join(__dirname,'../personal/Nene.ico')));
 for(const g of R.Resource.IconGroupEntry.fromEntries(res.entries)){
  R.Resource.IconGroupEntry.replaceIconsForResource(res.entries,g.id,g.lang,ico.icons.map(i=>i.data));
 }
 for(const v of R.Resource.VersionInfo.fromEntries(res.entries)){
  for(const lang of v.getAllLanguagesForStringValues())v.setStringValues(lang,{ProductName:'LabBoost',FileDescription:'LabBoost · Nene OS',OriginalFilename:'LabBoost.exe',InternalName:'LabBoost',CompanyName:'RatscOvO'});
  v.outputToResourceEntries(res.entries)
 }
 res.outputResource(pe);fs.writeFileSync(target,Buffer.from(pe.generate()));fs.unlinkSync(exe)
}else fs.renameSync(exe,target);
