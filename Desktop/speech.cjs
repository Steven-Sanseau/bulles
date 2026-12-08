const fs = require('node:fs/promises')

const services = {
  assemblyai: {name: 'AssemblyAI'},
  mistral: {name: 'Mistral', url: 'https://api.mistral.ai/v1/audio/transcriptions', model: 'voxtral-small-transcribe-3'},
  openai: {name: 'OpenAI', url: 'https://api.openai.com/v1/audio/transcriptions', model: 'gpt-transcribe'},
  grok: {name: 'Grok (xAI)', url: 'https://api.x.ai/v1/stt', model: 'grok-voice-transcribe-2.0'},
  elevenlabs: {name: 'ElevenLabs', url: 'https://api.elevenlabs.io/v1/speech-to-text', model: 'scribe_v3'},
  gradium: {name: 'Gradium', url: 'https://api.gradium.ai/api/speech/asr'}
}

function header(bytes) {
  const h = Buffer.alloc(44)
  h.write('RIFF'); h.writeUInt32LE(bytes + 36, 4); h.write('WAVEfmt ', 8)
  h.writeUInt32LE(16, 16); h.writeUInt16LE(1, 20); h.writeUInt16LE(1, 22)
  h.writeUInt32LE(16000, 24); h.writeUInt32LE(32000, 28); h.writeUInt16LE(2, 32)
  h.writeUInt16LE(16, 34); h.write('data', 36); h.writeUInt32LE(bytes, 40)
  return h
}

async function request(url, options) {
  const response = await fetch(url, {...options, redirect:'error', signal:AbortSignal.timeout(90000)})
  if (!response.ok) throw Error('Transcription refusée (HTTP ' + response.status + '). Vérifiez la clé et le quota.')
  return response
}

async function assembly(file, key, language, model) {
  const base = 'https://api.assemblyai.com/v2'
  const headers = {Authorization:key}
  const upload = await request(base + '/upload', {method:'POST',headers,body:await require('node:fs').openAsBlob(file)})
  const {upload_url} = await upload.json()
  const submit = await request(base + '/transcript', {method:'POST',headers:{...headers,'Content-Type':'application/json'},
    body:JSON.stringify({audio_url:upload_url,...(language && language!=='auto'?{language_code:language}:{language_detection:true}),...(model?{speech_models:[model]}:{})})})
  let job = await submit.json()
  const deadline = Date.now() + 600000
  while (['queued','processing'].includes(job.status) && Date.now() < deadline) {
    await new Promise(resolve => setTimeout(resolve, 1600))
    job = await (await request(base + '/transcript/' + encodeURIComponent(job.id), {headers})).json()
  }
  if (job.status !== 'completed') throw Error('AssemblyAI : ' + (job.error || job.status))
  return job.words || []
}

async function speechChunk(chunk,provider,key,model,language){
  const service=services[provider]
  const wav = new Blob([header(chunk.length),chunk],{type:'audio/wav'})
  let reply
  if (provider === 'gradium') {
    const response = await request(language && language!=='auto' ? service.url+'?'+new URLSearchParams({json_config:JSON.stringify({language})}) : service.url,{method:'POST',headers:{'x-api-key':key,'Content-Type':'audio/wav'},body:wav})
    const events = (await response.text()).trim().split('\n').filter(Boolean).map(line => JSON.parse(line))
    if (events.some(event => event.type === 'error')) throw Error('Gradium a interrompu la transcription.')
    reply = {text:events.filter(event => event.type === 'text').map(event => event.text).join(' ')}
  } else {
    const form = new FormData()
    form.append('file',wav,'audio.wav')
    form.append(provider === 'elevenlabs' ? 'model_id' : 'model',model || service.model)
    if(language && language!=='auto') form.append(provider==='elevenlabs'?'language_code':provider==='openai' && (model || service.model)==='gpt-transcribe'?'languages[]':'language',language)
    const headers = provider === 'elevenlabs' ? {'xi-api-key':key} : {Authorization:'Bearer ' + key}
    reply = await (await request(service.url,{method:'POST',headers,body:form})).json()
  }
  if (typeof reply.text !== 'string') throw Error('Réponse de transcription invalide.')
  return reply
}

async function transcribe(file, provider, key, model, language) {
  if (provider === 'assemblyai') return assembly(file,key,language,model)
  const handle = await fs.open(file,'r')
  const words = []
  try {
    const chunk = Buffer.alloc(4 * 32000)
    let position = 44
    while (true) {
      const {bytesRead} = await handle.read(chunk,0,chunk.length,position)
      if (!bytesRead) break
      const start = (position - 44) / 32
      const reply=await speechChunk(chunk.subarray(0,bytesRead),provider,key,model,language)
      if (reply.text.trim()) words.push({text:reply.text,start,end:start + bytesRead/32})
      position += bytesRead
    }
    return words
  } finally { await handle.close() }
}
module.exports = {services,header,transcribe,speechChunk}
