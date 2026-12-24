// Test-only executable. Does not launch the installer UI or game.
using System;
using System.IO;
using System.IO.Compression;
using System.Text;

internal static class Test
{
    static void Assert(bool ok, string detail) { if (!ok) throw new Exception(detail); }
    static void Refused(Action work, string detail)
    {
        bool refused=false;
        try { work(); } catch(InvalidDataException) { refused=true; } catch(IOException) { refused=true; } catch(ArgumentException) { refused=true; }
        Assert(refused, detail);
    }
    static int Main()
    {
        string root = Path.Combine(Path.GetTempPath(),"SLoot-test-"+Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try {
            string bin=Path.Combine(root,@"Stalker2\Binaries\Win64"), ue=Path.Combine(bin,"ue4ss");
            string mod=Path.Combine(ue,@"Mods\LutMaster");
            Refused(delegate { InstallerCore.Install(root); }, "missing game");
            Directory.CreateDirectory(ue);
            File.WriteAllText(Path.Combine(bin,"Stalker2-Win64-Shipping.exe"),"test only; not executable");
            Refused(delegate { InstallerCore.Install(root); }, "missing UE4SS");
            File.WriteAllText(Path.Combine(ue,"UE4SS.dll"),"test fixture");
            Directory.CreateDirectory(Path.Combine(ue,@"Mods\OtherMod"));
            File.WriteAllText(Path.Combine(ue,@"Mods\OtherMod\keep.txt"),"untouched");
            Assert(InstallerCore.Install(root)==null,"fresh install produced backup");
            Assert(InstallerCore.ReadEmbedded().Count==23,"wrong payload count");
            Assert(File.Exists(Path.Combine(mod,@"Scripts\locale_zh.lua")),"Chinese file missing");
            Assert(File.ReadAllText(Path.Combine(mod,"preferences.ini")).Contains("hotkey=F8"),"default preferences");
            File.WriteAllText(Path.Combine(mod,"preferences.ini"),"language=zh\r\nhotkey=V\r\nuntrusted=ignore");
            File.WriteAllText(Path.Combine(mod,"custom.txt"),"custom");
            string backup=InstallerCore.Install(bin);
            Assert(Directory.Exists(backup) && File.Exists(Path.Combine(backup,"custom.txt")),"missing backup");
            Assert(!File.Exists(Path.Combine(mod,"custom.txt")),"custom copied to active installation");
            Assert(File.ReadAllText(Path.Combine(mod,"preferences.ini"))=="language=zh\r\nhotkey=V\r\n","preferences not correctly migrated");
            Assert(File.ReadAllText(Path.Combine(ue,@"Mods\OtherMod\keep.txt"))=="untouched","other mod changed");
            string removed=InstallerCore.Uninstall(root);
            Assert(!Directory.Exists(mod) && File.Exists(Path.Combine(removed,"enabled.txt")),"recoverable removal");
            Refused(delegate { InstallerCore.Uninstall(root); }, "uninstall missing mod");
            Directory.CreateDirectory(mod);
            File.WriteAllText(Path.Combine(mod,"unknown.txt"),"not ours");
            Refused(delegate { InstallerCore.Install(root); },"unknown mod replaced");
            Refused(delegate { InstallerCore.Uninstall(root); },"unknown mod removed");
            Assert(File.Exists(Path.Combine(mod,"unknown.txt")),"unknown mod lost");
            Assert(File.ReadAllText(Path.Combine(ue,"UE4SS.dll"))=="test fixture","UE4SS changed");
            using (var s = new MemoryStream()) {
                using (var z = new ZipArchive(s,ZipArchiveMode.Create,true)) {
                    using(var w=new StreamWriter(z.CreateEntry("../evil").Open())) { w.Write("bad"); }
                }
                s.Position=0;
                Refused(delegate { InstallerCore.ValidatePayload(s,new string('0',64)+" ../evil"); },"traversal manifest accepted");
            }
            Console.WriteLine("PASS: verified resources, explicit-folder install, update backup, zh/V settings, safe uninstall, unknown-folder refusal and other mod/UE4SS preservation.");
            return 0;
        } finally {
            // Cleanup only the unique fixture created by this test, never a game folder.
            if (Directory.Exists(root)) Directory.Delete(root,true);
        }
    }
}
