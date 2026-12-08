const {contextBridge,ipcRenderer}=require('electron')
const api={}
for (const name of ['history','prefs','settings','begin','pcm','video','note','end','retry','clean','folder','copy','trash','export','micSettings','ink'])
  api[name]=(...args)=>ipcRenderer.invoke(name,...args)
api.onCommand=fn=>ipcRenderer.on('command',(_,name)=>fn(name))
api.onRefresh=handler=>ipcRenderer.on('refresh',handler)
api.onLive=fn=>ipcRenderer.on('live',(_,text)=>fn(text))
api.onNotice=handler=>ipcRenderer.on('notice',(_,message)=>handler(message))
contextBridge.exposeInMainWorld('bulles',api)
