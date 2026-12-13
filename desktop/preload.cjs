const {contextBridge,ipcRenderer,webUtils}=require('electron');
contextBridge.exposeInMainWorld('nenePool',{
 call:(op,arg)=>{if(op==='drop')throw Error('需要本机文件');return ipcRenderer.invoke('pool',op,arg)},
 drop:files=>ipcRenderer.invoke('pool','drop',files.map(file=>webUtils.getPathForFile(file)))
});
