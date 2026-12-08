const {execFile}=require('node:child_process')
const {promisify}=require('node:util')
const run=promisify(execFile)
const opts={timeout:2500,windowsHide:true,maxBuffer:16384}
async function describePoint(point){
  try{
    let result
    if(process.platform==='win32'){
      const {screen}=require('electron')
      const {x,y}=screen.dipToScreenPoint(point)
      const script=`Add-Type -AssemblyName UIAutomationClient,WindowsBase
[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
$e=[System.Windows.Automation.AutomationElement]::FromPoint([Windows.Point]::new(${x},${y}))
if ($null -ne $e -and !$e.Current.IsPassword) { $e.Current.Name }`
      result=await run('powershell.exe',['-NoProfile','-NonInteractive','-Command',script],opts)
    }else if(process.platform==='linux'){
      const script=`import sys
from gi.repository import Atspi
x,y=map(int,sys.argv[1:])
for app in Atspi.get_desktop(0):
 for window in app:
  component=window.get_component_iface()
  if not component or not component.contains(x,y,Atspi.CoordType.SCREEN): continue
  node=window
  for i in range(24):
   c=node.get_component_iface()
   child=c.get_accessible_at_point(x,y,Atspi.CoordType.SCREEN) if c else None
   if not child or child==node: break
   node=child
  if node.get_role()!=Atspi.Role.PASSWORD_TEXT: print(node.get_name() or '')
  sys.exit(0)`
      result=await run('/usr/bin/python3',['-c',script,String(point.x),String(point.y)],opts)
    }
    return result?.stdout.trim().slice(0,240)||''
  }catch{return ''}
}
async function pasteClipboard(){
  if(process.platform==='win32'){
    await run('powershell.exe',['-NoProfile','-NonInteractive','-Command',"(New-Object -ComObject WScript.Shell).SendKeys('^v')"],opts)
  }else if(process.platform==='linux'){
    try{
      if(process.env.XDG_SESSION_TYPE==='wayland')await run('wtype',['-M','ctrl','-k','v','-m','ctrl'],opts)
      else await run('xdotool',['key','--clearmodifiers','ctrl+v'],opts)
    }catch{throw Error('Session copiée. Appuyez sur Ctrl+V pour la coller dans votre application.')}
  }
}
module.exports={describePoint,pasteClipboard}
