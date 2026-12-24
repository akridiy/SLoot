"""Build the manual 0.3.3-alpha ZIP from this reviewed source checkout only."""
from pathlib import Path
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED
import hashlib, re
root=Path(__file__).resolve().parents[1]
mod=root/'integration/ue4ss/LutMaster'
out=root/'dist'
out.mkdir(exist_ok=True)
archive=out/'SLoot-0.3.3-alpha-Simple-Install.zip'
prefix='Stalker2/Binaries/Win64/ue4ss/Mods/LutMaster/'
manifest=root/'tools/installer/payload.sha256'
inputs={}
for line in manifest.read_text('ascii').splitlines():
    digest,name=line.split(' ',1)
    if not re.fullmatch(r'[0-9a-f]{64}',digest) or not re.fullmatch(r'enabled\.txt|Scripts/[A-Za-z0-9_]+\.lua',name) or name in inputs:
        raise ValueError('Invalid source manifest')
    p=mod/name
    if not p.is_file() or p.is_symlink() or hashlib.sha256(p.read_bytes()).hexdigest()!=digest:
        raise ValueError('Source mismatch: '+name)
    inputs[name]=p.read_bytes()
if len(inputs)!=23 or set(inputs)!={p.relative_to(mod).as_posix() for p in mod.rglob('*') if p.is_file()}:
    raise ValueError('Unexpected source files')
data={prefix+name:body for name,body in inputs.items()}
for name,source in {'README_EN.md':'docs/README_EN.md','README_RU.md':'docs/F8_RU.md','README_ZH.md':'docs/README_ZH.md','LICENSE':'integration/ue4ss/LICENSE'}.items():
    data['Documentation/'+name]=(root/source).read_bytes()
data['INSTALL.txt']=(root/'INSTALL.txt').read_bytes()
with ZipFile(archive,'w',ZIP_DEFLATED) as z:
    for name,body in sorted(data.items()):
        entry=ZipInfo(name,date_time=(2026,1,1,0,0,0))
        entry.compress_type=ZIP_DEFLATED
        z.writestr(entry,body)
with ZipFile(archive) as z:
    if z.testzip() is not None: raise ValueError('Archive CRC failed')
print(archive,hashlib.sha256(archive.read_bytes()).hexdigest())
