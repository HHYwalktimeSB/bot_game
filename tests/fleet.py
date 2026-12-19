"""python tests/fleet.py GODOT label frames 0 25 50 ... [--gpu] [--base]"""
import subprocess,sys,psutil,json,pathlib,time
exe,label,frames,*options=sys.argv[1:]
exe=exe.replace('_console.exe','.exe')
gpu='--gpu' in options
mode='base' if '--base' in options else 'heavy'
pathlib.Path('build').mkdir(exist_ok=True)
for n in filter(str.isdigit,options):
    args=[exe,'--path','.', '--fixed-fps','60','--log-file','build/fleet.log','--disable-vsync','--resolution','1600x900']
    if not gpu: args+=['--headless']
    args+=['tests/fleet.tscn','--',n,mode,frames]
    with open('build/fleet_stdout.log','w') as log:
        info=subprocess.STARTUPINFO()
        info.dwFlags |= subprocess.STARTF_USESHOWWINDOW
        info.wShowWindow = 0
        proc=subprocess.Popen(args,startupinfo=info,stdout=log,stderr=subprocess.STDOUT,creationflags=subprocess.CREATE_NO_WINDOW)
        ps=psutil.Process(proc.pid)
        peak=private=0
        start=time.time()
        while proc.poll() is None:
            try:
                mem=ps.memory_info()
                peak=max(peak,mem.peak_wset)
                private=max(private,mem.private)
            except psutil.NoSuchProcess: break
            if time.time()-start>240 or private>6000*2**20:
                proc.kill()
                raise RuntimeError('time or memory limit')
            time.sleep(.025)
    lines=pathlib.Path('build/fleet_stdout.log').read_text(errors='replace').splitlines()
    if any('ERROR:' in x for x in lines) or not any(x.startswith('RESULT ') for x in lines):
        raise RuntimeError(lines[:10])
    row=json.loads(next(x[7:] for x in lines if x.startswith('RESULT ')))
    row.update(rss=round(peak/2**20),private=round(private/2**20),gpu=gpu,warm_ms=float(next(x[5:] for x in lines if x.startswith('WARM '))),device=next(x for x in lines if x.startswith('DEVICE ')))
    with open('build/'+label+'.jsonl','a') as out: print(json.dumps(row),file=out)
    print(n,*[round(row[k],2) for k in ['mean','p95','p99','rss','moving_pct','turns']],flush=True)

