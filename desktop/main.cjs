'use strict';
const {app,BrowserWindow,dialog,ipcMain,session}=require('electron');
const path=require('node:path');
const {Pool,safeName}=require('./pool.cjs');
let win,service,pool,closing=false,choosing=false;
async function boot(){
 service=await require('./studio/server.js');
 pool=new Pool();
 const origin=new URL(service.url).origin;
 session.defaultSession.setPermissionRequestHandler((_wc,_p,cb)=>cb(false));
 session.defaultSession.setPermissionCheckHandler(()=>false);
 win=new BrowserWindow({width:1340,height:860,minWidth:860,minHeight:600,backgroundColor:'#eafaf7',
  icon:path.join(__dirname,'studio','Nene.png'),autoHideMenuBar:true,
  webPreferences:{sandbox:true,contextIsolation:true,nodeIntegration:false,preload:path.join(__dirname,'preload.cjs')}});
 win.setMenu(null);
 win.webContents.setWindowOpenHandler(()=>({action:'deny'}));
 win.webContents.on('will-navigate',e=>e.preventDefault());
 win.webContents.on('before-input-event',(e,k)=>{if(k.key==='F5'||(k.control&&k.key.toLowerCase()==='r'))e.preventDefault()});
 ipcMain.handle('pool',async(e,op,arg)=>{
  if(e.sender!==win.webContents||e.senderFrame!==win.webContents.mainFrame||new URL(e.senderFrame.url).origin!==origin)throw Error('窗口已失效');
  switch(op){
   case 'state':return pool.state();
   case 'create':return pool.create(arg);
   case 'join':return pool.join(arg.ip,arg.code);
   case 'leave':return pool.leave();
   case 'warm':return pool.warm(arg===true);
   case 'remove':return pool.remove(arg);
   case 'pause':return pool.pause();
   case 'resume':return pool.resume();
   case 'relay':return pool.relay(arg);
   case 'cancel':return pool.cancel();
   case 'drop':
   case 'remote':
   case 'folder':
   case 'publish':
   case 'download':{
    if(choosing||pool.job)throw Error('请先完成当前操作');
    choosing=true;
    try{
     if(op==='drop'||op==='remote'||op==='folder'){
      if(!pool.key)throw Error('请先创建或加入共享池');
      if(op==='folder'){
       const r=await dialog.showOpenDialog(win,{title:'选择要完整共享的文件夹',properties:['openDirectory']});
       if(r.canceled)return;arg=r.filePaths
      }
      const remote=op==='remote';
      if(!remote&&(!Array.isArray(arg)||!arg.length||arg.some(x=>!x||!path.isAbsolute(x))))throw Error('仅支持从本机资源管理器拖入文件或文件夹');
      const detail=remote?arg.path:arg.join('\n');
      const consent=await dialog.showMessageBox(win,{type:'question',message:remote?'通过当前 SSH 连接将此文件共享给全池成员？':'共享以下项目及全部子目录和隐藏文件？请先关闭虚拟机并检查隐私文件。',detail,buttons:['取消','确认共享'],defaultId:0,cancelId:0});
      if(consent.response!==1)return;
      if(remote)await pool.publishRemote(await service.remoteSource(arg.id,arg.path));
      else await pool.publish(arg)
     }else if(op==='publish'){
      const r=await dialog.showOpenDialog(win,{title:'仅共享选中的文件给池内成员',properties:['openFile','multiSelections']});
      if(!r.canceled)await pool.publish(r.filePaths);
     }else{
      const file=pool.get(arg);
      const r=await dialog.showSaveDialog(win,{title:'另存为新文件 · 不覆盖已有文件',defaultPath:path.join(app.getPath('downloads'),safeName(file.name))});
      if(!r.canceled)await pool.download(arg,r.filePath);
     }
    }finally{choosing=false}
    return;
   }
   default:throw Error('操作不可用');
  }
 });
 win.on('close',e=>{
  if(closing)return;
  if(dialog.showMessageBoxSync(win,{type:'question',title:'退出 LabBoost',message:'退出将断开 SSH、停止共享并中断未完成的传输。',buttons:['继续使用','退出'],defaultId:0,cancelId:0})!==1){e.preventDefault();return}
  closing=true;
 });
 await win.loadURL(service.url);
}
if(!app.requestSingleInstanceLock())app.quit();
else{
 app.on('second-instance',()=>{if(win){win.restore();win.focus()}});
 app.whenReady().then(boot).catch(e=>{dialog.showErrorBox('LabBoost 启动失败',e.message);app.exit(1)});
 app.on('window-all-closed',async()=>{
  service?.server.close();for(const ws of service?.wss.clients||[])ws.terminate();
  await pool?.close();app.quit()
 });
}
