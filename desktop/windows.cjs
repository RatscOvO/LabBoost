'use strict';
const path=require('node:path'),fs=require('node:fs');
const modes=Object.freeze({web:'Start.cmd',menu:'Menu.cmd',download:'Download.cmd',check:'Check.cmd',admin:'Admin.cmd'});
async function openTools(mode,{platform,root,shell}){
 if(platform!=='win32'||typeof mode!=='string'||!Object.hasOwn(modes,mode))throw Error('此操作仅限 Windows 桌面版');
 const folder=path.join(root,'WindowsTools');
 for(const f of [modes[mode],'app/LabBoost.ps1','app/config.json','app/web/index.html','app/modules/SoftwareInstaller.ps1','app/modules/WebUI.ps1']){
  if(!fs.existsSync(path.join(folder,f)))throw Error('Windows 工具箱文件缺失，请将完整 ZIP 解压到新目录')
 }
 const error=await shell.openPath(path.join(folder,modes[mode]));
 if(error)throw Error('启动失败，请在 WindowsTools 目录打开 '+modes[mode]+'。'+error)
}
module.exports={openTools,modes};
