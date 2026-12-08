let prefs, testStream, testContext, meterTimer, micTestGeneration=0
const tabNames=['Transcription','Capture','Autorisations','Raccourcis']
const langs={fr:'Français',en:'English',es:'Español',de:'Deutsch',pt:'Português',zh:'中文',hi:'हिन्दी',ar:'العربية'}
function options(id,entries){$(id).replaceChildren(...Object.entries(entries).map(([key,name])=>new Option(name,key)))}
function showTab(tab){
  for(const s of document.querySelectorAll('[data-tab]'))s.hidden=s.dataset.tab!==tab
  for(const b of $('tabs').children)b.setAttribute('aria-selected',String(b.dataset.name===tab))
  if(tab!=='Autorisations')endTest()
}
for(const name of tabNames){
  const b=element('button',name);b.type='button';b.dataset.name=name;b.onclick=()=>showTab(name);$('tabs').append(b)
}
options('language',{auto:'Détection automatique',...langs})
options('locale',{system:'Langue du système',...langs})
options('zoom',Object.fromEntries([1,1.5,2,2.5,3,3.5,4].map(n=>[n,n+'×'])))
const periods={0:'Toujours garder',1:'24 heures',3:'3 jours',7:'7 jours',30:'30 jours'}
for(const id of ['days','audioDays','imageDays'])options(id,id==='audioDays'?{'-1':'Après transcription',...periods}:periods)
const shortcutNames={record:'Démarrer ou arrêter',annotate:'Stylo',panel:'Panneau flottant',copy:'Coller le dernier : texte puis images',purge:'Nettoyer les médias'}
for(const [id,label] of Object.entries(shortcutNames)){
  const row=element('label',label),input=document.createElement('input')
  input.id='shortcut-'+id;input.placeholder='Aucun';input.readOnly=true
  input.onkeydown=e=>{
    if(e.key==='Tab')return
    e.preventDefault()
    if(['Delete','Backspace'].includes(e.key)&&!e.ctrlKey&&!e.altKey&&!e.shiftKey){input.value='';return}
    if(['Meta','Alt','Control','Shift'].includes(e.key)||!(e.ctrlKey||e.metaKey||e.altKey))return
    input.value=[e.ctrlKey?'Ctrl':'',e.metaKey?'Super':'',e.altKey?'Alt':'',e.shiftKey?'Shift':'',e.code.startsWith('Key')?e.code.slice(3):e.key===' '?'Space':e.key].filter(Boolean).join('+')
  }
  const reset=element('button','Par défaut');reset.type='button';reset.onclick=()=>{input.value=prefs.defaults[id]}
  row.append(input,reset);$('shortcuts').append(row)
}
function providerFields(){
  const id=$('provider').value
  $('model').value=prefs.models[id]||'';$('model').placeholder=prefs.providers[id].model||'Modèle par défaut'
  $('key').value='';$('key').placeholder=prefs.hasKeys[id]?'Clé enregistrée':'Saisir la clé'
}
async function devices(value){
  const list=await navigator.mediaDevices.enumerateDevices()
  const entries={default:'Entrée par défaut du système'}
  for(const d of list.filter(d=>d.kind==='audioinput'&&d.deviceId&&d.deviceId!=='default'))entries[d.deviceId]=d.label||'Microphone '+Object.keys(entries).length
  if(value&&!entries[value])entries[value]='Microphone déconnecté'
  options('microphone',entries);$('microphone').value=value||'default'
}
function endTest(){
  micTestGeneration++;clearInterval(meterTimer);testStream?.getTracks().forEach(t=>t.stop());testStream=null
  testContext?.close().catch(()=>{});testContext=null;$('meter').value=0
}
$('testMic').onclick=async()=>{
  endTest();const generation=micTestGeneration
  try {
    const stream=await navigator.mediaDevices.getUserMedia({audio:micConstraint($('microphone').value)})
    if(generation!==micTestGeneration){stream.getTracks().forEach(t=>t.stop());return}
    testStream=stream;testContext=new AudioContext();const analyser=testContext.createAnalyser()
    testContext.createMediaStreamSource(stream).connect(analyser)
    const values=new Float32Array(analyser.fftSize)
    meterTimer=setInterval(()=>{analyser.getFloatTimeDomainData(values);const peak=values.reduce((n,v)=>Math.max(n,Math.abs(v)),0)
      $('meter').value=Math.min(1,peak*4);$('micTestStatus').textContent=peak>0.002?'Signal reçu.':'Aucun signal. Parlez dans le microphone.'},160)
    await devices($('microphone').value)
  }catch(e){if(generation===micTestGeneration){endTest();$('micTestStatus').textContent=micError(e)}}
}
$('microphone').onchange=endTest
$('screenTest').onclick=async()=>{try{const stream=await navigator.mediaDevices.getDisplayMedia({video:true});stream.getTracks().forEach(t=>t.stop());$('micTestStatus').textContent='Écran accessible.'}catch{$('micTestStatus').textContent='Partage d’écran annulé ou indisponible.'}}
$('micSettings').onclick=run(()=>api.micSettings())
$('preferences').onclose=endTest
$('settings').onclick=run(async()=>{
  prefs=await api.prefs()
  options('provider',Object.fromEntries(Object.entries(prefs.providers).map(([id,s])=>[id,s.name])))
  for(const id of ['provider','days','language','locale','zoom','audioDays','imageDays'])$(id).value=prefs[id]==='zh-Hans'?'zh':prefs[id]
  $('pasteImages').checked=prefs.pasteImages
  for(const id of Object.keys(shortcutNames))$('shortcut-'+id).value=prefs.shortcuts[id]||''
  providerFields();$('settingsError').textContent='';$('micTestStatus').textContent='';showTab('Transcription');$('preferences').showModal()
  await devices(prefs.microphone)
})
$('provider').onchange=providerFields
$('cancel').onclick=()=>$('preferences').close()
$('preferences').querySelector('form').onsubmit=async e=>{
  e.preventDefault()
  try{
    const values=Object.fromEntries(['provider','language','locale','microphone','model','key'].map(id=>[id,$(id).value]))
    for(const id of ['days','zoom','audioDays','imageDays'])values[id]=Number($(id).value)
    values.pasteImages=$('pasteImages').checked;values.shortcuts=Object.fromEntries(Object.keys(shortcutNames).map(id=>[id,$('shortcut-'+id).value]))
    await api.settings(values);$('key').value='';$('preferences').close()
    prefs=await api.prefs();localize(prefs);if(recording)recoverMic(recording)
  }catch(err){$('settingsError').textContent=err.message}
}
const originalText=new WeakMap()
let cachedLocale,translations
function localize(p){
  let lang=(p.locale==='system'?navigator.language:p.locale).split('-')[0]
  if(lang==='zh')lang='zh-Hans'
  if(cachedLocale!==lang){
    const rows=p.table.trimEnd().split('\n').map(line=>line.split('\t')),index=rows[0].indexOf(lang)
    translations=new Map(rows.map(row=>[row[0],row[index]||row[0]]));cachedLocale=lang
    document.documentElement.lang=index<0?'fr':lang;document.documentElement.dir=lang==='ar'?'rtl':'ltr'
  }
  const walk=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT)
  while(walk.nextNode()){
    const node=walk.currentNode,old=originalText.get(node)
    const fr=old&&old.last===node.data?old.fr:node.data.trim()
    if(translations.has(fr)){const translated=translations.get(fr);if(node.data!==translated)node.data=translated;originalText.set(node,{fr,last:translated})}
  }
}
api.prefs().then(p=>{prefs=p;$('wordmark').src='bulles-media://local/wordmark.png';localize(p)}).catch(e=>tell(e.message))

new MutationObserver(()=>{if(prefs)localize(prefs)}).observe(document.body,{subtree:true,childList:true})
