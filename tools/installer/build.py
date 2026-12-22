"""Build the portable bilingual release and Windows installer from the same files."""
from pathlib import Path
import os
import subprocess
import zipfile

root = Path(__file__).resolve().parents[2]
mod = root / "integration/ue4ss/LutMaster"
out = root / "dist"
out.mkdir(exist_ok=True)
prefix = "ue4ss/Mods/LutMaster/"
version = "0.2.0-alpha"
files = [mod / "enabled.txt", *sorted((mod / "Scripts").glob("*.lua")), *sorted((mod / "Assets").glob("*.jpg"))]
archive = out / f"SLoot-v{version}-EN.zip"
with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as z:
    for f in files:
        data = f.read_bytes()
        if f.name == "config.lua":
            assert data.count(b'language = "ru"') == 1
            data = data.replace(b'language = "ru"', b'language = "en"')
        z.writestr(prefix + f.relative_to(mod).as_posix(), data)
    z.write(root / "docs/README_EN.md", "README_EN.md")
    z.write(root / "docs/F8_RU.md", "README_RU.md")
    z.write(root / "integration/ue4ss/LICENSE", "LICENSE")
exe = out / "SLoot-Setup.exe"
compiler = Path(os.environ["WINDIR"]) / "Microsoft.NET/Framework64/v4.0.30319/csc.exe"
subprocess.run([compiler, "/nologo", "/target:winexe", "/platform:anycpu", "/optimize+",
                "/codepage:65001", "/reference:System.IO.Compression.dll",
                "/reference:System.Windows.Forms.dll", "/reference:System.Drawing.dll",
                f"/resource:{archive},SLoot.zip", f"/out:{exe}", Path(__file__).with_name("Setup.cs")],
               check=True)
print(archive, exe, sep="\n")
