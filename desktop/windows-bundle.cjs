'use strict';
const fs=require('node:fs'),p=require('node:path'),{modes}=require('./windows.cjs');
function bundle(out){
 const dir=p.join(out,'WindowsTools'),root=p.join(__dirname,'..');
 const copy=file=>fs.cpSync(p.join(root,file),p.join(dir,file),{recursive:true});
 for(const file of ['app/LabBoost.ps1','app/config.json','app/web/index.html','app/modules','启动-LabBoost.bat','README.md','LICENSE','shortcuts','tools/Build-Portable.ps1','docs/CHANGELOG.md','tests/Test-LabBoostStatic.ps1','tests/Test-LabBoostUnit.ps1','tests/static_validation.py'])copy(file);
 const flags={web:'-WebUI',menu:'-Cli',download:'-DownloadOnly',check:'-DryRun'};
 for(const [mode,file] of Object.entries(modes)){
  const command=mode==='admin'?'-File "%~dp0Elevate.ps1"':'-File "%~dp0app\\LabBoost.ps1" '+flags[mode];
  const lines=['@echo off','setlocal DisableDelayedExpansion','chcp 65001 >nul','title LabBoost - Windows Tools','cd /d "%~dp0" || exit /b 1','set "LABBOOST_NO_BROWSER="',
   '"%SystemRoot%\\System32\\WindowsPowerShell\\v1.0\\powershell.exe" -NoProfile -ExecutionPolicy Bypass '+command,
   'set "RC=%errorlevel%"',mode==='web'||mode==='admin'?'if not "%RC%"=="0" pause':'pause','exit /b %RC%',''];
  fs.writeFileSync(p.join(dir,file),lines.join('\r\n'))
 }
 fs.copyFileSync(p.join(__dirname,'Elevate.ps1'),p.join(dir,'Elevate.ps1'));
 const html=p.join(dir,'app/web/index.html');
 const data=fs.readFileSync(html,'utf8');
 // The desktop package already runs Studio. Do not spawn Node under an elevated toolbox.
 fs.writeFileSync(html,data.replace(/safeInit\("Nene OS",function\(\)\{[\s\S]*?\n\}\);/, `safeInit("Nene OS",function(){
  $("openStudio").onclick=function(){toast("ok","请切回 LabBoost.exe 使用虚拟机和共享池。")};
});`));
}
if(require.main===module)bundle(process.argv[2]);
module.exports=bundle;
