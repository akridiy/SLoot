"""Check the real installer in a disposable game tree, without running the game."""
from pathlib import Path
import os
import subprocess
import tempfile
import zipfile

root = Path(__file__).resolve().parents[2]
exe = root / "dist/SLoot-Setup.exe"
zip_path = root / "dist/SLoot-v0.2.0-alpha-EN.zip"
fixture = root / "tools/offline/test_panel.py"


def panel_smoke(win64, language, hotkey, caption):
    # Load the installed files as a fresh UE4SS session using the native widget test doubles.
    code = fixture.read_text(encoding="utf-8-sig").split('run(main,"mod entry")')[0]
    code = code.replace("def rd(k):", 'lua=Path.cwd()/"ue4ss/Mods/LutMaster/Scripts"\ndef rd(k):')
    previous = Path.cwd()
    env = {"__file__": str(fixture)}
    os.chdir(win64)
    try:
        exec(compile(code, str(fixture), "exec"), env)
        run = env["run"]
        run(env["main"], "startup")
        run(f'''
            assert(require("config").language=="{language}")
            assert(require("preferences").key=="{hotkey}")
            shown=true; events.notify(inventory); keys[Key.{hotkey}]()
            local found=false
            for _,b in ipairs(events.buttons) do
                if b.content.text=="{caption}" and b.parent.vis==4 then found=true end
            end
            assert(found,"missing localized panel")
            assert(require("preferences").save())
        ''', "installed preferences and menu")
    finally:
        if "L" in env:
            env["l"].lua_close(env["L"])
        os.chdir(previous)


def test_installer():
    with tempfile.TemporaryDirectory(prefix="SLoot проверка ") as folder:
        game = Path(folder)
        win64 = game / "Stalker2/Binaries/Win64"
        ue = win64 / "ue4ss"
        mod = ue / "Mods/LutMaster"
        settings = mod / "preferences.ini"
        config = mod / "Scripts/config.lua"

        def install(path, lang, key):
            return subprocess.run([exe, "--install", path, lang, key], timeout=15).returncode

        assert install(game, "en", "F8") != 0
        ue.mkdir(parents=True)
        (win64 / "Stalker2-Win64-Shipping.exe").touch()
        assert install(game, "ru", "F8") != 0 and not mod.exists()
        (ue / "UE4SS.dll").write_bytes(b"fixture")
        assert install(game, "ru", "F4") != 0 and not mod.exists()
        assert install(game, "en", "HOME") == 0
        assert (mod / "enabled.txt").exists()
        assert settings.read_text().splitlines() == ["language=en", "hotkey=HOME"]
        panel_smoke(win64, "en", "HOME", "Advanced")
        customized = config.read_bytes().replace(b"radius = 100,", b"radius = 27,")
        config.write_bytes(customized)
        (mod / "extra.txt").write_text("preserved")
        assert install(win64, "ru", "INS") == 0
        assert settings.read_text().splitlines() == ["language=ru", "hotkey=INS"]
        assert config.read_bytes() == customized
        assert (mod / "extra.txt").read_text() == "preserved"
        old = list((ue / "SLoot-backups").glob("*/LutMaster/preferences.ini"))
        assert len(old) == 1 and "hotkey=HOME" in old[0].read_text()
        assert (ue / "UE4SS.dll").read_bytes() == b"fixture"
        assert not list(ue.glob("SLoot-stage-*"))
        panel_smoke(win64, "ru", "INS", "Дополнительно")
        portable = game / "manual"
        with zipfile.ZipFile(zip_path) as z:
            assert z.testzip() is None
            assert all(name.startswith("ue4ss/Mods/LutMaster/") or name in
                       {"README_RU.md", "README_EN.md", "LICENSE"} for name in z.namelist())
            z.extractall(portable)
        panel_smoke(portable, "en", "F8", "Advanced")


if __name__ == "__main__":
    test_installer()
    print("Installer, update, backup, RU/EN, chosen hotkeys and portable ZIP passed.")
