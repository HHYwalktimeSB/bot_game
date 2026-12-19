"""Summarize M3.19 Godot logs. Run from the project root after both builds finish."""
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
              slowColumns=['tick']+keys+['propagation'], runs={}, digests={})
files = ['bin/bot_physics.dll','build/m319-reference/bin/bot_physics.dll','bin/drive.wasm']
report['sha256'] = {f:sha256(Path(f).read_bytes()).hexdigest() for f in files}
refs={}
def verify(name, values):
    assert refs.setdefault(name, values)==values, name

for log in sorted(root.glob('m319-*.log')):
    match=re.fullmatch(r'm319-(old|new|compat|repeat-old|repeat-new)-(\d+)-(\w+)',log.stem)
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
    assert d['mine']==(kind!='spread') and d['mixed']==(kind in ('mixed','walls','long')) and d['obstacles']==(kind=='walls')
    assert d['seed']==42 and d.get('ccd318',False)==(v=='compat') and d['tick']==d['samples']==(10800 if kind=='long' else 240)
    assert len(records)*240==d['tick']
    p=d['profile']
    verify(('vm',case),d['vm'])
    key=case+'-fixed' if kind in ('mixed','walls','long') and v.endswith('new') else case
    verify(key,[p[x][0] for x in counts])
    result={k:d[k] for k in ('tick','vm','median_us','p95_us','p99_us','max_us','over_60hz')}
    extra='propagation projections propagated stopped capped discarded small_rescues free_islands coupled wall_projections transfers stopped_distance'.split()
    if 'budgets' in d: result['budgets']=d['budgets']
    result['mean']={k:p[k][0] for k in keys+extra if k in p}
    result['windows']=[]
    for i,r in enumerate(records):
        assert r['active']==int(n) and r['start']==240*i+1 and r['end']==240*(i+1)
        z=r['profile']
        verify((key,i),[z[x][0] for x in counts])
        result['windows'].append(dict(end=r['end'],p95=z['total'][1],**{k:z[k][0] for k in ('contacts','largest','solver','vm','drive','grouping','index','stopped','capped','propagation','total','search')}))
    slow=[json.loads(line) for line in log.with_suffix('.jsonl').read_text().splitlines()]
    assert len(slow)==d['over_60hz']==len(set(x['slow_tick'] for x in slow))
    assert all(1<=x['slow_tick']<=d['tick'] and x['total']>=16667 for x in slow)
    result['slow']=[[x['slow_tick']]+[round(x[k],3) for k in keys]+[x.get('propagation',0)] for x in slow]
    if slow:
        assert max(x['total'] for x in slow)==d['max_us']
        result['slowMean']={k:round(mean(x[k] for x in slow),2) for k in keys}
        result['largestExcess']={}
        for x in slow:
            key=max(stages+(['propagation'] if 'propagation' in p else []),key=lambda k:x[k]-p[k][0])
            result['largestExcess'][key]=result['largestExcess'].get(key,0)+1
    report['runs'][label]=result
    print(label,*(p[k][0] for k in ['drive','grouping','index','solver','total']),d['p95_us'],len(slow),result.get('largestExcess',''))

for file in sorted(root.glob('m319-*.digest')):
    line=file.read_text(encoding='utf-8-sig').splitlines()
    if not line: continue
    m=re.fullmatch(r'contacts=(\d+) sha256=([0-9a-f]{64})',line[-1])
    if not m: continue
    v,case=file.stem[5:].split('-',1)
    if case.endswith(('mixed','walls')) and v in ('new','again'): case='fixed-'+case
    verify(('digest',case),m.groups())
    entry=report['digests'].setdefault(case,dict(contacts=int(m[1]),sha256=m[2],versions=[]))
    entry['versions'].append(v)
    if case.endswith(('mixed','walls')):
        capped=int(next(s.split('=')[1] for s in line if s.startswith('capped_steps=')))
        verify(('capped',case),capped)
        entry['cappedSteps']=capped
report['audit']={}
fields='contacts repeated zero peak peak_a peak_b va vb va_after vb_after advanced penetration wall_penetration capped discarded stopped stopped_distance propagated projections coupled wall_projections transfers'.split()
report['auditColumns']=fields
for case in ('4096-mixed','6144-mixed','8192-mixed','6144-walls','8192-walls'):
    for v in (['audit'] if case.endswith('walls') else ['compat','audit']):
        file=root/f'contacts319-{v}-{case}.jsonl'
        if not file.exists(): continue
        a=[json.loads(line) for line in file.read_text().splitlines()]
        assert len(a)==240
        report['audit'][f'{v}-{case}']=[[d[k] for k in fields] for d in a]
        if '--save' in sys.argv:
            key=('fixed-' if v=='audit' else '')+case
            if key in report['digests']:
                assert sum(x['contacts'] for x in a)==report['digests'][key]['contacts']
                assert sum(x['capped']>0 for x in a)==report['digests'][key]['cappedSteps']
            print(v,case,*(sum(x[k] for x in a) for k in ['coupled','stopped','stopped_distance','advanced','capped']),max(max(x['penetration'],x['wall_penetration']) for x in a))
if '--save' in sys.argv:
    assert len(report['runs'])==40 and len(report['audit'])==8 and len(report['digests'])==10
    for case,d in report['digests'].items():
        if case.startswith('fixed-'): assert set(d['versions'])=={'new','again'}
        elif case.endswith('mixed'): assert set(d['versions'])=={'old','compat'}
        else: assert set(d['versions'])=={'old','new'}
    initial=root/'m319-first-8192-long.log'
    if initial.exists():
        d=json.loads(initial.read_text(encoding='utf-8-sig').splitlines()[-1])
        report['beforeSmallIslandFix']={k:d[k] for k in ('budgets','p95_us','p99_us','max_us','over_60hz')}
    (out/'scale319.json').write_text(json.dumps(report,separators=(',',':'))+'\n')
