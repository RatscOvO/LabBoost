'use strict';
const path=require('node:path'),fs=require('node:fs/promises'),vm=require('./machines.cjs');
const exec=require('node:util').promisify(require('node:child_process').execFile);
const {randomUUID}=require('node:crypto');
const system=file=>path.join(process.env.SystemRoot,'System32',file);
async function usb(device,selection){
 if(process.platform!=='win32')throw Error('USB 检测需要 Windows 10 或 11');
 try{
  const {stdout}=await exec(system('WindowsPowerShell/v1.0/powershell.exe'),['-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',path.join(__dirname,'usb.ps1')],{windowsHide:true,timeout:60000,cwd:process.env.SystemRoot,env:{...process.env,LABBOOST_USB_ID:device?.token||'',LABBOOST_USB_SELECTION:selection?Buffer.from(JSON.stringify(selection)).toString('base64'):''}});
  return JSON.parse(stdout.trim())
 }catch{throw Error('Windows 未确认结果。请刷新设备，检查系统权限或使用系统安全删除硬件。')}
}
async function stopped(){
 if(process.platform!=='win32')return;
 const {stdout}=await exec(system('tasklist.exe'),['/NH','/FO','CSV'],{windowsHide:true,timeout:15000,maxBuffer:5*1024**2});
 if(!stdout.includes('","'))throw Error('无法确认虚拟机进程，请稍后重试');
 if(/^"(vmware-vmx[^"]*|VirtualBoxVM|VBoxHeadless)\.exe"/im.test(stdout))throw Error('检测到运行中的虚拟机进程，请先完全关机')
}
function vetoText({code,veto,reason}){
 if(code===0)return 'Windows 已接受弹出请求。请等盘符消失并确认系统提示后再拔出。';
 const type=({1:'设备不支持热拔出',2:'待处理的移除请求',3:'Windows 应用',4:'Windows 服务',5:'有文件仍打开',6:'设备',7:'驱动程序',8:'当前状态不允许',9:'设备供电不足',10:'设备不可禁用',11:'旧版驱动',12:'权限不足'})[veto]||'系统未提供占用方';
 return '未弹出，请勿拔出。'+type+(reason?' · '+reason:'')+'（系统代码 '+code+'）。请保存文件、关闭相关窗口并把终端切到其他盘，再重试。'
}
function storage({app,win,dialog,shell,pool,transfers,requestUsb=usb}){
 const dirs=['home','desktop','documents','downloads','userData','appData'].map(k=>app.getPath(k));
 const protect=[...dirs,process.execPath,process.cwd(),process.env.SystemRoot,process.env.ProgramFiles,process.env.PUBLIC];
 let ticket=null;
 let rows=[],devices=[],dest='',busy=false,progress='';
 const pick=async title=>(await dialog.showOpenDialog(win,{title,properties:['openDirectory','createDirectory']})).filePaths[0];
 const confirm=async(message,detail,label)=>(await dialog.showMessageBox(win,{type:'warning',message,detail,buttons:['取消',label],defaultId:0,cancelId:0})).response===1;
 const inUse=()=>[...pool.files.values()].map(f=>f.file||f.root).concat(transfers.rows.flatMap(r=>[r.target,transfers.baselines.get(r.token)])).filter(Boolean);
 async function run(op,arg){
  if(op==='storageStatus')return progress;
  if(busy)throw Error('正在处理磁盘任务');
  busy=true;progress='';
  try{
   if(op==='vmScan'){
    let roots=[];
    if(arg==='choose'){
     const dir=await pick('选择存放虚拟机的目录或磁盘');if(!dir)return null;
     roots.push(dir)
    }else{
     roots=[...dirs.slice(1,4),path.join(dirs[0],'VirtualBox VMs'),path.join(dirs[0],'VMware')];
     for(const f of [path.join(dirs[5],'VMware','inventory.vmls'),path.join(dirs[0],'.VirtualBox','VirtualBox.xml')]){
      try{
       if((await fs.stat(f)).size>4e6)continue;
       const raw=await fs.readFile(f,'utf8');
       for(const m of raw.matchAll(/(?:config|src)\s*=\s*"([^"]+\.(?:vmx|vbox))"/gi)){
        const v=m[1].replaceAll('&amp;','&');if(/^[a-z]:[\\/]/i.test(v))roots.unshift(path.dirname(v))
       }
      }catch{}
     }
    }
    const result=await vm.discover(roots,protect);rows=result.rows;
    return {...result,rows:rows.map(({signature,...data})=>data)}
   }
   if(op==='vmDest'){dest=await pick('选择目标位置，可在此新建文件夹')||dest;return dest}
   if(op==='vmMove'){
    if(!dest||!Array.isArray(arg.items)||!arg.items.length)throw Error('请选择虚拟机和目标目录');
    if(pool.job||transfers.running)throw Error('请等待文件传输完成');
    const parent=arg.folder?path.join(dest,vm.name(arg.folder)):dest;
    if(arg.folder&&await vm.exists(parent))throw Error('新建文件夹已存在，请换个名字或直接选择该目录');
    if(!vm.inside(dest,parent))throw Error('目标超出所选位置');
    const plan=arg.items.map(({id,name})=>{
     const row=rows.find(x=>x.id===id);
     if(!row||row.problem)throw Error('请重新扫描');
     return {row,target:path.join(parent,vm.name(name))}
    });
    const set=new Set();
    for(const {row,target} of plan){
     if(set.has(target.toLowerCase())||await vm.exists(target))throw Error('目标重名或已存在：'+target);
     set.add(target.toLowerCase());
     if(vm.inside(row.root,parent)||inUse().some(p=>vm.inside(row.root,p)||vm.inside(p,row.root)||vm.inside(p,target)))throw Error('请检查目标位置，并先撤回相关共享或完成传输');
     if(plan.some(x=>x.row!==row&&vm.inside(row.root,x.row.root)))throw Error('不能同时移动父子目录')
    }
    if(new Set(plan.map(x=>x.row.id)).size!==plan.length)throw Error('请勿重复选择');
    await stopped();
    const detail=plan.map(x=>x.row.root+'\n→ '+x.target).join('\n\n')+'\n\n包括目录内的全部文件。请确认虚拟机无外部引用、无其他虚拟机依赖这些磁盘。移动后需从新位置打开配置。跨盘校验后'+(arg.recycle===true?'将尝试把源目录送入回收站，部分磁盘可能不支持恢复。':'保留原件。');
    if(!await confirm('已彻底关机并备份？确认整理 '+plan.length+' 个完整目录？',detail,'确认整理'))return null;
    if(arg.folder)await fs.mkdir(parent);
    const log=[];
    for(const {row,target} of plan){
     try{
      await stopped();
      if(!vm.inside(parent,target))throw Error('请检查目标位置');
      const result=await vm.relocate(row,target,{protect,trash:arg.recycle===true?async src=>{await stopped();await shell.trashItem(src)}:null,
       progress:(phase,n,total,file)=>{progress=phase+' '+Math.floor(n*100/Math.max(1,total))+'% · '+file}});
      log.push(result+' → '+target)
     }catch(e){log.push('未完成 '+row.root+' · '+e.message);break}
    }
    rows=[];return log.join('\n')
   }
   if(op==='usbList'){
    ticket=null;devices=[];
    devices=(await requestUsb()).map(d=>({...d,id:randomUUID()}));
    return devices.map(({id,letters,model,bytes,partitions})=>({id,letters,model,bytes,partitions}))
   }
   if(op==='usbEject'||op==='usbResolve'){
    const resolve=op==='usbResolve';
    const disk=resolve?ticket?.disk:devices.find(d=>d.id===arg);if(!disk)throw Error('请刷新设备列表');
    if(pool.job||transfers.running)throw Error('请先等待传输完成，再弹出设备');
    if([...protect,...inUse()].some(p=>p&&disk.letters.includes(p.slice(0,2).toUpperCase())))throw Error('LabBoost 程序、共享文件或下载队列仍使用此设备。请先撤回共享、检查队列，或退出后从本机磁盘运行。');
    let selection;
    if(resolve){
     const app=ticket.apps.get(arg?.id);
     if(!app||Date.now()>ticket.until||!(app.folder?arg.mode==='folder':['close','force'].includes(arg.mode)))throw Error('占用信息已过期，请重新检测并安全弹出');
     const force=arg.mode==='force';
     if(app.folder){
      if(!await confirm('关闭本盘文件夹窗口并重试弹出？',app.folder+'\n可能同时关闭该窗口中的其他标签页。请先确认没有复制任务。','关闭此窗口'))return null
     }else if(!await confirm(force?'强制结束 '+app.exe+' 并重试弹出？':'请求关闭 '+app.exe+' 并重试弹出？',
       disk.model+' · '+disk.letters.join('、')+'\nPID '+app.number+' · '+app.image+'\n\n'+(force?'该进程的所有窗口都会结束，未保存的内容可能丢失，正在写入的文件可能损坏。请确认已保存并停止写入。':'请注意应用的保存提示。不会自动强制结束。'),
       force?'确认强制结束':'请求关闭'))return null;
     if(Date.now()>ticket.until)throw Error('占用信息已过期，请重新检测');
     selection={...app,mode:arg.mode}
    }else if(!await confirm('向 Windows 请求安全弹出整块 USB 磁盘？',disk.model+' · '+disk.letters.join('、')+' · 共 '+disk.partitions+' 个分区。请确认读写已完成。文件占用时将自动重试一次。','安全弹出'))return null;
    devices=[];ticket=null;
    let result=await requestUsb(disk,selection);
    if(!resolve&&result.code!==0&&result.veto===5){
     progress='有文件正在使用，等待 2 秒后再请求一次…';
     await new Promise(resolve=>setTimeout(resolve,2000));
     result=await requestUsb(disk)
    }
    const apps=new Map(),list=[],folders=[];
    if(result.code!==0&&[3,5].includes(result.veto)){
     for(const f of result.folders||[]){
      if(!f.hwnd||typeof f.folder!=='string'||!disk.letters.includes(f.folder.slice(0,2).toUpperCase()))continue;
      const id=randomUUID();apps.set(id,{hwnd:f.hwnd,folder:f.folder});folders.push({id,folder:f.folder})
     }
     for(const a of result.apps||[]){
      if(!Number.isSafeInteger(a.number)||a.number<=4||a.number===process.pid||!a.image||!a.started||!a.exe)continue;
      const id=randomUUID();apps.set(id,a);list.push({id,exe:a.exe,pid:a.number})
     }
    }
    if(apps.size)ticket={disk,apps,until:Date.now()+120000};
    return {message:(result.note||'')+vetoText(result),apps:list,folders}
   }
   throw Error('未知存储操作')
  }finally{busy=false;progress=''}
 }
 return {run,get busy(){return busy}}
}
module.exports={storage,vetoText};
