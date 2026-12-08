const {contextBridge,ipcRenderer}=require('electron')
contextBridge.exposeInMainWorld('aux',{onLive:fn=>ipcRenderer.on('live',(_,text)=>fn(text)),send:(name,value)=>ipcRenderer.send('aux-command',name,value)})
