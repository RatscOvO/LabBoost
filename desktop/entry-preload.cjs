const {contextBridge,ipcRenderer}=require('electron');
contextBridge.exposeInMainWorld('authorCheck',value=>ipcRenderer.invoke('authorCheck',value));
