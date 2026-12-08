const {contextBridge,ipcRenderer}=require('electron')
const api={}
for (const name of ['history','prefs','settings','begin','pcm','video','note','end','retry','clean','folder'])
  api[name]=(...args)=>ipcRenderer.invoke(name,...args)
api.onRefresh=handler=>ipcRenderer.on('refresh',handler)
api.onNotice=handler=>ipcRenderer.on('notice',(_,message)=>handler(message))
contextBridge.exposeInMainWorld('bulles',api)
