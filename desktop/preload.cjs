const {contextBridge,ipcRenderer,webUtils}=require('electron');
contextBridge.exposeInMainWorld('nenePool',{
 call:(op,arg)=>{if(op==='drop')throw Error('需要本机文件');return ipcRenderer.invoke('pool',op,arg)},
 drop:(files,visible)=>ipcRenderer.invoke('pool','drop',{visible,payload:files.map(file=>webUtils.getPathForFile(file))})
});
