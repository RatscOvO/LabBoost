'use strict';
const {app,BrowserWindow,dialog,ipcMain,session}=require('electron');
const path=require('node:path');
const {Pool,safeName}=require('./pool.cjs');
let transfers,win,service,pool,closing=false,choosing=false;
let loginWindow;
async function unlock(){
 const gate=require('./entry.cjs').gate(path.join(app.getPath('userData'),'entry-state.json'));
 if(gate.remaining()){
  dialog.showErrorBox('启动已锁定','请在 '+gate.remaining()+' 秒后重试。');app.quit();return
 }
 loginWindow=new BrowserWindow({width:445,height:440,resizable:false,autoHideMenuBar:true,backgroundColor:'#ddf3f6',
  webPreferences:{sandbox:true,contextIsolation:true,nodeIntegration:false,preload:path.join(__dirname,'entry-preload.cjs')}});
 loginWindow.setMenu(null);
 loginWindow.webContents.setWindowOpenHandler(()=>({action:'deny'}));
 loginWindow.webContents.on('will-navigate',e=>e.preventDefault());
 ipcMain.handle('authorCheck',async(e,value)=>{
  if(!loginWindow||e.sender!==loginWindow.webContents||e.senderFrame!==loginWindow.webContents.mainFrame)return false;
  const result=gate.verify(value);
  if(result==='retry')return false;
  ipcMain.removeHandler('authorCheck');
  if(result==='locked'){
   dialog.showMessageBoxSync(loginWindow,{message:'已锁定 60 秒，程序即将退出。文件均已保留。'});app.quit();return true
  }
  loginWindow.hide();
  try{await boot();loginWindow.destroy();loginWindow=null}
  catch(err){dialog.showErrorBox('启动失败',err.message);app.exit(1)}
  return true
 });
 await loginWindow.loadFile(path.join(__dirname,'entry.html'))
}
async function boot(){
 service=await require('./studio/server.js');
 pool=new Pool();
 transfers=new (require('./transfers.cjs').Transfers)(pool,app.getPath('userData'));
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
 const storage=require('./storage.cjs').storage({app,win,dialog,shell:require('electron').shell,pool,transfers});
 ipcMain.handle('pool',async(e,op,arg)=>{
  if(e.sender!==win.webContents||e.senderFrame!==win.webContents.mainFrame||new URL(e.senderFrame.url).origin!==origin)throw Error('窗口已失效');
  if(['vmScan','vmDest','vmMove','usbList','usbEject','usbResolve','storageStatus'].includes(op)){
   if(choosing&&op!=='storageStatus')throw Error('请先完成文件操作');
   return storage.run(op,arg)
  }
  if(storage.busy&&['publish','temporary','remote','drop','folder','download','delta','continue','relay','benchmark'].includes(op))throw Error('请先完成磁盘操作');
  switch(op){
   case 'benchmark':if(choosing)throw Error('请先完成文件操作');try{return await pool.benchmark(arg)}finally{transfers.pump()}
   case 'windows':{
    const {openTools}=require('./windows.cjs');
    if(arg==='admin'||arg==='download'){
     const message=arg==='admin'?'以管理员权限打开独立的 Windows 控制台？仅在获准管理的电脑上使用。':'按原版配置自动下载软件包到 WindowsTools 下的缓存目录？需要网络和可用磁盘空间。';
     const answer=await dialog.showMessageBox(win,{type:'question',buttons:['取消','继续'],defaultId:0,cancelId:0,message});
     if(answer.response!==1)return false
    }
    await openTools(arg,{platform:process.platform,root:path.dirname(process.resourcesPath),shell:require('electron').shell});
    return true
   }
   case 'state':return {...pool.state(),queue:transfers.view()};
   case 'continue':case 'discard':case 'up':return transfers.action(op,arg);
   case 'create':return pool.create(arg);
   case 'join':return pool.join(arg.ip,arg.code);
   case 'leave':return pool.leave();
   case 'warm':return pool.warm(arg===true);
   case 'clip':return pool.shareText(arg);
   case 'copyClip':{
    const c=pool.state().clips.find(x=>x.ip===arg.ip&&x.until===arg.until&&x.text===arg.text);
    if(!c)throw Error('内容已更新或过期');
    require('electron').clipboard.writeText(c.text);return
   }
   case 'remove':return pool.remove(arg);
   case 'pause':return pool.pause();
   case 'resume':return pool.resume();
   case 'relay':try{return await pool.relay(arg)}finally{transfers.pump()}
   case 'cancel':return transfers.cancel();
   case 'drop':
   case 'remote':
   case 'folder':
   case 'temporary':
   case 'publish':
   case 'delta':
   case 'download':{
    if(choosing||(pool.job&&!['download','delta'].includes(op)))throw Error('请先完成当前操作');
    const publishing=['folder','drop','publish','temporary'].includes(op);
    const visible=publishing&&arg?.visible===true;
    if(publishing)arg=arg?.payload;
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
      const consent=await dialog.showMessageBox(win,{type:'question',message:visible?'附近可联网设备都能免码下载这些项目和所有子目录，请确认内容可以公开。':remote?'通过当前 SSH 连接将此文件共享给全池成员？':'共享以下项目及全部子目录和隐藏文件？请先关闭虚拟机并检查隐私文件。',detail,buttons:['取消','确认共享'],defaultId:0,cancelId:0});
      if(consent.response!==1)return;
      if(remote)await pool.publishRemote(await service.remoteSource(arg.id,arg.path));
      else await pool.publish(arg,0,visible)
     }else if(op==='publish'||op==='temporary'){
      const r=await dialog.showOpenDialog(win,{title:visible?'公开到局域网 · 无需配对即可下载':'仅共享给已配对成员',properties:['openFile','multiSelections']});
      if(!r.canceled){
       if(visible&&(await dialog.showMessageBox(win,{type:'warning',message:'允许局域网内可连接的所有人免码下载这些文件？',detail:r.filePaths.join('\n'),buttons:['取消','确认公开'],cancelId:0,defaultId:0})).response!==1)return;
       await pool.publish(r.filePaths,op==='temporary'?arg:0,visible)
      }
     }else{
      const file=pool.get(arg);
      let baseline;
      if(op==='delta'){
       const picked=await dialog.showOpenDialog(win,{title:'只读参照 · 选择旧磁盘或上次收到的 ZIP，请先关闭虚拟机',properties:['openFile']});
       if(picked.canceled)return;
       baseline=picked.filePaths[0]
      }
      const r=await dialog.showSaveDialog(win,{title:'另存为新文件 · 不覆盖已有文件',defaultPath:path.join(app.getPath('downloads'),safeName(file.name))});
      if(!r.canceled)transfers.add(arg,r.filePath,baseline);
     }
    }finally{choosing=false;transfers.pump()}
    return;
   }
   default:throw Error('操作不可用');
  }
 });
 win.on('close',e=>{
  if(closing)return;
  if(storage.busy){e.preventDefault();dialog.showErrorBox('磁盘操作中','请等待本次操作完成。');return}
  if(dialog.showMessageBoxSync(win,{type:'question',title:'退出 LabBoost',message:'退出将断开 SSH、停止共享。未完成的共享池下载会保留在本机，重新加入后可继续。',buttons:['继续使用','退出'],defaultId:0,cancelId:0})!==1){e.preventDefault();return}
  closing=true;
 });
 await win.loadURL(service.url);
}
if(!app.requestSingleInstanceLock())app.quit();
else{
 app.on('second-instance',()=>{const w=win||loginWindow;if(w&&!w.isDestroyed()){w.restore();w.focus()}});
 app.whenReady().then(unlock).catch(e=>{dialog.showErrorBox('LabBoost 启动失败',e.message);app.exit(1)});
 app.on('window-all-closed',async()=>{
  service?.server.close();for(const ws of service?.wss.clients||[])ws.terminate();
  await transfers?.close();await pool?.close();app.quit()
 });
}
