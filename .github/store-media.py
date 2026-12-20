from pathlib import Path
import concurrent.futures, hashlib, json, subprocess, tempfile, shutil
# Pexels https://www.pexels.com/license/ . Fetch for this ephemeral simulator only.
records = json.loads(Path('.github/store-media.json').read_text())
def stage(row):
    name, remote, expected = row
    out = Path('Resources') / name
    with tempfile.TemporaryDirectory() as work:
        src = Path(work)/name
        subprocess.run(['curl','--fail','--location','--silent','--show-error','--retry','2','--connect-timeout','12','--max-time','55','--max-filesize','12000000','-A','Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/145.0.0.0 Safari/537.36',remote,'-o',str(src)],check=True)
        digest = hashlib.sha256(src.read_bytes()).hexdigest()
        # The two encodings of 302899 decode to identical 1080 x 721 RGB pixels.
        variants = {'shore07.jpg': '70d4c6d792903113981bdc0065845ac3075074e8863f4b3dc5f706c12905f998'}
        if digest != expected and digest != variants.get(name):
            raise RuntimeError(f'Check media {name}: {digest} expected {expected}')
        if name == 'shore11.mp4':
            if shutil.which('ffmpeg'):
                subprocess.run(['ffmpeg','-v','error','-i',str(src),'-map','0:v:0','-c:v','copy','-an','-movflags','+faststart',str(out)],check=True)
            else:
                subprocess.run(['xcrun','swift','.github/video-only.swift',str(src),str(out.resolve())],check=True)
        else:
            shutil.copyfile(src,out)
        print('verified',name,digest,flush=True)
with concurrent.futures.ThreadPoolExecutor(4) as pool:
    list(pool.map(stage,records))
Path('build/media.json').write_text(json.dumps({r[0]:hashlib.sha256((Path('Resources')/r[0]).read_bytes()).hexdigest() for r in records},indent=2))
