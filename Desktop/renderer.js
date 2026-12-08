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
    const row=element('button','')
    const date=new Date(item.startedAt);row.append(element('span',date.toLocaleTimeString()),element('span',date.toLocaleDateString()),element('span',item.annotations.length))
    if(item.id===selected)row.className='active'
    row.onclick=()=>{if(!recording){selected=item.id;refresh().catch(e=>tell(e.message))}}
    return row
  }))
  if(recording || starting)return
  const item=items.find(s=>s.id===selected)
  $('document').replaceChildren();$('actions').hidden=$('videoActions').hidden=!item
  $('title').textContent=item?'Session':'Votre première spécification'
  $('stamp').textContent=item?new Date(item.startedAt).toLocaleString():''
  const player=$('player')
  player.hidden=!item
  if(!item){player.removeAttribute('src');player.load();$('document').append(element('p','Enregistrez l’écran, expliquez la modification et entourez la zone concernée.'));return}
  const url=asset(item.id,item.video || 'ecran.webm')
  if(player.getAttribute('src')!==url)player.src=url
  drawTimeline(item)
  $('document').append(element('h3','Transcription'))
  for(const n of item.annotations){
    const card=element('article',''),seek=element('button','Note '+n.index+' · '+(n.timeMs/1000).toFixed(1)+' s')
    seek.onclick=()=>{player.currentTime=n.timeMs/1000}
    card.append(seek);if(n.element)card.append(element('strong',n.element))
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

const micConstraint=id=>!id||id==='default'?true:{deviceId:{exact:id}}
function micError(e){
  return e.name==='NotAllowedError'?'Accès au microphone refusé.':'Aucun microphone disponible.'
}
async function connectMic(r){
  const revision=++r.route
  let mic
  try{
    const id=(await api.prefs()).microphone
    try{mic=await navigator.mediaDevices.getUserMedia({audio:micConstraint(id)})}
    catch(e){if(id==='default'||e.name==='NotAllowedError')throw e;mic=await navigator.mediaDevices.getUserMedia({audio:true})}
  }catch(e){
    if(r.closed||revision!==r.route)return
    if(!r.mic?.active)$('micStatus').textContent=micError(e)+' La capture d’écran continue sans voix.'
    if(e.name!=='NotAllowedError')recoverMic(r,3000)
    return
  }
  if(r.closed || revision!==r.route){mic.getTracks().forEach(t=>t.stop());return}
  const input=r.context.createMediaStreamSource(mic)
  input.connect(r.mix)
  r.source?.disconnect();r.mic?.getTracks().forEach(t=>t.stop())
  r.mic=mic;r.source=input;r.lastSignal=performance.now()
  $('micStatus').textContent=''
  mic.getAudioTracks()[0].onended=()=>{if(r.mic===mic)recoverMic(r)}
}
function recoverMic(r,delay=350){
  if(r.closed)return
  clearTimeout(r.timer);r.timer=setTimeout(()=>connectMic(r).catch(e=>tell(e.message)),delay)
}
function dispose(r) {
  r.closed=true;clearInterval(r.meter);clearTimeout(r.timer);navigator.mediaDevices.ondevicechange=null
  for (const s of [r.screen,r.mic,r.output?.stream]) s?.getTracks().forEach(t=>t.stop())
  if(r.context)r.context.close().catch(()=>{})
}
async function start(){
  if(starting || recording)return
  starting=true;$('record').disabled=true
  const r={route:0,closed:false,writes:Promise.resolve(),notes:0}
  try {
    try{r.screen=await navigator.mediaDevices.getDisplayMedia({video:true,audio:false})}catch{throw Error('Partage d’écran annulé ou indisponible. Vérifiez que Windows ou Linux dispose d’un écran accessible.')}
    r.context=new AudioContext({sampleRate:16000,sinkId:{type:'none'}})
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
      if(event.data.some(v=>Math.abs(v)>64)){r.hasSignal=true;r.lastSignal=performance.now();$('micStatus').textContent=''}
      r.writes=r.writes.then(()=>api.pcm(event.data.buffer))
    }
    r.recorder.ondataavailable=event=>{if(event.data.size)r.writes=r.writes.then(async()=>api.video(await event.data.arrayBuffer()))}
    r.recorder.onerror=event=>{tell(event.error.message);stop().catch(e=>tell(e.message))}
    r.started=performance.now();r.recorder.start(500);recording=r
    r.meter=setInterval(()=>{if(r.mic?.active && performance.now()-r.lastSignal>3000)$('micStatus').textContent='Aucun signal du microphone. La capture d’écran continue.'},500)
    navigator.mediaDevices.ondevicechange=()=>recoverMic(r)
    r.screen.getVideoTracks()[0].onended=()=>stop().catch(e=>tell(e.message))
    await r.context.resume()
    const player=$('player');player.removeAttribute('src');player.muted=true;player.controls=false;player.srcObject=r.screen;player.hidden=false;await player.play()
    $('document').replaceChildren();$('toolbar').hidden=false;$('videoActions').hidden=$('actions').hidden=true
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
    selected=await api.end(duration,Boolean(r.hasSignal))
  } finally {
    dispose(r);recording=null;$('micStatus').textContent='';tell('')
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
async function inkNote(){
  const r=recording,v=$('player');if(!r||r.inking||r.stopping)return
  r.inking=true
  try{
    const frame=document.createElement('canvas');frame.width=v.videoWidth;frame.height=v.videoHeight
    frame.getContext('2d').drawImage(v,0,0)
    const time=performance.now()-r.started,points=await api.ink()
    if(!points?.length||recording!==r||r.stopping)return
    const ctx=frame.getContext('2d');ctx.strokeStyle='#ff602b';ctx.lineWidth=4;ctx.lineCap='round';ctx.lineJoin='round';ctx.beginPath()
    const px=points.map(([x,y])=>[x*frame.width,y*frame.height])
    if(px.length===1)ctx.arc(...px[0],18,0,Math.PI*2)
    else{ctx.moveTo(...px[0]);for(const point of px.slice(1))ctx.lineTo(...point)}
    ctx.stroke()
    const zoom=(await api.prefs()).zoom
    const xs=px.map(p=>p[0]),ys=px.map(p=>p[1]),minX=Math.min(...xs),maxX=Math.max(...xs),minY=Math.min(...ys),maxY=Math.max(...ys)
    const w=Math.min(frame.width,Math.max(frame.width/zoom,maxX-minX+80)),h=Math.min(frame.height,Math.max(frame.height/zoom,maxY-minY+80))
    const crop=document.createElement('canvas');crop.width=w;crop.height=h
    crop.getContext('2d').drawImage(frame,-Math.min(frame.width-w,Math.max(0,(minX+maxX-w)/2)),-Math.min(frame.height-h,Math.max(0,(minY+maxY-h)/2)))
    const blob=await new Promise(resolve=>crop.toBlob(resolve,'image/png'))
    await api.note(time,await blob.arrayBuffer(),{x:(minX+maxX)/(2*frame.width),y:(minY+maxY)/(2*frame.height)});tell('Note '+(++r.notes)+' enregistrée.')
  }finally{r.inking=false}
}
$('annotate').onclick=run(inkNote)
$('record').onclick=run(()=>recording?stop():start())
$('clean').onclick=run(()=>api.clean())
$('folder').onclick=run(()=>api.folder(selected))
const currentItem=()=>items.find(item=>item.id===selected)
$('copy').onclick=run(async()=>{await api.copy(selected);tell('Session copiée.')})
$('trash').onclick=run(()=>api.trash(selected))
$('exportVideo').onclick=run(()=>api.export(selected,{start:0,end:currentItem().durationMs/1000}))
$('trim').onclick=()=>{$('from').value=0;$('to').value=currentItem().durationMs/1000;$('trimError').textContent='';$('trimDialog').showModal()}
$('cancelTrim').onclick=()=>$('trimDialog').close()
$('trimDialog').querySelector('form').onsubmit=async e=>{e.preventDefault();try{await api.export(selected,{start:Number($('from').value),end:Number($('to').value)});$('trimDialog').close()}catch(err){$('trimError').textContent=err.message}}
api.onCommand(run(async name=>{
  if(name==='record')return recording?stop():start()
  if(name==='annotate' && recording)return inkNote()
  if(name==='copy' && selected)return api.copy(selected)
}))
api.onRefresh(()=>refresh().catch(e=>tell(e.message)));api.onNotice(tell)
window.testCapture=async()=>{
  const devices=navigator.mediaDevices,original=devices.getUserMedia.bind(devices)
  const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms))
  try{
    devices.getUserMedia=async()=>{throw new DOMException('Requested device not found','NotFoundError')}
    await start();await pause(1800);await annotate();await stop()
    if(!(await api.history())[0].transcriptionError?.includes('Aucune voix'))throw Error('Session silencieuse perdue')
    devices.getUserMedia=async constraints=>{
      const muted=await original(constraints);muted.getAudioTracks()[0].enabled=false;return muted
    }
    await start();await pause(3900)
    if(recording.hasSignal||!$('micStatus').textContent.includes('Aucun signal'))throw Error('Entrée silencieuse non signalée')
    devices.getUserMedia=original;devices.dispatchEvent(new Event('devicechange'))
    for(let i=0;i<50&&!recording.hasSignal;i++)await pause(100)
    if(!recording.hasSignal)throw Error('Signal non récupéré')
    await pause(1600);await annotate();await stop()
    const item=(await api.history())[0];await api.export(item.id,{start:0,end:1})
    await $('settings').onclick()
    for(const b of $('tabs').children){b.click();if(!document.querySelector('section[data-tab]:not([hidden])'))throw Error('Onglet vide')}
    $('days').value='7';$('zoom').value='3.5'
    const form=$('preferences').querySelector('form')
    await form.onsubmit({preventDefault(){}})
    if($('preferences').open|| (await api.prefs()).days!==7 || (await api.prefs()).zoom!==3.5)throw Error('Préférences non enregistrées : '+$('settingsError').textContent)
  }finally{devices.getUserMedia=original}
}
refresh().catch(e=>tell(e.message))

function drawTimeline(item){
  const canvas=$('timeline'),ctx=canvas.getContext('2d')
  const width=Math.max(240,canvas.clientWidth),height=46
  canvas.width=width;canvas.height=height
  const peaks=item.peaks||[]
  ctx.fillStyle='#55554e'
  for(let x=0;x<width;x+=3){
    const sample=peaks[Math.floor(x/width*peaks.length)]||0
    const h=2+30*Math.sqrt(sample/255)
    ctx.fillRect(x,(height-h)/2,2,h)
  }
  ctx.fillStyle='#ef682e'
  for(const n of item.annotations){
    const x=n.timeMs/Math.max(1,item.durationMs)*width
    ctx.fillRect(x,4,2,height-8);ctx.fillText(String(n.index),x+3,11)
  }
  const play=$('player').currentTime*1000/item.durationMs*width
  if(Number.isFinite(play)){ctx.fillStyle='#202020';ctx.fillRect(play,0,2,height)}
}
$('timeline').onclick=e=>{
  const item=currentItem();if(!item)return
  const b=e.currentTarget.getBoundingClientRect()
  $('player').currentTime=(e.clientX-b.left)/b.width*item.durationMs/1000
}
$('player').ontimeupdate=()=>{if(!recording&&currentItem())drawTimeline(currentItem())}
window.addEventListener('keydown',e=>{
  if(recording||document.querySelector('dialog[open]')||!currentItem()||e.target.closest('input,select,textarea,button'))return
  const v=$('player')
  if(e.code==='Space'){e.preventDefault();v.paused?v.play().catch(err=>tell(err.message)):v.pause()}
  if(e.altKey&&['ArrowLeft','ArrowRight'].includes(e.key)){
    e.preventDefault();const times=currentItem().annotations.map(n=>n.timeMs/1000)
    v.currentTime=e.key==='ArrowRight'?(times.find(t=>t>v.currentTime+.05)??currentItem().durationMs/1000):([...times].reverse().find(t=>t<v.currentTime-.05)??0)
  }
})
