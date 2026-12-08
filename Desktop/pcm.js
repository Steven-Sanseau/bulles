class PCM extends AudioWorkletProcessor {
  constructor() { super(); this.pcm=new Int16Array(1600); this.used=0
    this.port.onmessage=()=>{ if(this.used) this.port.postMessage(this.pcm.slice(0,this.used)); this.used=0; this.port.postMessage(null) }
  }
  process(inputs) {
    const input=inputs[0][0]
    const length=input?.length || 128
    for(let i=0;i<length;i++){
      this.pcm[this.used++]=Math.round(Math.max(-1,Math.min(1,input?.[i]||0))*32767)
      if(this.used===this.pcm.length){this.port.postMessage(this.pcm);this.used=0}
    }
    return true
  }
}
registerProcessor('pcm',PCM)
