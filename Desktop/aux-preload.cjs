const {contextBridge,ipcRenderer}=require('electron')
contextBridge.exposeInMainWorld('aux',{send:(name,value)=>ipcRenderer.send('aux-command',name,value)})
