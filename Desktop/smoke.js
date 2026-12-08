window.testCapture=async()=>{
  const devices=navigator.mediaDevices,original=devices.getUserMedia.bind(devices)
  const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms))
  await document.getElementById('wordmark').decode()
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
    await pause(1600);await inkNote();await stop()
    const item=(await api.history())[0];await api.export(item.id,{start:4.5,end:item.durationMs/1000})
    await $('settings').onclick()
    for(const b of $('tabs').children){b.click();if(!document.querySelector('section[data-tab]:not([hidden])'))throw Error('Onglet vide')}
    $('days').value='7';$('zoom').value='3.5'
    const form=$('preferences').querySelector('form')
    await form.onsubmit({preventDefault(){}})
    if($('preferences').open|| (await api.prefs()).days!==7 || (await api.prefs()).zoom!==3.5)throw Error('Préférences non enregistrées : '+$('settingsError').textContent)
  }finally{devices.getUserMedia=original}
}
window.testCapture()
