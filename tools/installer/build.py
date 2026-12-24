"""Build only from committed, verified SLoot source. No network or signing."""
from pathlib import Path
import hashlib, os, re, subprocess, zipfile, sys

root=Path(__file__).resolve().parent
repo=root.parents[1]
src=repo/'integration/ue4ss/LutMaster'
output=root/'build'
output.mkdir(exist_ok=True)
manifest=root/'payload.sha256'

def require(condition,message):
    if not condition: raise ValueError(message)

def no_link(p):
    return not p.is_symlink() and not (hasattr(p,'is_junction') and p.is_junction())

require(no_link(src) and src.resolve().is_relative_to(repo.resolve()),'Invalid source directory')
names={}
for line in manifest.read_text(encoding='ascii').splitlines():
    digest,name=line.split(' ',1)
    require(re.fullmatch(r'[0-9a-f]{64}',digest) and re.fullmatch(r'enabled\.txt|Scripts/[A-Za-z0-9_]+\.lua',name),'Invalid payload manifest')
    require(name not in names,'Duplicate payload entry')
    names[name]=digest
require(set(names)=={p.relative_to(src).as_posix() for p in src.rglob('*') if p.is_file()} and len(names)==23,'Unexpected payload source files')
with zipfile.ZipFile(output/'payload.zip','w',zipfile.ZIP_DEFLATED) as z:
    for name,digest in sorted(names.items()):
        p=src/name
        require(p.is_file() and no_link(p) and no_link(p.parent) and p.resolve().is_relative_to(src.resolve()),'Invalid source path: '+name)
        body=p.read_bytes()
        require(hashlib.sha256(body).hexdigest()==digest,'Source SHA-256 mismatch: '+name)
        entry=zipfile.ZipInfo(name,date_time=(2026,1,1,0,0,0))
        entry.compress_type=zipfile.ZIP_DEFLATED
        z.writestr(entry,body)
compiler=Path(os.environ['WINDIR'])/'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
require(compiler.is_file(),"Microsoft .NET Framework compiler not available")
common=[str(compiler),'/nologo','/platform:anycpu','/optimize+','/codepage:65001','/reference:System.IO.Compression.dll',
        '/resource:'+str(output/'payload.zip')+',SLoot.Payload','/resource:'+str(manifest)+',SLoot.Manifest']
exe=output/'SLoot-Setup-0.3.3-alpha-UNSIGNED.exe'
subprocess.run(common+['/target:winexe','/reference:System.Windows.Forms.dll','/reference:System.Drawing.dll',
                       '/win32manifest:'+str(root/'app.manifest'),'/out:'+str(exe),str(root/'InstallerCore.cs'),str(root/'Program.cs')],check=True)
if '--test' in sys.argv:
    test=output/'SLoot-InstallerTests.exe'
    subprocess.run(common+['/target:exe','/out:'+str(test),str(root/'InstallerCore.cs'),str(root/'InstallerTests.cs')],check=True)
    subprocess.run([str(test)],check=True)
print(exe,exe.stat().st_size,hashlib.sha256(exe.read_bytes()).hexdigest())
