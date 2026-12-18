"""Bake the original offline synth recipes from GRAIN revision 13 using headless Chrome."""
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import subprocess, tempfile, sys, os, time
src = Path(sys.argv[1]).read_text().splitlines()
def lines(a,b):
    return '\n'.join(src[a-1:b])
recipes = '\n'.join([lines(277,277), lines(318,372), lines(481,519), lines(530,530)])
page = """<script>(async()=>{
const NSTEP=16, rand=mb32(1729);
""" + recipes.replace('Math.random()', 'rand()') + """
await renderKit();
const bank=[];
for(const s of Object.values(SYNTHS)) bank.push(await s.fn());
for(const k of KIT.slice(0,15))bank.push(kitBufs[k[0]]);
for(const [i,b] of bank.entries()){
 const pcm=new Int16Array(b.length*2);
 for(let c=0;c<2;c++){
  const a=b.getChannelData(c%b.numberOfChannels);
  for(let j=0;j<b.length;j++)pcm[2*j+c]=Math.round(a[j]*32767);
 }
 await fetch('/'+i,{method:'POST',body:pcm});
}
})().catch(e=>fetch('/error',{method:'POST',body:String(e)}))</script>"""
seen=set()
class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.end_headers()
        self.wfile.write(page.encode() if self.path=='/' else b'')
    def do_POST(self):
        data=self.rfile.read(int(self.headers['Content-Length']))
        if self.path=='/error':sys.exit(data.decode())
        i=int(self.path[1:])
        assert 0<=i<21 and len(data)%4==0 and any(data)
        Path(f'src/assets/{i}.pcm').write_bytes(data)
        seen.add(i)
        self.send_response(204)
        self.end_headers()
with HTTPServer(('127.0.0.1',0),Handler) as http, tempfile.TemporaryDirectory() as profile:
    chrome=os.getenv('CHROME','/Applications/Google Chrome.app/Contents/MacOS/Google Chrome')
    proc=subprocess.Popen([chrome,'--headless','--disable-background-networking','--no-first-run','--user-data-dir='+profile,f'http://127.0.0.1:{http.server_port}/'])
    try:
        http.timeout=1
        end=time.time()+30
        while len(seen)<21 and time.time()<end:http.handle_request()
        assert len(seen)==21
    finally:
        proc.terminate()
        proc.wait()
