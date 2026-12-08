const {clipboard, dialog, globalShortcut, nativeImage, shell} = require('electron')
const fs = require('node:fs/promises')
const path = require('node:path')
const {execFile} = require('node:child_process')
const {promisify} = require('node:util')
const exec = promisify(execFile)
const defaults = {
  models:{}, language:'auto', locale:'system', zoom:2, pasteImages:true,
  audioDays:1, imageDays:7, microphone:'default',
  shortcuts:{record:'Ctrl+Alt+R', annotate:'Ctrl+Alt+B', panel:'Ctrl+Alt+H', copy:'Ctrl+Alt+V', purge:'Ctrl+Alt+Shift+Backspace'}
}
function registerShortcuts(shortcuts, dispatch) {
  globalShortcut.unregisterAll()
  for (const name of Object.keys(defaults.shortcuts)) {
    const accelerator = shortcuts[name]
    if (!accelerator) continue
    if (!globalShortcut.register(accelerator,()=>dispatch(name))) throw Error('Raccourci indisponible : '+accelerator)
  }
}
const expire = (days,age) => days !== 0 && (days === -1 || age >= days*86400000)
function screenshotName(name){return typeof name==='string' && /^\d+\.png$/.test(name)}
async function pruneMedia(dir, record, config, age, force=false) {
  if (force || (!record.transcriptionError && expire(config.audioDays,age))) {
    const file=path.join(dir,'audio.wav')
    if (await fs.stat(file).catch(()=>null)) await shell.trashItem(file)
  }
  if (!force && !expire(config.imageDays,age)) return false
  let changed=false
  for (const note of record.annotations) {
    if (!screenshotName(note.screenshot)) continue
    const file=path.join(dir,note.screenshot)
    if (await fs.stat(file).catch(()=>null)) await shell.trashItem(file)
    delete note.screenshot
    changed=true
  }
  return changed
}
function markdown(record) {
  const parts=record.annotations.map(n=>{
    const time=Math.floor(n.timeMs/1000)
    const heading='## '+n.index+' · Point à l’écran ('+Math.floor(time/60)+':'+String(time%60).padStart(2,'0')+')'
    return [heading,n.element,n.text,screenshotName(n.screenshot)?'![Annotation '+n.index+']('+n.screenshot+')':''].filter(Boolean).join('\n\n')
  })
  if (record.rest) parts.push(record.rest)
  return parts.join('\n\n')
}
async function copySession(dir,record,images) {
  const text=markdown(record)
  const escape=s=>String(s).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;')
  const html=[]
  for(const n of record.annotations){
    html.push('<p>'+escape(n.index)+' · '+escape(n.text)+'</p>')
    if(images && screenshotName(n.screenshot)){
      const data=await fs.readFile(path.join(dir,n.screenshot)).catch(()=>null)
      if(data) html.push('<img alt="Annotation" src="data:image/png;base64,'+data.toString('base64')+'">')
    }
  }
  html.push('<p>'+escape(record.rest || '')+'</p>')
  clipboard.write({text,html:html.join('')})
}
async function pasteSession(dir,record,images,paste){
  clipboard.writeText(markdown(record))
  await paste()
  if(!images)return
  for(const note of record.annotations){
    if(!screenshotName(note.screenshot))continue
    const data=await fs.readFile(path.join(dir,note.screenshot)).catch(()=>null)
    if(!data)continue
    const img=nativeImage.createFromBuffer(data)
    if(img.isEmpty())continue
    await new Promise(resolve=>setTimeout(resolve,250))
    clipboard.writeImage(img);await paste()
  }
}
async function exportVideo(window, dir, record, range, outputForTest) {
  const duration=record.durationMs/1000
  if (!Number.isFinite(range.start)||!Number.isFinite(range.end)||range.start<0||range.end>duration+0.01||range.start>=range.end)
    throw Error('Choisissez un début et une fin dans la vidéo.')
  const source=path.join(dir,'ecran.webm')
  const target=outputForTest || (await dialog.showSaveDialog(window,{defaultPath:'Bulles-'+path.basename(dir)+'.mp4',filters:[{name:'Vidéo MP4',extensions:['mp4']}]})).filePath
  if (!target) return
  const temp=path.join(path.dirname(target),'.bulles-'+require('node:crypto').randomUUID()+'.mp4')
  try {
    const binary=require('ffmpeg-static').replace(/app\.asar([/\\])/,'app.asar.unpacked$1')
    await exec(binary,['-nostdin','-loglevel','error','-i',source,'-ss',String(range.start),'-t',String(range.end-range.start),'-c:v','libx264','-vf','pad=ceil(iw/2)*2:ceil(ih/2)*2','-pix_fmt','yuv420p','-c:a','aac','-movflags','+faststart',temp],{windowsHide:true})
    await fs.rename(temp,target)
  } finally { await fs.rm(temp,{force:true}) }
}
module.exports={defaults,registerShortcuts,pruneMedia,copySession,pasteSession,exportVideo,markdown,expire}
