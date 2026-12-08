const WebSocket=require('ws')
const {speechChunk}=require('./speech.cjs')
function assemblyStream(settings,offset,update){
  const url=new URL('wss://streaming.assemblyai.com/v3/ws')
  url.search=new URLSearchParams({speech_model:'assemblyai-stt-3-7-realtime',sample_rate:'16000',encoding:'pcm_s16le'})
  if(settings.language!=='auto')url.searchParams.set('language_codes',JSON.stringify([settings.language]))
  const ws=new WebSocket(url,{headers:{Authorization:settings.key},handshakeTimeout:6000})
  const turns=new Map(),backlog=[]
  let resolve,ending=false,closed=false
  const done=new Promise(r=>{resolve=r})
  const words=()=>[...turns.keys()].sort((a,b)=>a-b).flatMap(k=>turns.get(k))
  const close=value=>{if(closed)return;closed=true;backlog.length=0;resolve(value);ws.terminate()}
  const terminate=()=>ws.send(JSON.stringify({type:'Terminate'}))
  ws.on('error',()=>close(null));ws.on('close',()=>close(null))
  ws.on('open',()=>{for(const chunk of backlog)ws.send(chunk);backlog.length=0;if(ending)terminate()})
  ws.on('message',data=>{
    try{
      const event=JSON.parse(data)
      if(event.type==='Termination')return close(words())
      if(event.type==='Error')return close(null)
      if(event.type!=='Turn'||!Array.isArray(event.words))return
      turns.set(event.turn_order,event.words.map(w=>({text:w.text,start:w.start+offset,end:w.end+offset})))
      update(event.transcript||event.words.map(w=>w.text).join(' '))
    }catch{close(null)}
  })
  return {
    send(pcm){if(closed)return;if(ws.readyState===WebSocket.OPEN)ws.send(pcm);else if(backlog.length<80)backlog.push(pcm);else close(null)},
    async finish(){ending=true;if(!closed && ws.readyState===WebSocket.OPEN)terminate()
      const timer=setTimeout(()=>close(null),8000);try{return await done}finally{clearTimeout(timer)}}
  }
}
function fileStream(settings,offset,update){
  let pcm=[],size=0,queued=0,failed=false,sequence=Promise.resolve()
  const words=[]
  function flush(){
    if(!size||failed)return
    const chunk=Buffer.concat(pcm,size),start=offset
    offset+=size/32;pcm=[];size=0
    if(++queued>8){failed=true;return}
    sequence=sequence.then(async()=>{
      if(failed)return
      const result=await speechChunk(chunk,settings.provider,settings.key,settings.model,settings.language)
      if(result.text.trim()){words.push({text:result.text.trim(),start,end:start+chunk.length/32});update(result.text.trim())}
    }).catch(()=>{failed=true}).finally(()=>queued--)
  }
  return {
    send(data){if(failed)return;pcm.push(data);size+=data.length;if(size>=128000)flush()},
    async finish(){flush();await sequence;return failed?null:words}
  }
}
function liveStream(settings,offset,update){
  return settings.provider==='assemblyai'?assemblyStream(settings,offset,update):fileStream(settings,offset,update)
}
module.exports={liveStream}
