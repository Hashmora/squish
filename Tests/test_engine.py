"""Integration tests and representative benchmarks for the shipped native engine."""
import os,random,subprocess,tempfile,time,zipfile,hashlib,statistics,sys,stat
from pathlib import Path
src=Path(__file__).resolve().parents[1]
def sha_stream(f):
 h=hashlib.sha256()
 while b:=f.read(1024*1024):h.update(b)
 return h.hexdigest()
def digest(p):
 with open(p,'rb') as f:return sha_stream(f)
def run(cli,workers,fast,out,*inputs,env=None):
 return subprocess.run([str(cli),str(workers),str(int(fast)),str(out),*map(str,inputs)],env=env,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
def require(p):
 if p.returncode:raise RuntimeError(p.stderr.decode())
def verify(out,paths):
 subprocess.run(['/usr/bin/unzip','-tq',str(out)],check=True,stdout=subprocess.DEVNULL)
 with zipfile.ZipFile(out) as z:
  assert set(z.namelist())==set(paths)
  for name,p in paths.items():
   with z.open(name) as f:assert sha_stream(f)==digest(p)
with tempfile.TemporaryDirectory(prefix='squish-tests-') as td:
 d=Path(td);cli=d/'zip_cli'
 subprocess.run(['clang','-O3','-Wall','-Wextra',os.environ.get('SQUISH_ENGINE_OBJECT',str(src/'Squish/ZipEngine.c')),str(src/'Tests/zip_cli.c'),'-lz','-pthread','-o',str(cli)],check=True)
 root=d/'selected';root.mkdir();(root/'empty').mkdir();p=root/'Русский 空.txt';p.write_text('Hello, мир\n');p.chmod(0o755)
 os.utime(p,(1652875200,1652875200));(root/'link').symlink_to(p.name)
 (root/'zero').touch();out=d/'folder.zip'
 require(run(cli,8,1,out,root));subprocess.run(['/usr/bin/unzip','-tq',str(out)],check=True)
 with zipfile.ZipFile(out) as z:
  assert z.read('selected/'+p.name)==p.read_bytes()
  assert z.read('selected/link').decode()==p.name
  assert stat.S_ISLNK(z.getinfo('selected/link').external_attr>>16)
  assert z.getinfo('selected/'+p.name).external_attr>>16&0o777==0o755
  assert z.getinfo('selected/empty/').is_dir()
  assert z.getinfo('selected/zero').file_size==0
  assert z.getinfo('selected/'+p.name).date_time[:3]==(2022,5,18)
 # Must not overwrite a preexisting output.
 assert run(cli,1,1,out,root).returncode!=0
 digest_before=digest(out);assert run(cli,1,1,out,root).returncode!=0;assert digest(out)==digest_before
 # a FIFO should fail before an output is created, not hang.
 fifo=d/'fifo';os.mkfifo(fifo);assert run(cli,2,1,d/'fifo.zip',fifo).returncode!=0;assert not (d/'fifo.zip').exists()
 rng=random.Random(4345)
 bins=d/'bins';bins.mkdir()
 medium=d/'medium.bin';high=d/'random.bin';low=d/'low.bin'
 with medium.open('wb') as f:
  for i in range(64):
   block=b''.join(rng.randbytes(16384)+bytes([i])*8192+(b'RECORD'+rng.randbytes(10))*512 for _ in range(64))
   f.write(block)
 with high.open('wb') as f:
  for i in range(64):f.write(rng.randbytes(2*1024*1024))
 with low.open('wb') as f:
  for i in range(64):f.write((b'\x11\x0f\x05\x09'+rng.randbytes(4))*262144)
 with medium.open('rb') as f:
  for i in range(16):(bins/f'{i:02}.bin').write_bytes(f.read(8*1024*1024))
 assert run(cli,8,1,d/'cancel.zip',medium,env={**os.environ,'CANCEL_AFTER':str(2*1024*1024)}).returncode==3
 assert not (d/'cancel.zip').exists()
 for p in (medium,high,low):
  for workers in (1,2,4,6,8,0):
   a=d/'check.zip';require(run(cli,workers,0,a,p));verify(a,{p.name:p});a.unlink()
  a=d/'check.zip';require(run(cli,0,1,a,p));verify(a,{p.name:p});
  if p==high:
   with zipfile.ZipFile(a) as z:assert z.getinfo(p.name).compress_type==zipfile.ZIP_STORED
  a.unlink()
 print("PASS metadata, Unicode, symlinks, empty entries, collision, FIFO rejection, cancel, all worker counts and adaptive STORE",flush=True)
 for name,inputs in [('medium',[medium]),('random',[high]),('low',[low]),('16 files',sorted(bins.iterdir()))]:
  expectations={p.name:p for p in inputs};res={k:[] for k in ['old','new balanced','new fast']};sizes={}
  for repeat in range(3):
   for k in res:
    a=d/'bench.zip';start=time.perf_counter()
    if k=='old':subprocess.run(['/usr/bin/zip','-q','-6',str(a),*map(lambda p:p.name,inputs)],cwd=inputs[0].parent,check=True)
    else:require(run(cli,0,k=='new fast',a,*inputs))
    res[k].append(time.perf_counter()-start);sizes[k]=a.stat().st_size
    if repeat==0:verify(a,expectations)
    a.unlink()
  print(name,[(k,round(statistics.median(v),3),sizes[k]) for k,v in res.items()],flush=True)
 # ZIP64 file size > 4GiB; sparse file; highly compressible.
 if '--zip64' in sys.argv:
  huge=d/'huge.bin'
  with huge.open('wb') as f:f.truncate(2**32+123)
  a=d/'huge.zip';require(run(cli,8,1,a,huge));verify(a,{huge.name:huge});
  print('PASS ZIP64 4GiB+123 source with streamed digest and system unzip',flush=True)
