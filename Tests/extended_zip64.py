"""64-bit central directory: test 65,537 ZIP entries using a built CLI."""
import sys,subprocess,tempfile,zipfile
from pathlib import Path
cli=Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory(prefix='squish-zip64-') as td:
 d=Path(td); root=d/'empty-files';root.mkdir()
 for i in range(65536):(root/f'{i:05}').touch()
 out=d/'zip64count.zip';subprocess.run([str(cli),'0','1',str(out),str(root)],check=True)
 with zipfile.ZipFile(out) as z:assert len(z.infolist())==65537 and z.testzip() is None
 subprocess.run(['/usr/bin/unzip','-tq',str(out)],check=True,stdout=subprocess.DEVNULL)
 print('PASS ZIP64 65537 entries from exact Xcode object',flush=True)
