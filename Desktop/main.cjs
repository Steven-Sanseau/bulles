const {app, BrowserWindow, ipcMain, session, desktopCapturer, safeStorage, shell, dialog, protocol, net} = require('electron')
const fs = require('node:fs/promises')
const path = require('node:path')
const {pathToFileURL,fileURLToPath} = require('node:url')
const {services, header, transcribe} = require('./speech.cjs')

const smoke = process.argv.includes('--smoke-test')
if (smoke) {
  app.commandLine.appendSwitch('use-fake-device-for-media-stream')
  app.commandLine.appendSwitch('use-fake-ui-for-media-stream')
  app.setPath('userData', require('node:fs').mkdtempSync(path.join(app.getPath('temp'),'bulles-test-')))
}
const root = smoke ? path.join(app.getPath('userData'),'sessions') : path.join(app.getPath('home'),'Bulles')
const configPath = path.join(app.getPath('userData'),'settings.json')
function isStudioFrame(frame) {
  if (!frame || frame !== win?.webContents.mainFrame) return false
  try {
    return path.relative(path.join(__dirname,'index.html'), fileURLToPath(frame.url)) === ''
  } catch { return false }
}
const idPattern = /^\d{4}-\d\d-\d\d_\d\d-\d\d-\d\d(?:-\d{3})?$/
let config = {provider:'assemblyai',days:0,keys:{}}
let active, win
const busy = new Set()
const folder = id => {
  if (!idPattern.test(id)) throw Error('Session inconnue.')
  return path.join(root,id)
}
const json = async file => JSON.parse(await fs.readFile(file,'utf8'))
async function save(file,value) {
  const temp = file + '.' + require('node:crypto').randomUUID() + '.tmp'
  await fs.writeFile(temp,JSON.stringify(value,null,2),{mode:0o600})
  await fs.rename(temp,file)
}

async function history() {
  const dirs = await fs.readdir(root,{withFileTypes:true})
  const sessions = []
  for (const dir of dirs) {
    if (!dir.isDirectory() || !idPattern.test(dir.name)) continue
    try { sessions.push({id:dir.name, ...await json(path.join(folder(dir.name),'session.json'))}) } catch {}
  }
  return sessions.sort((a,b) => b.id.localeCompare(a.id))
}
async function clean(all = false) {
  if (!all && !config.days) return
  for (const entry of await history()) {
    if (busy.has(entry.id) || active?.id === entry.id) continue
    if (all || Date.now()-Date.parse(entry.startedAt)-entry.durationMs >= config.days*86400000)
      await shell.trashItem(folder(entry.id))
  }
  win?.webContents.send('refresh')
}
function keyFor(provider) {
  const variable = (provider === 'grok' ? 'XAI' : provider.toUpperCase()) + '_API_KEY'
  return process.env[variable] || (config.keys[provider] && safeStorage.decryptString(Buffer.from(config.keys[provider],'base64')))
}
async function transcript(id) {
  if (busy.has(id)) return
  busy.add(id)
  const dir = folder(id)
  try {
    const record = await json(path.join(dir,'session.json'))
    try {
      const key = keyFor(config.provider)
      if (!key) throw Error('Ajoutez votre clé ' + services[config.provider].name + ' dans les réglages, puis relancez la transcription.')
      const words = await transcribe(path.join(dir,'audio.wav'),config.provider,key)
      let index = 0
      for (const note of record.annotations) {
        const text = []
        while (index < words.length && words[index].start <= note.timeMs) text.push(words[index++].text)
        note.text = text.join(' ')
      }
      record.rest = words.slice(index).map(w => w.text).join(' ')
      delete record.transcriptionError
    } catch (error) { record.transcriptionError = error.message }
    const blocks = record.annotations.map(note => '## '+note.index+' · '+(note.timeMs/1000).toFixed(1)+' s\n\n'+note.text+'\n\n![Annotation]('+note.screenshot+')')
    await fs.writeFile(path.join(dir,'session.md'),[...blocks,record.rest].join('\n\n'))
    await save(path.join(dir,'session.json'),record)
  } finally { busy.delete(id); win?.webContents.send('refresh') }
}
function handle(name, fn) {
  ipcMain.handle(name,(event,...args) => {
    if (!isStudioFrame(event.senderFrame)) throw Error('Origine inconnue.')
    return fn(...args)
  })
}
handle('history',history)
handle('prefs',() => ({provider:config.provider,days:config.days,providers:Object.fromEntries(Object.entries(services).map(([id,s])=>[id,s.name]))}))
handle('settings',async ({provider,days,key}) => {
  if (!Object.hasOwn(services,provider) || ![0,1,3,7,30].includes(days)) throw Error('Réglages invalides.')
  if (key) {
    if (!safeStorage.isEncryptionAvailable() || (process.platform==='linux' && safeStorage.getSelectedStorageBackend()==='basic_text'))
      throw Error('Activez le trousseau système pour enregistrer la clé, ou utilisez la variable API du fournisseur.')
    config.keys[provider]=safeStorage.encryptString(key).toString('base64')
  }
  config.provider=provider; config.days=days
  await save(configPath,config); await clean()
})
handle('begin',async () => {
  if (active) throw Error('Un enregistrement est déjà en cours.')
  const now = new Date()
  const id = now.toISOString().replace('T','_').replace(/[:.]/g,'-').slice(0,-1)
  await fs.mkdir(folder(id))
  const record = {startedAt:now.toISOString(),durationMs:0,rest:'',annotations:[]}
  const dir = folder(id)
  await fs.writeFile(path.join(dir,'audio.wav'),header(0))
  await fs.writeFile(path.join(dir,'ecran.webm'),'')
  active={id,record,bytes:0,queue:Promise.resolve()}
  return id
})
function append(kind,data) {
  const current=active
  if (!current) throw Error('Capture inactive.')
  const buffer=Buffer.from(data)
  current.queue=current.queue.then(async () => {
    await fs.appendFile(path.join(folder(current.id),kind),buffer)
    if (kind==='audio.wav') current.bytes += buffer.length
  })
  return current.queue
}
handle('pcm', data => append('audio.wav',data))
handle('video', data => append('ecran.webm',data))
handle('note', async (ms,data) => {
  const current=active
  if (!current) throw Error('Capture inactive.')
  const index=current.record.annotations.length+1
  const screenshot=String(index).padStart(2,'0')+'.png'
  current.record.annotations.push({index,timeMs:Math.round(ms),screenshot,text:''})
  await fs.writeFile(path.join(folder(current.id),screenshot),Buffer.from(data))
})
handle('end',async duration => {
  const current=active
  if (!current) return
  try {
    await current.queue
    const dir=folder(current.id)
    const file=await fs.open(path.join(dir,'audio.wav'),'r+')
    try { await file.write(header(current.bytes),0,44,0) } finally { await file.close() }
    current.record.durationMs=Math.round(duration)
    await save(path.join(dir,'session.json'),current.record)
    if (!smoke) transcript(current.id).catch(report)
    return current.id
  } finally { active=undefined }
})
handle('retry',transcript)
handle('clean',async () => {
  const {response}=await dialog.showMessageBox(win,{type:'question',buttons:['Annuler','Mettre à la corbeille'],defaultId:0,cancelId:0,message:'Déplacer toutes les sessions terminées à la corbeille ?'})
  if (response===1) await clean(true)
})
handle('folder',id=>shell.openPath(folder(id)))
function report(error) { win?.webContents.send('notice',error.message) }

protocol.registerSchemesAsPrivileged([{scheme:'bulles-media',privileges:{standard:true,secure:true,stream:true,supportFetchAPI:true}}])
app.whenReady().then(async () => {
  await fs.mkdir(root,{recursive:true})
  try { config={...config,...await json(configPath)} } catch (error) { if (error.code!=='ENOENT') throw error }
  protocol.handle('bulles-media',req=>{
    const [id,name]=new URL(req.url).pathname.slice(1).split('/')
    if (!idPattern.test(id) || !/^(?:ecran\.(?:mov|webm)|\d+\.png)$/.test(name)) return new Response(null,{status:404})
    return net.fetch(pathToFileURL(path.join(folder(id),name)).href,{headers:req.headers})
  })
  session.defaultSession.setDisplayMediaRequestHandler(async (request,callback)=>{
    try {
      if (!isStudioFrame(request.frame)) return callback({})
      const screens=await desktopCapturer.getSources({types:['screen'],thumbnailSize:{width:0,height:0}})
      if (!screens.length) return callback({})
      let chosen=0
      if (screens.length>1 && !smoke) chosen=(await dialog.showMessageBox(win,{message:'Choisissez un écran',buttons:[...screens.map(s=>s.name),'Annuler'],cancelId:screens.length})).response
      callback(screens[chosen]?{video:screens[chosen]}:{})
    } catch { callback({}) }
  })
  win=new BrowserWindow({width:1080,height:720,minWidth:720,minHeight:480,title:'Bulles Studio',icon:path.join(__dirname,'icon.png'),webPreferences:{preload:path.join(__dirname,'preload.cjs'),sandbox:true,contextIsolation:true,nodeIntegration:false}})
  win.removeMenu()
  win.webContents.setWindowOpenHandler(()=>({action:'deny'}))
  win.webContents.on('will-navigate',event=>event.preventDefault())
  win.on('close',event=>{ if (active || busy.size) {event.preventDefault(); report(Error('Arrêtez la capture et attendez la fin de la transcription.'))} })
  await win.loadFile(path.join(__dirname,'index.html'))
  if (smoke) {
    try {
      await win.webContents.executeJavaScript('window.testCapture()')
      const [item]=await history()
      const dir=folder(item.id)
      for (const file of ['audio.wav','ecran.webm','01.png']) {
        if ((await fs.stat(path.join(dir,file))).size<100) throw Error('Fichier vide : '+file)
      }
      if (item.durationMs<1500 || item.annotations.length!==1) throw Error('Session invalide.')
      if (process.env.RUNNER_TEMP) await save(path.join(process.env.RUNNER_TEMP,'bulles-smoke.json'),{durationMs:item.durationMs,notes:item.annotations.length})
      console.log('BULLES_CAPTURE_OK',item.durationMs)
      app.exit(0)
    } catch (error) {
      if (process.env.RUNNER_TEMP) await fs.writeFile(path.join(process.env.RUNNER_TEMP,'bulles-smoke-error.txt'),String(error.stack || error))
      console.error(error); app.exit(1)
    }
  } else {
    await clean()
    setInterval(()=>clean().catch(report),3600000).unref()
  }
}).catch(error=>{console.error(error);app.exit(1)})
app.on('window-all-closed',()=>app.quit())
