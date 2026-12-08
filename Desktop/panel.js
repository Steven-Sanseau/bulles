const began=Date.now()
setInterval(()=>{const t=Math.floor((Date.now()-began)/1000);document.querySelector('time').textContent=Math.floor(t/60)+':'+String(t%60).padStart(2,'0')},500)
for(const b of document.querySelectorAll('button'))b.onclick=()=>window.aux.send(b.id)

window.aux.onLive(text=>{document.getElementById('live').textContent=text})
