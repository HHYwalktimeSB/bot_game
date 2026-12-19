"""Summarize M3.17 Godot logs. Run from the project root after both builds finish."""
from pathlib import Path
from statistics import mean
from hashlib import sha256
import json, re, sys

root = Path('build')
out = Path('docs')
keys = 'total vm vm_batch vm_owner_wait vm_start_max controller drive grouping grid search search_bulk search_local search_batch response solver index tools snapshot geometry production_trim native contacts passes largest islands visits wall_tests body_tests time_advances'.split()
stages = 'vm drive grouping grid search response index tools snapshot geometry production_trim'.split()
counts = 'contacts passes largest islands visits wall_tests body_tests time_advances'.split()
report = dict(units='microseconds except counts', workers=8, seed=42,
              slowColumns=['tick']+keys, runs={}, digests={})
files = ['bin/bot_physics.dll','build/m317-reference/bin/bot_physics.dll','bin/drive.wasm']
report['sha256'] = {f:sha256(Path(f).read_bytes()).hexdigest() for f in files}
refs={}
def verify(name, values):
    assert refs.setdefault(name, values)==values, name

for log in sorted(root.glob('m317-*.log')):
    match=re.fullmatch(r'm317-(old|new|compat|repeat-old|repeat-new)-(\d+)-(\w+)',log.stem)
    if not match: continue
    v,n,kind=match.groups()
    case=n+'-'+kind
    label=v+'-'+case
    records=[json.loads(line) for line in log.read_text(encoding='utf-8-sig').splitlines() if line.startswith('{') and line.endswith('}')]
    if not records or 'ok' not in records[-1]:
        print(label,'in progress')
        continue
    d=records.pop()
    assert d['ok'] and d['motor_active']==int(n) and d['vm']['workers']==8 and d['vm']['native_instructions']
    assert d['mine']==(kind!='spread') and d['mixed']==(kind=='mixed') and d['obstacles']==(kind=='obstacles')
    assert d['seed']==42 and d['grid316']==(v=='compat') and d['tick']==d['samples']==(10800 if kind=='long' else 240)
    assert len(records)*240==d['tick']
    p=d['profile']
    verify(case,[d['vm']]+[p[x][0] for x in counts])
    result={k:d[k] for k in ('tick','vm','median_us','p95_us','p99_us','max_us','over_60hz')}
    result['mean']={k:p[k][0] for k in keys}
    result['windows']=[]
    for i,r in enumerate(records):
        assert r['active']==int(n) and r['start']==240*i+1 and r['end']==240*(i+1)
        z=r['profile']
        verify((case,i),[z[x][0] for x in counts])
        result['windows'].append(dict(end=r['end'],p95=z['total'][1],**{k:z[k][0] for k in ('contacts','largest','solver','vm','drive','grouping','index')}))
    slow=[json.loads(line) for line in log.with_suffix('.jsonl').read_text().splitlines()]
    assert len(slow)==d['over_60hz']==len(set(x['slow_tick'] for x in slow))
    assert all(1<=x['slow_tick']<=d['tick'] and x['total']>=16667 for x in slow)
    result['slow']=[[x['slow_tick']]+[round(x[k],3) for k in keys] for x in slow]
    if slow:
        assert max(x['total'] for x in slow)==d['max_us']
        result['slowMean']={k:round(mean(x[k] for x in slow),2) for k in keys}
        result['largestExcess']={}
        for x in slow:
            key=max(stages,key=lambda k:x[k]-p[k][0])
            result['largestExcess'][key]=result['largestExcess'].get(key,0)+1
    report['runs'][label]=result
    print(label,*(p[k][0] for k in ['drive','grouping','index','solver','total']),d['p95_us'],len(slow),result.get('largestExcess',''))

for file in sorted(root.glob('m317-*.digest')):
    line=file.read_text(encoding='utf-8-sig').splitlines()
    if not line: continue
    m=re.fullmatch(r'contacts=(\d+) sha256=([0-9a-f]{64})',line[-1])
    if not m: continue
    v,case=file.stem[5:].split('-',1)
    verify(('digest',case),m.groups())
    entry=report['digests'].setdefault(case,dict(contacts=int(m[1]),sha256=m[2],versions=[]))
    entry['versions'].append(v)
    if case.endswith('mixed'):
        capped=int(next(s.split('=')[1] for s in line if s.startswith('capped_steps=')))
        verify(('capped',case),capped)
        entry['cappedSteps']=capped
if '--save' in sys.argv:
    assert len(report['digests'])==8 and len(report['runs'])==37
    for case,d in report['digests'].items():
        assert {'old','new'}<=set(d['versions'])
        assert all(v+'-'+case in report['runs'] for v in ('old','new'))
    assert 'compat' in report['digests']['4096-mine']['versions']
    assert all(v+'-'+n+'-long' in report['runs'] for v in ('old','new') for n in ('3072','4096'))
    (out/'scale317.json').write_text(json.dumps(report,separators=(',',':'))+'\n')

