// SLoot 0.3.3-alpha. MIT.
using System;
using System.Drawing;
using System.Reflection;
using System.Windows.Forms;

[assembly: AssemblyTitle("SLoot Installer")]
[assembly: AssemblyProduct("SLoot")]
[assembly: AssemblyDescription("Installs the open-source SLoot mod only. UE4SS is separate.")]
[assembly: AssemblyVersion("0.3.3.0")]
[assembly: AssemblyFileVersion("0.3.3.0")]
[assembly: AssemblyInformationalVersion("0.3.3-alpha")]

internal static class Program
{
    [STAThread]
    static void Main()
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        var f = new Form { Text = "SLoot 0.3.3-alpha", ClientSize = new Size(560,230),
            StartPosition = FormStartPosition.CenterScreen, FormBorderStyle = FormBorderStyle.FixedDialog,
            MaximizeBox = false, Font = new Font("Segoe UI", 10) };
        var info = new Label { Text = "Close the game. Install compatible UE4SS separately.\nChoose the game folder manually. Only Mods\\LutMaster is changed.",
            Location = new Point(15,15), Size = new Size(530,65) };
        var folder = new TextBox { Location = new Point(15,90), Size = new Size(425,28) };
        var browse = new Button { Text = "Browse...", Location = new Point(450,88), Size = new Size(90,30) };
        var install = new Button { Text = "Install / Update", Location = new Point(15,140), Size = new Size(195,38) };
        var uninstall = new Button { Text = "Remove / Backup", Location = new Point(220,140), Size = new Size(195,38) };
        var cancel = new Button { Text = "Close", Location = new Point(425,140), Size = new Size(115,38) };
        f.Controls.AddRange(new Control[] {info,folder,browse,install,uninstall,cancel});
        browse.Click += delegate {
            using (var dialog = new FolderBrowserDialog { ShowNewFolderButton = false, Description = "Select the S.T.A.L.K.E.R. 2 game root or Win64 folder." })
                if (dialog.ShowDialog(f) == DialogResult.OK) folder.Text = dialog.SelectedPath;
        };
        install.Click += delegate {
            try {
                string bin = InstallerCore.ResolveWin64(folder.Text);
                bool update = InstallerCore.IsInstalled(bin);
                string msg = "The game must be closed. This installs only SLoot 0.3.3-alpha.\nGame folder: " + bin +
                    (update ? "\nExisting SLoot will be backed up. Only valid language and hotkey preferences are migrated; custom files remain in the backup." : "");
                if (MessageBox.Show(f, msg, "Confirm installation", MessageBoxButtons.OKCancel, MessageBoxIcon.Information) != DialogResult.OK) return;
                string backup = InstallerCore.Install(folder.Text);
                MessageBox.Show(f, "SLoot installed. Open inventory and press F8 or your existing hotkey." +
                    (backup == null ? "" : "\nPrevious files: " + backup), "Complete", MessageBoxButtons.OK, MessageBoxIcon.Information);
            } catch (Exception e) { MessageBox.Show(f, e.Message, "Installation stopped", MessageBoxButtons.OK, MessageBoxIcon.Error); }
        };
        uninstall.Click += delegate {
            try {
                string bin = InstallerCore.ResolveWin64(folder.Text);
                if (!InstallerCore.IsInstalled(bin)) throw new InvalidOperationException("No SLoot installation found.");
                if (MessageBox.Show(f, "Close the game. Move only the SLoot folder to a recoverable backup?\n" + bin,
                    "Confirm removal", MessageBoxButtons.OKCancel, MessageBoxIcon.Warning) != DialogResult.OK) return;
                string backup = InstallerCore.Uninstall(folder.Text);
                MessageBox.Show(f, "SLoot removed from Mods. Your files are preserved at:\n" + backup,
                    "Complete", MessageBoxButtons.OK, MessageBoxIcon.Information);
            } catch (Exception e) { MessageBox.Show(f, e.Message, "Removal stopped", MessageBoxButtons.OK, MessageBoxIcon.Error); }
        };
        cancel.Click += delegate { f.Close(); };
        Application.Run(f);
    }
}
