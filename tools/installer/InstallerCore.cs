// SLoot 0.3.3-alpha. MIT. Minimal installer core; no network, registry or process access.
using System;
using System.IO;
using System.IO.Compression;
using System.Collections.Generic;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;

internal static class InstallerCore
{
    internal const string Mod = "LutMaster";
    internal const string Version = "0.3.3-alpha";
    static readonly Regex Allowed = new Regex(@"^(enabled\.txt|Scripts/[A-Za-z0-9_]+\.lua)$");
    static readonly HashSet<string> Languages = new HashSet<string> { "ru", "en", "zh" };
    static readonly HashSet<string> Hotkeys = new HashSet<string> { "F8","INS","HOME","END","F3","F5","F9","F12","PAGE_UP","PAGE_DOWN","V","B","H","J","K","M","N","O","P","U","Y","NUM_ZERO","NUM_ONE","NUM_TWO","NUM_THREE","NUM_FOUR","NUM_FIVE","NUM_SIX","NUM_SEVEN","NUM_EIGHT","NUM_NINE" };

    static void CheckPath(string path)
    {
        string full = Path.GetFullPath(path);
        string root = Path.GetPathRoot(full);
        if (String.IsNullOrEmpty(root) || root.StartsWith(@"\\"))
            throw new IOException("Use a local game folder.");
        for (string p = full; !String.IsNullOrEmpty(p); p = Path.GetDirectoryName(p))
        {
            if (File.Exists(p) || Directory.Exists(p))
            {
                if ((File.GetAttributes(p) & FileAttributes.ReparsePoint) != 0)
                    throw new IOException("Linked folders or files are not supported: " + p);
            }
            if (String.Equals(p, root, StringComparison.OrdinalIgnoreCase)) break;
        }
    }

    internal static string ResolveWin64(string selected)
    {
        if (String.IsNullOrWhiteSpace(selected)) throw new IOException("Choose a game folder first.");
        string root = Path.GetFullPath(selected);
        CheckPath(root);
        if (!Directory.Exists(root)) throw new IOException("Game folder does not exist.");
        foreach (string candidate in new[] { root, Path.Combine(root, @"Stalker2\Binaries\Win64") })
        {
            string game = Path.Combine(candidate, "Stalker2-Win64-Shipping.exe");
            if (!File.Exists(game)) continue;
            CheckPath(game);
            string ue4ss = Path.Combine(candidate, @"ue4ss\UE4SS.dll");
            if (!File.Exists(ue4ss)) throw new IOException("Install compatible UE4SS separately.");
            CheckPath(ue4ss);
            return candidate;
        }
        throw new IOException("Could not find Stalker2-Win64-Shipping.exe in the chosen game folder.");
    }

    static string Digest(byte[] bytes)
    {
        using (var h = SHA256.Create()) return BitConverter.ToString(h.ComputeHash(bytes)).Replace("-", "").ToLowerInvariant();
    }

    internal static Dictionary<string,byte[]> ValidatePayload(Stream zipStream, string manifest)
    {
        var expected = new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
        foreach (var line in manifest.Split(new[] { "\r\n", "\n" }, StringSplitOptions.RemoveEmptyEntries))
        {
            var fields = line.Split(new[] { ' ' }, 2);
            if (fields.Length != 2 || !Regex.IsMatch(fields[0], "^[a-f0-9]{64}$") || !Allowed.IsMatch(fields[1]))
                throw new InvalidDataException("Invalid package manifest.");
            expected.Add(fields[1], fields[0]);
        }
        foreach (var required in new[] { "enabled.txt","Scripts/main.lua","Scripts/panel.lua","Scripts/config.lua","Scripts/preferences.lua","Scripts/locale_zh.lua" })
            if (!expected.ContainsKey(required)) throw new InvalidDataException("Missing package file: " + required);
        if (expected.Count > 64) throw new InvalidDataException("Too many package entries.");
        var data = new Dictionary<string,byte[]>(StringComparer.OrdinalIgnoreCase);
        using (var zip = new ZipArchive(zipStream, ZipArchiveMode.Read, true))
        {
            if (zip.Entries.Count != expected.Count) throw new InvalidDataException("Package file count mismatch.");
            foreach (var e in zip.Entries)
            {
                string hash;
                if (!Allowed.IsMatch(e.FullName) || !expected.TryGetValue(e.FullName, out hash) || data.ContainsKey(e.FullName)
                    || e.Length < 0 || e.Length > 2 * 1024 * 1024)
                    throw new InvalidDataException("Unexpected file: " + e.FullName);
                using (var source = e.Open())
                using (var buffer = new MemoryStream())
                {
                    byte[] chunk = new byte[16384];
                    int n;
                    while ((n = source.Read(chunk, 0, chunk.Length)) > 0)
                    {
                        if (buffer.Length + n > e.Length) throw new InvalidDataException("Unexpected unpacked size.");
                        buffer.Write(chunk, 0, n);
                    }
                    var bytes = buffer.ToArray();
                    if (bytes.LongLength != e.Length || Digest(bytes) != hash)
                        throw new InvalidDataException("Package SHA-256 mismatch: " + e.FullName);
                    data.Add(e.FullName, bytes);
                }
            }
        }
        return data;
    }

    internal static Dictionary<string,byte[]> ReadEmbedded()
    {
        var assembly = Assembly.GetExecutingAssembly();
        using (var stream = assembly.GetManifestResourceStream("SLoot.Payload"))
        using (var manifestStream = assembly.GetManifestResourceStream("SLoot.Manifest"))
        {
            if (stream == null || manifestStream == null) throw new InvalidDataException("Installer payload is missing.");
            using (var reader = new StreamReader(manifestStream, Encoding.UTF8))
                return ValidatePayload(stream, reader.ReadToEnd());
        }
    }

    static bool IsOwnedMod(string folder)
    {
        if (!Directory.Exists(folder)) return false;
        CheckPath(folder);
        string main = Path.Combine(folder, @"Scripts\main.lua");
        string prefs = Path.Combine(folder, @"Scripts\preferences.lua");
        string panel = Path.Combine(folder, @"Scripts\panel.lua");
        foreach (var proof in new[] { main, prefs, panel })
        {
            if (!File.Exists(proof) || new FileInfo(proof).Length > 1024 * 1024) return false;
            CheckPath(proof);
        }
        string code = File.ReadAllText(main);
        return code.IndexOf("LutMaster", StringComparison.Ordinal) >= 0
            && code.IndexOf("require(\"preferences\")", StringComparison.Ordinal) >= 0
            && code.IndexOf("require(\"panel\")", StringComparison.Ordinal) >= 0;
    }

    static string ModFolder(string bin)
    {
        string target = Path.Combine(bin, @"ue4ss\Mods\LutMaster");
        CheckPath(target);
        return target;
    }

    internal static bool IsInstalled(string bin)
    {
        string path = ModFolder(bin);
        if (File.Exists(path)) throw new IOException("A file already occupies the mod path.");
        if (!Directory.Exists(path)) return false;
        if (!IsOwnedMod(path)) throw new IOException("Existing LutMaster folder was not recognized. Nothing changed.");
        return true;
    }

    static string BackupFolder(string bin, string purpose)
    {
        string backupRoot = Path.Combine(bin, @"ue4ss\SLoot-backups");
        CheckPath(backupRoot);
        string backup = Path.Combine(backupRoot, purpose + "-" + DateTime.UtcNow.ToString("yyyyMMdd-HHmmss") + "-" + Guid.NewGuid().ToString("N"));
        CheckPath(backup);
        Directory.CreateDirectory(backupRoot);
        return backup;
    }

    static string ReadPreferences(string mod)
    {
        string language = "ru", key = "F8";
        string prefs = Path.Combine(mod,"preferences.ini");
        CheckPath(prefs);
        if (File.Exists(prefs))
        {
            if (new FileInfo(prefs).Length > 8192) throw new IOException("Existing preferences are unexpectedly large; no files changed.");
            foreach (string line in File.ReadAllLines(prefs))
            {
                if (line.StartsWith("language=") && Languages.Contains(line.Substring(9))) language = line.Substring(9);
                if (line.StartsWith("hotkey=") && Hotkeys.Contains(line.Substring(7))) key = line.Substring(7);
            }
        }
        return "language="+language+"\r\nhotkey="+key+"\r\n";
    }

    internal static string Install(string selected)
    {
        string bin = ResolveWin64(selected), mod = ModFolder(bin);
        var payload = ReadEmbedded(); // verify every embedded file before writing anything.
        bool updating = IsInstalled(bin);
        string preferences = updating ? ReadPreferences(mod) : "language=ru\r\nhotkey=F8\r\n";
        string ue4ss = Path.Combine(bin,"ue4ss");
        string stage = Path.Combine(ue4ss,"SLoot-install-" + Guid.NewGuid().ToString("N"));
        string backup = null;
        CheckPath(stage);
        Directory.CreateDirectory(stage);
        try
        {
            foreach (var item in payload)
            {
                string target = Path.Combine(stage,item.Key.Replace('/',Path.DirectorySeparatorChar));
                CheckPath(target);
                Directory.CreateDirectory(Path.GetDirectoryName(target));
                File.WriteAllBytes(target,item.Value);
            }
            File.WriteAllText(Path.Combine(stage,"preferences.ini"), preferences, Encoding.ASCII);
            Directory.CreateDirectory(Path.GetDirectoryName(mod));
            if (updating)
            {
                if (!IsOwnedMod(mod)) throw new IOException("Mod changed during installation; installation stopped.");
                backup = BackupFolder(bin,"update");
                Directory.Move(mod,backup);
            }
            try { Directory.Move(stage,mod); }
            catch
            {
                if (backup != null && !Directory.Exists(mod)) Directory.Move(backup,mod);
                throw;
            }
        }
        catch (Exception error)
        {
            // Do not delete anything on failure; staged files remain visible for review.
            throw new IOException("Install not completed. Existing backup (if any): " + (backup ?? "(none)")
                + "\nStaging folder: " + stage + "\n" + error.Message, error);
        }
        return backup;
    }

    internal static string Uninstall(string selected)
    {
        string bin = ResolveWin64(selected), mod = ModFolder(bin);
        if (!IsInstalled(bin)) throw new IOException("No recognized SLoot installation found.");
        string backup = BackupFolder(bin,"uninstall");
        Directory.Move(mod,backup);
        return backup;
    }
}
