const {app, BrowserWindow, ipcMain, session, desktopCapturer, safeStorage, shell, dialog, protocol, net} = require('electron')
const fs = require('node:fs/promises')
const path = require('node:path')
const {pathToFileURL,fileURLToPath} = require('node:url')
const {services, header, transcribe} = require('./speech.cjs')

const {defaults,registerShortcuts,pruneMedia,copySession,pasteSession,exportVideo,markdown,expire}=require('./controls.cjs')
const {screen,globalShortcut}=require('electron')
const {describePoint,pasteClipboard}=require('./platform.cjs')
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
let config = {...defaults,provider:'assemblyai',days:0,keys:{}}
let active, win, overlay, captureDisplay, panel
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
async function clean(all=false, mediaOnly=false) {
  let changed=false
  for (const entry of await history()) {
    if (busy.has(entry.id) || active?.id === entry.id) continue
    const dir=folder(entry.id)
    const age=Date.now()-Date.parse(entry.startedAt)-entry.durationMs
    if (!mediaOnly && (all || expire(config.days,age))) {
      await shell.trashItem(dir)
      changed=true
    } else {
      const record=await json(path.join(dir,'session.json'))
      if (await pruneMedia(dir,record,config,age,mediaOnly)) {
        await save(path.join(dir,'session.json'),record)
        await fs.writeFile(path.join(dir,'session.md'),markdown(record));changed=true
      }
    }
  }
  if (changed) win?.webContents.send('refresh')
}
function keyFor(provider) {
  const variable = (provider === 'grok' ? 'XAI' : provider.toUpperCase()) + '_API_KEY'
  return process.env[variable] || (config.keys[provider] && safeStorage.decryptString(Buffer.from(config.keys[provider],'base64')))
}
async function transcript(id,recordingSpeech,live) {
  if (busy.has(id)) return
  busy.add(id)
  const dir = folder(id)
  try {
    const record = await json(path.join(dir,'session.json'))
    try {
      const {provider,model,language,key}=recordingSpeech||{provider:config.provider,model:config.models[config.provider],language:config.language,key:keyFor(config.provider)}
      if (!key) throw Error('Ajoutez votre clé ' + services[provider].name + ' dans les réglages, puis relancez la transcription.')
      const liveWords=await live?.finish()
      const words=liveWords?.length?liveWords:await transcribe(path.join(dir,'audio.wav'),provider,key,model,language)
      let index = 0
      for (const note of record.annotations) {
        const text = []
        while (index < words.length && words[index].start <= note.timeMs) text.push(words[index++].text)
        note.text = text.join(' ')
      }
      record.rest = words.slice(index).map(w => w.text).join(' ')
      if (!words.length) throw Error('Aucun texte détecté dans cet enregistrement.')
      delete record.transcriptionError
    } catch (error) { record.transcriptionError = error.message }
    await pruneMedia(dir,record,config,Date.now()-Date.parse(record.startedAt)-record.durationMs)
    await fs.writeFile(path.join(dir,'session.md'),markdown(record))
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
handle('prefs',async () => {
  const {keys,...visible}=config
  const base=app.isPackaged ? process.resourcesPath : path.join(__dirname,'..','Resources')
  const table=await fs.readFile(path.join(base,'Interface.tsv'),'utf8')
  return {...visible,table,packaged:app.isPackaged,platform:process.platform,defaults:defaults.shortcuts,providers:services,hasKeys:Object.fromEntries(Object.keys(services).map(id=>[id,Boolean(keys[id] || process.env[(id==='grok'?'XAI':id.toUpperCase())+'_API_KEY'])]))}
})
handle('settings',async options => {
  const {provider,days,key,model,language,locale,zoom,pasteImages,microphone,audioDays,imageDays,shortcuts}=options
  const periods=[0,1,3,7,30], langs=['fr','en','es','de','pt','zh','hi','ar']
  if (!Object.hasOwn(services,provider) || !periods.includes(days) || !periods.includes(imageDays) || ![...periods,-1].includes(audioDays)
    || !['auto',...langs].includes(language) || !['system',...langs,'zh-Hans'].includes(locale) || ![1,1.5,2,2.5,3,3.5,4].includes(zoom)
    || typeof microphone!=='string' || typeof model!=='string' || typeof pasteImages!=='boolean') throw Error('Réglages invalides.')
  const next={...config,provider,days,language,locale,zoom,pasteImages,microphone,audioDays,imageDays,shortcuts,models:{...config.models,[provider]:model},keys:{...config.keys}}
  if (key) {
    if (!safeStorage.isEncryptionAvailable() || (process.platform==='linux' && safeStorage.getSelectedStorageBackend()==='basic_text')) throw Error('Activez le trousseau système pour enregistrer la clé.')
    next.keys[provider]=safeStorage.encryptString(key).toString('base64')
  }
  try {
    if (JSON.stringify(shortcuts)!==JSON.stringify(config.shortcuts)) registerShortcuts(shortcuts,dispatch)
    await save(configPath,next)
  } catch(error){try {registerShortcuts(config.shortcuts,dispatch)}catch{}; throw error}
  config=next;await clean()
})
handle('copy',async id=>copySession(folder(id),await json(path.join(folder(id),'session.json')),config.pasteImages))
handle('export',async (id,range)=>exportVideo(win,folder(id),await json(path.join(folder(id),'session.json')),range,smoke?path.join(root,'export.mp4'):undefined))
handle('trash',async id=>{
  if (busy.has(id)||active?.id===id) throw Error('Session en cours.')
  const {response}=await dialog.showMessageBox(win,{message:'Mettre cette session à la corbeille ?',buttons:['Annuler','Mettre à la corbeille'],cancelId:0})
  if(response===1){await shell.trashItem(folder(id));win.webContents.send('refresh')}
})
handle('micSettings',async ()=>{
  if(process.platform==='win32') await shell.openExternal('ms-settings:privacy-microphone')
  else await dialog.showMessageBox(win,{message:'Dans les paramètres Son du système, choisissez un microphone dans Entrée.'})
})
function dispatch(name){
  if(name==='panel'){if(panel && !panel.isDestroyed()){panel.isVisible()?panel.hide():panel.show()}else{win.show();win.focus()}return}
  if(name==='purge'){dialog.showMessageBox(win,{message:'Mettre tous les audios et captures à la corbeille ?',buttons:['Annuler','Mettre à la corbeille'],cancelId:0}).then(({response})=>response===1 && clean(false,true)).catch(report);return}
  if(name==='copy'){
    history().then(async([item])=>{if(item){await pasteSession(folder(item.id),item,config.pasteImages,pasteClipboard)}}).catch(report)
    return
  }
  win.webContents.send('command',name)
}
let finishInk
function auxiliary(bounds,extra={}){
  const w=new BrowserWindow({...bounds,...extra,show:false,frame:false,skipTaskbar:true,alwaysOnTop:true,resizable:false,webPreferences:{preload:path.join(__dirname,'aux-preload.cjs'),sandbox:true,contextIsolation:true,nodeIntegration:false}})
  w.webContents.setWindowOpenHandler(()=>({action:'deny'}))
  w.webContents.on('will-navigate',event=>event.preventDefault())
  return w
}
ipcMain.on('aux-command',(event,name,value)=>{
  if(event.sender===panel?.webContents && ['record','annotate'].includes(name))dispatch(name)
  if(event.sender===overlay?.webContents && name==='ink' && Array.isArray(value) && value.length<=16000 && value.every(p=>Array.isArray(p)&&p.length===2&&p.every(n=>Number.isFinite(n)&&n>=0&&n<=1)))finishInk?.(value)
})
handle('ink',async()=>{
  if(!active||overlay)return []
  const bounds=(captureDisplay||screen.getPrimaryDisplay()).bounds
  const w=auxiliary(bounds,{transparent:true,hasShadow:false});overlay=w
  try{
    await w.loadFile(path.join(__dirname,'ink.html'))
    return await new Promise(resolve=>{finishInk=resolve;w.once('closed',()=>resolve([]));w.setAlwaysOnTop(true,'screen-saver');w.show();w.focus()
      if(smoke)setTimeout(()=>{
        for(const [type,x,y] of [['mouseDown',100,100],['mouseMove',130,120],['mouseUp',145,140]]){
          w.webContents.sendInputEvent({type,x,y,button:'left',clickCount:1,modifiers:type==='mouseMove'?['leftButtonDown']:[]})
        }
      },300)
    })
  }finally{finishInk=null;overlay=null;if(!w.isDestroyed())w.close()}
})
async function openPanel(){
  const area=(captureDisplay||screen.getPrimaryDisplay()).workArea
  const w=auxiliary({x:area.x+area.width-254,y:area.y+12,width:240,height:76});panel=w
  w.once('closed',()=>{if(panel===w)panel=null})
  await w.loadFile(path.join(__dirname,'panel.html'));if(!w.isDestroyed())w.showInactive()
}
handle('begin',async () => {
  if (active) throw Error('Un enregistrement est déjà en cours.')
  const now = new Date()
  const id = now.toISOString().replace('T','_').replace(/[:.]/g,'-').slice(0,-1)
  await fs.mkdir(folder(id))
  const record = {startedAt:now.toISOString(),durationMs:0,rest:'',annotations:[],peaks:[]}
  const dir = folder(id)
  await fs.writeFile(path.join(dir,'audio.wav'),header(0))
  await fs.writeFile(path.join(dir,'ecran.webm'),'')
  active={id,record,bytes:0,queue:Promise.resolve()}
  if(!smoke){try{active.speech={provider:config.provider,model:config.models[config.provider],language:config.language,key:keyFor(config.provider)}}catch(error){report(error)}}
  if(!smoke)openPanel().catch(report)
  return id
})
function append(kind,data) {
  const current=active
  if (!current) throw Error('Capture inactive.')
  const buffer=Buffer.from(data)
  current.queue=current.queue.then(async () => {
    await fs.appendFile(path.join(folder(current.id),kind),buffer)
    if (kind==='audio.wav') {
      let peak=0
      for(let i=0;i+1<buffer.length;i+=2)peak=Math.max(peak,Math.abs(buffer.readInt16LE(i)))
      current.record.peaks.push(Math.min(255,Math.round(peak/128)))
      try{if(current.speech?.key&&!current.live&&!current.liveFailed&&peak>64){
        current.live=require('./live.cjs').liveStream(current.speech,current.bytes/32,text=>{
          if(active===current){win.webContents.send('live',text);panel?.webContents.send('live',text)}
        })
      }
      current.live?.send(buffer)
      }catch{current.liveFailed=true;current.live=null}
      current.bytes+=buffer.length
    }
  })
  return current.queue
}
handle('pcm', data => append('audio.wav',data))
handle('video', data => append('ecran.webm',data))
handle('note', async (ms,data,point) => {
  const current=active
  if (!current) throw Error('Capture inactive.')
  const index=current.record.annotations.length+1
  const screenshot=String(index).padStart(2,'0')+'.png'
  const note={index,timeMs:Math.round(ms),screenshot,text:''}
  current.record.annotations.push(note)
  if(point && [point.x,point.y].every(n=>Number.isFinite(n)&&n>=0&&n<=1)){
    const b=(captureDisplay||screen.getPrimaryDisplay()).bounds
    note.element=await describePoint({x:Math.round(b.x+b.width*point.x),y:Math.round(b.y+b.height*point.y)})
  }
  await fs.writeFile(path.join(folder(current.id),screenshot),Buffer.from(data))
})
handle('end',async (duration,hasSignal=true) => {
  const current=active
  if (!current) return
  try {
    await current.queue
    const dir=folder(current.id)
    const file=await fs.open(path.join(dir,'audio.wav'),'r+')
    try { await file.write(header(current.bytes),0,44,0) } finally { await file.close() }
    current.record.durationMs=Math.round(duration)
    await fs.writeFile(path.join(dir,'session.md'),markdown(current.record))
    if (!hasSignal) current.record.transcriptionError='Aucune voix enregistrée. Vérifiez le microphone dans Réglages → Autorisations.'
    await save(path.join(dir,'session.json'),current.record)
    if (!smoke && hasSignal) transcript(current.id,current.speech,current.live).catch(report)
    return current.id
  } finally { active=undefined; overlay?.close(); panel?.close() }
})
handle('retry',id=>transcript(id))
handle('clean',async () => {
  const {response}=await dialog.showMessageBox(win,{type:'question',buttons:['Annuler','Tout mettre à la corbeille','Selon mes réglages'],defaultId:0,cancelId:0,message:'Nettoyer les sessions ?'})
  if (response===1 || response===2) await clean(response===1)
})
handle('folder',id=>shell.openPath(folder(id)))
function report(error) { win?.webContents.send('notice',error.message) }

protocol.registerSchemesAsPrivileged([{scheme:'bulles-media',privileges:{standard:true,secure:true,stream:true,supportFetchAPI:true}}])
app.whenReady().then(async () => {
  await fs.mkdir(root,{recursive:true})
  try { config={...config,...await json(configPath)} } catch (error) { if (error.code!=='ENOENT') throw error }
  protocol.handle('bulles-media',req=>{
    if(req.url==='bulles-media://local/wordmark.png')return net.fetch(pathToFileURL(path.join(app.isPackaged?process.resourcesPath:path.join(__dirname,'..','Resources'),'BullesWordmark.png')).href)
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
      captureDisplay=screen.getAllDisplays().find(d=>String(d.id)===screens[chosen]?.display_id)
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
      await win.webContents.executeJavaScript(await fs.readFile(path.join(__dirname,'smoke.js'),'utf8'))
      if(process.env.RUNNER_TEMP){
        await win.webContents.executeJavaScript("document.getElementById('settings').onclick()")
        await fs.writeFile(path.join(process.env.RUNNER_TEMP,'bulles-settings.png'),(await win.webContents.capturePage()).toPNG())
        await win.webContents.executeJavaScript("document.getElementById('cancel').click()")
      }
      const [item]=await history()
      const dir=folder(item.id)
      for (const file of ['audio.wav','ecran.webm','01.png']) {
        if ((await fs.stat(path.join(dir,file))).size<100) throw Error('Fichier vide : '+file)
      }
      const ffmpeg=require('ffmpeg-static').replace(/app\.asar([/\\])/,'app.asar.unpacked$1')
      const decode=require('node:util').promisify(require('node:child_process').execFile)
      const [recovered,silent]=await history()
      for(const [file,expectedSignal] of [[path.join(folder(silent.id),'ecran.webm'),false],[path.join(folder(recovered.id),'ecran.webm'),true],[path.join(root,'export.mp4'),true]]){
        const {stdout}=await decode(ffmpeg,['-nostdin','-v','error','-i',file,'-map','0:a:0','-ac','1','-ar','16000','-f','s16le','pipe:1'],{encoding:'buffer',windowsHide:true})
        let peak=0
        for(let i=0;i+1<stdout.length;i+=2)peak=Math.max(peak,Math.abs(stdout.readInt16LE(i)))
        if(!stdout.length||(peak>128)!==expectedSignal)throw Error('Piste son incorrecte : '+path.basename(file)+' ('+peak+')')
        console.log('AUDIO_VERIFIED',path.basename(file),stdout.length,peak)
      }
      if ((await fs.stat(path.join(root,'export.mp4'))).size<1000) throw Error('Export MP4 vide')
      if (item.durationMs<1500 || item.annotations.length!==1) throw Error('Session invalide.')
      if (process.env.RUNNER_TEMP) await save(path.join(process.env.RUNNER_TEMP,'bulles-smoke.json'),{durationMs:item.durationMs,notes:item.annotations.length})
      console.log('BULLES_CAPTURE_OK',item.durationMs)
      app.exit(0)
    } catch (error) {
      if (process.env.RUNNER_TEMP) await fs.writeFile(path.join(process.env.RUNNER_TEMP,'bulles-smoke-error.txt'),String(error.stack || error))
      console.error(error); app.exit(1)
    }
  } else {
    try {registerShortcuts(config.shortcuts,dispatch)}catch(error){report(error)}
    await clean()
    setInterval(()=>clean().catch(report),3600000).unref()
  }
}).catch(error=>{console.error(error);app.exit(1)})
app.on('will-quit',()=>globalShortcut.unregisterAll())
app.on('window-all-closed',()=>app.quit())
