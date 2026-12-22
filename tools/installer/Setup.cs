using System;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Diagnostics;
using System.Drawing;
using System.Reflection;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly: AssemblyTitle("SLoot Setup")]
[assembly: AssemblyProduct("SLoot")]
[assembly: AssemblyVersion("0.2.0.0")]

internal static class Setup {
    public static readonly string[] Keys = {"F8","INS","HOME","END","F3","NUM_ONE","NUM_TWO"};
    public static readonly string[] Labels = {"F8","Insert","Home","End","F3","Num 1","Num 2"};
    const string GameExe = "Stalker2-Win64-Shipping.exe";
    const string Prefix = "ue4ss/Mods/LutMaster/";
    static readonly string[] GameNames = {"STALKER 2 Heart of Chornobyl","STALKER 2","S.T.A.L.K.E.R. 2 Heart of Chornobyl"};

    public static string Win64(string input) {
        if (String.IsNullOrWhiteSpace(input)) return null;
        try {
            var root = Path.GetFullPath(input.Trim().Trim('"'));
            if (File.Exists(root)) root = Path.GetDirectoryName(root);
            foreach (var suffix in new[]{"",@"Stalker2\Binaries\Win64",@"Binaries\Win64","Win64"}) {
                var folder = Path.Combine(root,suffix);
                if (File.Exists(Path.Combine(folder,GameExe))) return folder;
            }
        } catch (Exception) { }
        return null;
    }

    static string Library(string path) {
        if (String.IsNullOrEmpty(path)) return null;
        return GameNames.Select(n => Win64(Path.Combine(path,n))).FirstOrDefault(p => p!=null);
    }

    public static string Detect() {
        foreach (var process in Process.GetProcessesByName("Stalker2-Win64-Shipping")) {
            try {
                var running = Win64(process.MainModule.FileName);
                if (running!=null) return running;
            } catch (Exception) { } finally { process.Dispose(); }
        }
        foreach (var root in new[]{Registry.CurrentUser,Registry.LocalMachine}) {
            foreach (var path in new[]{@"SOFTWARE\GOG.com\Games",@"SOFTWARE\WOW6432Node\GOG.com\Games",
                    @"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall",@"SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall"}) {
                try {
                    using (var games = root.OpenSubKey(path)) {
                        if (games==null) continue;
                        foreach (var id in games.GetSubKeyNames()) using (var key=games.OpenSubKey(id)) {
                            if (key==null) continue;
                            var name = Convert.ToString(key.GetValue("DisplayName") ?? key.GetValue("gameName"));
                            if (!Regex.IsMatch(name,@"stalker\s*2|chornobyl|chernobyl",RegexOptions.IgnoreCase)) continue;
                            var folder=Win64((key.GetValue("InstallLocation") ?? key.GetValue("path")) as string);
                            if (folder!=null) return folder;
                        }
                    }
                } catch (Exception) { }
            }
        }
        try {
            var steam = Registry.GetValue(@"HKEY_CURRENT_USER\Software\Valve\Steam","SteamPath",null) as string;
            if (steam!=null) {
                var vdf=Path.Combine(steam,@"steamapps\libraryfolders.vdf");
                if (File.Exists(vdf)) foreach (Match m in Regex.Matches(File.ReadAllText(vdf),@"""path""\s+""([^""]+)""")) {
                    var found=Library(Path.Combine(m.Groups[1].Value.Replace(@"\\",@"\"),@"steamapps\common"));
                    if (found!=null) return found;
                }
            }
        } catch (Exception) { }
        foreach (var d in DriveInfo.GetDrives().Where(d=>d.DriveType==DriveType.Fixed && d.IsReady)) {
            foreach (var lib in new[]{"Games","GOG Games",@"SteamLibrary\steamapps\common",@"Program Files (x86)\Steam\steamapps\common",
                    @"Program Files (x86)\GOG Galaxy\Games",@"Program Files\Epic Games"}) {
                var path=Library(Path.Combine(d.Name,lib));
                if (path!=null) return path;
            }
        }
        return null;
    }

    public static bool Ready(string folder) {
        return folder!=null && File.Exists(Path.Combine(folder,@"ue4ss\UE4SS.dll"));
    }

    static void CopyTree(string from, string to) {
        if ((File.GetAttributes(from)&FileAttributes.ReparsePoint)!=0)
            throw new IOException("Linked folder / Папка-ссылка: "+from);
        Directory.CreateDirectory(to);
        foreach (var file in Directory.GetFiles(from))
            File.Copy(file,Path.Combine(to,Path.GetFileName(file)));
        foreach (var child in Directory.GetDirectories(from))
            CopyTree(child,Path.Combine(to,Path.GetFileName(child)));
    }

    public static string Install(string input,string language,string hotkey) {
        var bin=Win64(input);
        if (!Ready(bin)) throw new IOException("Check the game folder and UE4SS. Проверьте папку игры и UE4SS.");
        if ((language!="ru" && language!="en") || !Keys.Contains(hotkey)) throw new ArgumentException("Language or hotkey");
        string ue=Path.Combine(bin,"ue4ss"), mod=Path.Combine(ue,@"Mods\LutMaster");
        bool update=Directory.Exists(mod);
        if (update && !File.Exists(Path.Combine(mod,@"Scripts\main.lua")))
            throw new IOException("Unknown folder / Неизвестная папка: "+mod);
        var stage=Path.Combine(ue,"SLoot-stage-"+Guid.NewGuid().ToString("N"));
        var backup=Path.Combine(ue,"SLoot-backups",DateTime.Now.ToString("yyyyMMdd-HHmmss-fff"),"LutMaster");
        Directory.CreateDirectory(Path.GetDirectoryName(mod));
        Directory.CreateDirectory(stage);
        try {
            if (update) CopyTree(mod,stage);
            using (var stream=Assembly.GetExecutingAssembly().GetManifestResourceStream("SLoot.zip"))
            using (var zip=new ZipArchive(stream,ZipArchiveMode.Read)) {
                foreach (var e in zip.Entries) {
                    if (!e.FullName.StartsWith(Prefix,StringComparison.Ordinal) || e.Name=="") continue;
                    var dest=Path.GetFullPath(Path.Combine(stage,e.FullName.Substring(Prefix.Length)));
                    if (!dest.StartsWith(stage+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase))
                        throw new InvalidDataException(e.FullName);
                    if (e.FullName==Prefix+"Scripts/config.lua" && File.Exists(dest)) continue;
                    Directory.CreateDirectory(Path.GetDirectoryName(dest));
                    using (var src=e.Open()) using (var dst=File.Create(dest)) src.CopyTo(dst);
                    if (new FileInfo(dest).Length!=e.Length) throw new InvalidDataException(e.Name);
                }
            }
            foreach (var file in new[]{"enabled.txt",@"Scripts\main.lua",@"Scripts\preferences.lua",@"Scripts\panel.lua"})
                if (!File.Exists(Path.Combine(stage,file))) throw new InvalidDataException(file);
            File.WriteAllText(Path.Combine(stage,"preferences.ini"),"language="+language+"\r\nhotkey="+hotkey+"\r\n",Encoding.ASCII);
            if (update) {
                Directory.CreateDirectory(Path.GetDirectoryName(backup));
                Directory.Move(mod,backup);
            }
            try { Directory.Move(stage,mod); }
            catch {
                if (update && !Directory.Exists(mod)) Directory.Move(backup,mod);
                throw;
            }
            return update ? backup : null;
        } finally {
            // Only our newly created temporary sibling of Mods can be removed.
            if (Directory.Exists(stage) && Path.GetDirectoryName(stage)==ue && Path.GetFileName(stage).StartsWith("SLoot-stage-"))
                Directory.Delete(stage,true);
        }
    }

    [STAThread]
    static int Main(string[] args) {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        try {
            if (args.Length==4 && args[0]=="--install") {
                Install(args[1],args[2],args[3]);
                return 0;
            }
            Application.Run(new SetupForm());
            return 0;
        } catch(Exception e) {
            if (args.Length==0) MessageBox.Show(e.Message,"SLoot",MessageBoxButtons.OK,MessageBoxIcon.Error);
            return 1;
        }
    }
}

internal sealed class SetupForm : Form {
    static readonly Color Ink=Color.FromArgb(229,224,205), Muted=Color.FromArgb(183,177,160),
        Amber=Color.FromArgb(244,161,39), Surface=Color.FromArgb(48,45,41);
    readonly Label title=new Label(), folder=new Label(), status=new Label(), language=new Label(),
        hotkey=new Label(), note=new Label(), version=new Label();
    readonly TextBox path=new TextBox();
    readonly ComboBox lang=new ComboBox(), key=new ComboBox();
    readonly Button browse=new Button(), action=new Button();
    bool finished;
    bool Russian {get {return lang.SelectedIndex==0;}}
    string T(string ru,string en) {return Russian?ru:en;}

    void Place(Control c,int x,int y,int width,int h) {
        c.SetBounds(x,y,width,h);
        Controls.Add(c);
    }
    void StyleButton(Button b,Color bg,Color fg) {
        b.FlatStyle=FlatStyle.Flat; b.FlatAppearance.BorderSize=0;
        b.BackColor=bg; b.ForeColor=fg; b.Cursor=Cursors.Hand;
        b.Font=new Font("Segoe UI",10,FontStyle.Bold);
    }
    public SetupForm() {
        Text="SLoot   /   S.T.A.L.K.E.R. 2";
        Font=new Font("Segoe UI",10);
        BackColor=Color.FromArgb(24,23,21); ForeColor=Ink;
        AutoScaleDimensions=new SizeF(96,96);
        AutoScaleMode=AutoScaleMode.Dpi;
        ClientSize=new Size(592,426);
        FormBorderStyle=FormBorderStyle.FixedSingle; MaximizeBox=false; ShowIcon=false;
        StartPosition=FormStartPosition.CenterScreen;
        SuspendLayout();
        var logo=new Label{Text="SLoot",Font=new Font("Segoe UI",23,FontStyle.Bold)};
        Place(logo,25,16,148,48);
        version.Text="S.T.A.L.K.E.R.  2     /     0.2.0  ALPHA";
        version.ForeColor=Muted; version.TextAlign=ContentAlignment.MiddleRight;
        version.Font=new Font("Segoe UI",9,FontStyle.Bold);
        Place(version,267,22,295,36);
        for(int i=0;i<5;i++) Place(new Panel{BackColor=i==0?Amber:Surface},30+i*107,70,104,4);
        title.Font=new Font("Segoe UI",14,FontStyle.Bold);
        Place(title,27,87,540,36);
        Place(folder,28,133,510,24);
        path.BackColor=Surface; path.ForeColor=Ink; path.BorderStyle=BorderStyle.FixedSingle;
        path.Font=new Font("Segoe UI",10);
        Place(path,30,162,421,31);
        StyleButton(browse,Surface,Ink);
        Place(browse,462,158,100,33);
        Place(status,28,195,538,28);
        Place(language,28,235,245,23); Place(hotkey,302,235,255,23);
        foreach (var list in new[]{lang,key}) {
            list.DropDownStyle=ComboBoxStyle.DropDownList; list.FlatStyle=FlatStyle.Flat;
            list.ForeColor=Ink; list.BackColor=Surface; list.Font=new Font("Segoe UI",11);
        }
        lang.Items.AddRange(new[]{"Русский","English"});
        key.Items.AddRange(Setup.Labels);
        Place(lang,30,261,257,34); Place(key,304,261,258,34);
        note.ForeColor=Muted; note.Font=new Font("Segoe UI",9);
        Place(note,28,303,538,45);
        StyleButton(action,Amber,Color.FromArgb(31,25,18));
        Place(action,30,357,532,45);
        path.Text=Setup.Detect()??"";
        lang.SelectedIndex=System.Globalization.CultureInfo.CurrentUICulture.TwoLetterISOLanguageName=="ru"?0:1;
        key.SelectedIndex=0;
        ReadSettings();
        lang.SelectedIndexChanged+=(s,e)=>RefreshText();
        path.TextChanged+=(s,e)=>RefreshText();
        browse.Click+=(s,e)=>{
            using(var dlg=new FolderBrowserDialog()){
                dlg.Description=folder.Text; dlg.ShowNewFolderButton=false;
                if(Directory.Exists(path.Text)) dlg.SelectedPath=path.Text;
                if(dlg.ShowDialog(this)!=DialogResult.OK) return;
                path.Text=dlg.SelectedPath;
                ReadSettings(); RefreshText();
            }
        };
        action.Click+=(s,e)=>Install();
        RefreshText();
        ResumeLayout();
        ActiveControl=lang;
    }
    void ReadSettings() {
        string bin=Setup.Win64(path.Text);
        if(bin==null) return;
        var file=Path.Combine(bin,@"ue4ss\Mods\LutMaster\preferences.ini");
        if(!File.Exists(file)) return;
        try {
            foreach(var line in File.ReadAllLines(file)){
                if(line=="language=ru") lang.SelectedIndex=0;
                if(line=="language=en") lang.SelectedIndex=1;
                if(line.StartsWith("hotkey=")){
                    int index=Array.IndexOf(Setup.Keys,line.Substring(7));
                    if(index>=0) key.SelectedIndex=index;
                }
            }
        } catch(IOException) { }
    }
    void RefreshText() {
        var bin=Setup.Win64(path.Text);
        var ready=Setup.Ready(bin);
        var update=ready && Directory.Exists(Path.Combine(bin,@"ue4ss\Mods\LutMaster"));
        title.Text=T("Установка автолута","Install autoloot");
        folder.Text=T("Папка игры","Game folder");
        browse.Text=T("Обзор…","Browse…");
        language.Text=T("Язык мода","Mod language");
        hotkey.Text=T("Клавиша автолута","Autoloot hotkey");
        status.ForeColor=ready?Color.FromArgb(149,207,167):Amber;
        status.Text=bin==null?T("Выберите папку S.T.A.L.K.E.R. 2 или Win64.","Select your S.T.A.L.K.E.R. 2 or Win64 folder."):
            ready?T("Игра и UE4SS найдены","Game and UE4SS found"):
            T("Сначала установите UE4SS в Stalker2\\Binaries\\Win64.","Install UE4SS in Stalker2\\Binaries\\Win64 first.");
        note.Text=update?T("Текущая версия останется в ue4ss\\SLoot-backups. Настройки сбора сохранятся.",
                         "The previous version will be saved in ue4ss\\SLoot-backups. Your loot settings will be kept."):
                         T("После запуска игры язык и клавишу можно поменять в настройках автолута.",
                         "You can change the language and hotkey in the autoloot settings in game.");
        action.Enabled=ready;
        action.Text=update?T("ОБНОВИТЬ МОД","UPDATE MOD"):T("УСТАНОВИТЬ МОД","INSTALL MOD");
    }
    void Install() {
        if(finished){ Close(); return; }
        try {
            var backup=Setup.Install(path.Text,Russian?"ru":"en",Setup.Keys[key.SelectedIndex]);
            finished=true;
            path.ReadOnly=true; browse.Enabled=false; key.Enabled=false; lang.Enabled=false;
            title.Text=T("SLoot установлен","SLoot installed");
            status.Text=T("После запуска игры нажмите ","Launch the game and press ")+key.Text+".";
            note.Text=backup==null?T("Управление находится в разделе «Дополнительно» → «Настройки».",
                "Open Advanced → Settings to customize SLoot."):T("Резервная копия — ","Backup — ")+backup;
            action.Text=T("ГОТОВО","DONE");
        } catch(Exception e) {
            MessageBox.Show(this,e.Message,T("Установка не завершена","Installation failed"),MessageBoxButtons.OK,MessageBoxIcon.Error);
        }
    }
}
