const canvas=document.querySelector('canvas'),ctx=canvas.getContext('2d')
function size(){canvas.width=innerWidth;canvas.height=innerHeight;ctx.strokeStyle='#ff602b';ctx.lineWidth=4;ctx.lineCap='round'}
size();window.onresize=size
let points
canvas.onpointerdown=e=>{canvas.setPointerCapture(e.pointerId);points=[[e.clientX/innerWidth,e.clientY/innerHeight]];ctx.beginPath();ctx.moveTo(e.clientX,e.clientY)}
canvas.onpointermove=e=>{if(points&&points.length<16000){points.push([e.clientX/innerWidth,e.clientY/innerHeight]);ctx.lineTo(e.clientX,e.clientY);ctx.stroke()}}
canvas.onpointerup=()=>{if(points)window.aux.send('ink',points);points=null}
window.onkeydown=e=>{if(e.key==='Escape')window.aux.send('ink',[])}
