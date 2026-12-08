const $=id=>document.getElementById(id)
const api=window.bulles
let recording,selected,items=[],starting=false
const tell=message=>{$('status').textContent=message}
const run=fn=>async (...args)=>{try{return await fn(...args)}catch(e){tell(e.message)}}
function element(tag,text){const node=document.createElement(tag);node.textContent=text;return node}
function asset(id,name){return 'bulles-media://local/'+encodeURIComponent(id)+'/'+encodeURIComponent(name)}
async function refresh() {
  items=await api.history()
  if (!items.some(i=>i.id===selected)) selected=items[0]?.id
  $('history').replaceChildren(...items.map(item=>{
    const row=element('button',new Date(item.startedAt).toLocaleString())
    if(item.id===selected)row.className='active'
    row.onclick=()=>{if(!recording){selected=item.id;refresh().catch(e=>tell(e.message))}}
    return row
  }))
  if(recording || starting)return
  const item=items.find(s=>s.id===selected)
  $('document').replaceChildren();$('folder').hidden=!item
  $('title').textContent=item?'Session':'Votre première session'
  $('stamp').textContent=item?new Date(item.startedAt).toLocaleString():''
  const player=$('player')
  player.hidden=!item
  if(!item){player.removeAttribute('src');player.load();return}
  const url=asset(item.id,item.video || 'ecran.webm')
  if(player.getAttribute('src')!==url)player.src=url
  $('document').append(element('h3','Transcription'))
  for(const n of item.annotations){
    const card=element('article',''),seek=element('button','Note '+n.index+' · '+(n.timeMs/1000).toFixed(1)+' s')
    seek.onclick=()=>{player.currentTime=n.timeMs/1000}
    card.append(seek)
    if(n.screenshot){const img=element('img','');img.src=asset(item.id,n.screenshot);img.alt='Annotation '+n.index;card.append(img)}
    card.append(element('p',n.text));$('document').append(card)
  }
  if(item.rest)$('document').append(element('p',item.rest))
  if(item.transcriptionError || (!item.rest && !item.annotations.some(n=>n.text))){
    const retry=element('button','Transcrire la session')
    retry.onclick=run(async()=>{retry.disabled=true;await api.retry(item.id);await refresh()})
    $('document').append(element('p',item.transcriptionError || 'Transcription en attente.'),retry)
  }
}

async function connectMic(r){
  const revision=++r.route
  const mic=await navigator.mediaDevices.getUserMedia({audio:{deviceId:'default'},video:false})
  if(r.closed || revision!==r.route){mic.getTracks().forEach(t=>t.stop());return}
  const input=r.context.createMediaStreamSource(mic)
  input.connect(r.mix)
  r.source?.disconnect();r.mic?.getTracks().forEach(t=>t.stop())
  r.mic=mic;r.source=input
  mic.getAudioTracks()[0].onended=()=>recoverMic(r)
}
function recoverMic(r){
  if(r.closed)return
  clearTimeout(r.timer)
  r.timer=setTimeout(()=>connectMic(r).catch(()=>{tell('Micro indisponible. Reconnexion en cours…');recoverMic(r)}),350)
}
function dispose(r) {
  r.closed=true;clearTimeout(r.timer);navigator.mediaDevices.ondevicechange=null
  for (const s of [r.screen,r.mic,r.output?.stream]) s?.getTracks().forEach(t=>t.stop())
  if(r.context)r.context.close().catch(()=>{})
}
async function start(){
  if(starting || recording)return
  starting=true;$('record').disabled=true
  const r={route:0,closed:false,writes:Promise.resolve(),notes:0}
  try {
    r.screen=await navigator.mediaDevices.getDisplayMedia({video:true,audio:false})
    r.context=new AudioContext({sampleRate:16000})
    r.mix=r.context.createGain();r.output=r.context.createMediaStreamDestination();r.mix.connect(r.output)
    await connectMic(r)
    await r.context.audioWorklet.addModule('pcm.js')
    r.work=new AudioWorkletNode(r.context,'pcm',{channelCount:1,channelCountMode:'explicit'})
    r.mix.connect(r.work)
    r.work.connect(r.context.destination) // The worklet outputs silence.
    const stream=new MediaStream([r.screen.getVideoTracks()[0],r.output.stream.getAudioTracks()[0]])
    r.recorder=new MediaRecorder(stream,{mimeType:'video/webm;codecs=vp8,opus'})
    r.id=await api.begin()
    r.work.port.onmessage=event=>{
      if(event.data===null){r.flushed?.();return}
      r.writes=r.writes.then(()=>api.pcm(event.data.buffer))
    }
    r.recorder.ondataavailable=event=>{if(event.data.size)r.writes=r.writes.then(async()=>api.video(await event.data.arrayBuffer()))}
    r.recorder.onerror=event=>{tell(event.error.message);stop().catch(e=>tell(e.message))}
    r.started=performance.now();r.recorder.start(500);recording=r
    navigator.mediaDevices.ondevicechange=()=>recoverMic(r)
    r.screen.getVideoTracks()[0].onended=()=>stop().catch(e=>tell(e.message))
    await r.context.resume()
    const player=$('player');player.removeAttribute('src');player.muted=true;player.controls=false;player.srcObject=r.screen;player.hidden=false;await player.play()
    $('document').replaceChildren();$('toolbar').hidden=false;$('folder').hidden=true
    $('title').textContent='Capture en cours';$('stamp').textContent='';$('record').textContent='Arrêter';tell('')
  } catch(error){
    dispose(r);recording=null
    if(r.id)await api.end(performance.now()-(r.started||performance.now()))
    throw error
  } finally {starting=false;$('record').disabled=false}
}
async function stop(){
  const r=recording
  if(!r || r.stopping)return
  r.stopping=true;$('record').disabled=true
  const duration=performance.now()-r.started
  try {
    const stopped=new Promise(resolve=>{r.recorder.onstop=resolve})
    if(r.recorder.state!=='inactive'){r.recorder.stop();await stopped}
    r.mix.disconnect(r.work)
    const flushed=new Promise(resolve=>{r.flushed=resolve})
    r.work.port.postMessage('flush');await flushed;await r.writes
    selected=await api.end(duration)
  } finally {
    dispose(r);recording=null
    const player=$('player');player.srcObject=null;player.controls=true;player.muted=false
    $('record').disabled=false;$('record').textContent='Nouvelle capture';$('toolbar').hidden=true
    await refresh()
  }
}
async function annotate(point){
  const r=recording,video=$('player')
  if(!r || r.stopping || !video.videoWidth)return
  const canvas=document.createElement('canvas');canvas.width=video.videoWidth;canvas.height=video.videoHeight
  const ctx=canvas.getContext('2d');ctx.drawImage(video,0,0)
  if(point){ctx.strokeStyle='#ff672c';ctx.lineWidth=5;ctx.beginPath();ctx.arc(point.x,point.y,25,0,2*Math.PI);ctx.stroke()}
  const time=performance.now()-r.started
  const blob=await new Promise(resolve=>canvas.toBlob(resolve,'image/png'))
  await api.note(time,await blob.arrayBuffer());tell('Note '+(++r.notes)+' enregistrée.')
}
$('player').onclick=run(async e=>{
  if(!recording)return
  const v=e.currentTarget,b=v.getBoundingClientRect(),scale=Math.min(b.width/v.videoWidth,b.height/v.videoHeight)
  const x=(e.clientX-b.left-(b.width-v.videoWidth*scale)/2)/scale, y=(e.clientY-b.top-(b.height-v.videoHeight*scale)/2)/scale
  if(x>=0 && x<v.videoWidth && y>=0 && y<v.videoHeight)await annotate({x,y})
})
$('annotate').onclick=run(()=>annotate())
$('record').onclick=run(()=>recording?stop():start())
$('clean').onclick=run(()=>api.clean())
$('folder').onclick=run(()=>api.folder(selected))
$('settings').onclick=run(async()=>{
  const prefs=await api.prefs()
  $('provider').replaceChildren(...Object.entries(prefs.providers).map(([id,name])=>new Option(name,id)))
  $('provider').value=prefs.provider;$('days').value=prefs.days;$('key').value='';$('settingsError').textContent='';$('preferences').showModal()
})
$('cancel').onclick=()=>$('preferences').close()
$('preferences').querySelector('form').onsubmit=async event=>{
  event.preventDefault()
  try{await api.settings({provider:$('provider').value,days:Number($('days').value),key:$('key').value});$('key').value='';$('preferences').close()}
  catch(e){$('settingsError').textContent=e.message}
}
api.onRefresh(()=>refresh().catch(e=>tell(e.message)));api.onNotice(tell)
window.testCapture=async()=>{
  await start();await new Promise(resolve=>setTimeout(resolve,1800));await annotate();await stop()
}
refresh().catch(e=>tell(e.message))
