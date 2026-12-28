"""Compare verified 1.2/1.3 engines with deterministic workloads and Auto policy.
Usage: python3 Tests/benchmark_scheduler.py OLD_CLI NEW_CLI [--quick]
All data is generated in temporary storage. Timings are wall-clock medians.
"""
import hashlib,json,os,random,statistics,subprocess,sys,tempfile,time,zipfile
from pathlib import Path
old,new=map(lambda x:Path(x).resolve(),sys.argv[1:3])
N=3
def digest(p):
    h=hashlib.sha256()
    with open(p,'rb') as f:
        while b:=f.read(1024*1024):h.update(b)
    return h.hexdigest()
def verified(zip_path,expected):
    with zipfile.ZipFile(zip_path) as z:
        actual={}
        for info in z.infolist():
            if info.is_dir():continue
            h=hashlib.sha256()
            with z.open(info) as f:
                while b:=f.read(1024*1024):h.update(b)
            actual[info.filename]=h.hexdigest()
        assert actual==expected
    subprocess.run(['/usr/bin/unzip','-tq',str(zip_path)],check=True,stdout=subprocess.DEVNULL)
def launch(binary,files,output,mode=1,workers=0,pressure=None):
    e={**os.environ,'METRICS':'1'}
    if pressure is not None:e['PRESSURE']=str(pressure)
    t=time.perf_counter()
    p=subprocess.run([str(binary),str(workers),str(mode),str(output),*map(str,files)],env=e,capture_output=True,check=True)
    elapsed=time.perf_counter()-t
    metrics=json.loads(p.stderr) if binary==new else {}
    return elapsed,output.stat().st_size,metrics
with tempfile.TemporaryDirectory(prefix='squish-scheduler-') as scratch:
    d=Path(scratch);rng=random.Random(4345)
    small=d/'small.txt';small.write_text('data'*1024)
    tiny=d/'tiny';tiny.mkdir()
    for i in range(1200):(tiny/f'{i:05}.txt').write_bytes((b'x-note: '+str(i).encode()+b'\n')*10)
    small_batch=d/'small-batch';small_batch.mkdir()
    for i in range(1000):(small_batch/f'{i:05}.bin').write_bytes(rng.randbytes(8192)*2)
    mixed=d/'moderate.bin';random_file=d/'random.bin';low=d/'low.bin';batch=d/'batch';batch.mkdir()
    blocks=32 if '--quick' in sys.argv else 64
    with mixed.open('wb') as f:
        for i in range(blocks):f.write(b''.join(rng.randbytes(16384)+bytes([i])*8192+(b'RECORD'+rng.randbytes(10))*512 for _ in range(64)))
    with random_file.open('wb') as f:
        for _ in range(blocks):f.write(rng.randbytes(2*1024**2))
    with low.open('wb') as f:
        for i in range(blocks):f.write((b'\x11\x0f\x05\x09'+rng.randbytes(4))*262144)
    with mixed.open('rb') as f:
        for i in range(16):(batch/f'{i:02}.bin').write_bytes(f.read(blocks*2*1024**2//16))
    for label,files,mode in [('one small',[small],1),('1200 tiny',[tiny],1),('1000 x 16 KiB',[small_batch],1),('unknown moderate',[mixed],1),('random STORE',[random_file],1),('highly compressible balanced',[low],0),('16 independent files',[batch],1),('mixed',[small,random_file,batch,low],1)]:
        expected={}
        for f in files:
            if f.is_file():expected[f.name]=digest(f)
            else:
                for p in f.rglob('*'):
                    if p.is_file():expected[str(p.relative_to(f.parent))]=digest(p)
        vals={old:[],new:[]};sizes={};metrics={};archives={}
        for i in range(N):
            order=[old,new] if i%2==0 else [new,old]
            for binary in order:
                out=d/'bench.zip';elapsed,size,stat=launch(binary,files,out,mode)
                vals[binary].append(elapsed);sizes[binary]=size
                if stat:metrics[binary]=stat
                if i==0:
                    verified(out,expected);archives[binary]=digest(out)
                out.unlink()
        # The scheduler must preserve every byte of the ZIP representation (not just extraction).
        assert sizes[old]==sizes[new],(label,sizes)
        assert archives[old]==archives[new],(label,archives)
        if label=='1000 x 16 KiB':assert metrics[new]['peak_workers']>1,metrics[new]
        print(label, f'{statistics.median(vals[old]):.4f}',f'{statistics.median(vals[new]):.4f}',sizes[new],metrics[new],flush=True)
    expected={mixed.name:digest(mixed)}
    for cap,pressure,limit in [(0,0,8),(0,1,4),(0,2,1),(2,0,2),(4,1,2)]:
        out=d/'policy.zip';elapsed,size,m=launch(new,[mixed],out,workers=cap,pressure=pressure)
        verified(out,expected);out.unlink()
        assert m['peak_workers']<=limit and m['created_workers']<=limit
        budget=m['normal_budget_bytes']//2 if pressure==1 else 8*1024**2 if pressure==2 else m['normal_budget_bytes']
        assert m['peak_reserved_bytes']<=budget,(pressure,m)
        print('policy',cap,pressure,elapsed,m,flush=True)

    out=d/'transition.zip'
    r=subprocess.run([str(new),'0','1',str(out),str(mixed)],env={**os.environ,'PRESSURE_AFTER':str(8*1024**2),'METRICS':'1'},capture_output=True,check=True)
    m=json.loads(r.stderr);verified(out,expected)
    assert m['pressure_admissions'][0]>0 and m['pressure_admissions'][2]>0
    assert m['pressure_reserved'][2]<=8*1024**2
    print('dynamic critical transition',m,flush=True)
