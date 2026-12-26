using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using static System.IO.Path;

[assembly: System.Reflection.AssemblyProduct("minecut")]
[assembly: System.Reflection.AssemblyTitle("Install minecut")]
[assembly: System.Reflection.AssemblyVersion("0.4.0.0")]

class Installation {
    readonly string root, resolve, support, plugin, scripts, shortcut, login, helper, app;
    public readonly bool Studio;
    bool DetectStudio() { return File.Exists(Combine(resolve, @"Electron\electron.exe")); }
    public bool Installed { get { return File.Exists(Combine(root, @"engine\minecut.exe")); } }

    public Installation(string home, string programs, string common, string roaming, string menu, string startup) {
        root = Combine(home, ".minecut");
        resolve = Combine(programs, @"Blackmagic Design\DaVinci Resolve");
        Studio = DetectStudio();
        support = Combine(common, @"Blackmagic Design\DaVinci Resolve\Support");
        plugin = Combine(support, @"Workflow Integration Plugins\dev.micr.minecut");
        scripts = Combine(roaming, @"Blackmagic Design\DaVinci Resolve\Support\Fusion\Scripts");
        shortcut = Combine(menu, "minecut.lnk");
        login = Combine(startup, "minecut link.lnk");
        helper = Combine(root, "minecut link.exe");
        app = Combine(root, @"desktop\minecut.exe");
    }

    static void Fetch(string url, string file, string sha) {
        using (var client = new WebClient()) {
            client.Headers[HttpRequestHeader.UserAgent] = "minecut-setup/0.4";
            client.DownloadFile(url, file);
        }
        using (var hash = SHA256.Create())
        using (var input = File.OpenRead(file)) {
            var digest = BitConverter.ToString(hash.ComputeHash(input)).Replace("-", "");
            if (!digest.Equals(sha, StringComparison.OrdinalIgnoreCase))
                throw new IOException("The download could not be verified. Get the latest installer.");
        }
    }

    static void Shortcut(string path, string target, string args) {
        Directory.CreateDirectory(GetDirectoryName(path));
        dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
        dynamic link = shell.CreateShortcut(path);
        link.TargetPath = target;
        link.Arguments = args;
        link.WorkingDirectory = GetDirectoryName(target);
        link.Save();
    }

    static void RemoveDir(string path) {
        if (Directory.Exists(path)) Directory.Delete(path, true);
    }

    static void CheckClosed() {
        if (Process.GetProcessesByName("Resolve").Length + Process.GetProcessesByName("minecut").Length > 0)
            throw new IOException("Quit DaVinci Resolve and minecut, then try again.");
    }

    void Disconnect() {
        EventWaitHandle stop;
        if (EventWaitHandle.TryOpenExisting(@"Local\minecut-stop-link", out stop)) {
            using (stop) stop.Set();
        }
        for (int i = 0; i < 50 && File.Exists(helper); i++) {
            try { File.Delete(helper); } catch (IOException) { Thread.Sleep(100); }
            catch (UnauthorizedAccessException) { Thread.Sleep(100); }
        }
        if (File.Exists(helper)) File.Delete(helper);
        if (File.Exists(login)) File.Delete(login);
        if (File.Exists(shortcut)) File.Delete(shortcut);
        foreach (var category in new[] {"Edit", "Utility"}) {
            var path = Combine(scripts, category, "minecut.lua");
            if (File.Exists(path)) File.Delete(path);
        }
    }

    public void Uninstall() {
        CheckClosed();
        RemoveDir(plugin);
        Disconnect();
        RemoveDir(root);
    }

    static int Run(string file, string args) {
        using (var p = Process.Start(new ProcessStartInfo(file, args) { UseShellExecute = false, CreateNoWindow = true })) {
            p.WaitForExit();
            return p.ExitCode;
        }
    }

    static void CheckRuntime(string tmp) {
        foreach (var dll in new[] {"msvcp140", "msvcp140_1", "vcruntime140", "vcruntime140_1"}) {
            if (File.Exists(Combine(Environment.SystemDirectory, dll + ".dll"))) continue;
            const string digest = "CC0FF0EB1DC3F5188AE6300FAEF32BF5BEEBA4BDD6E8E445A9184072096B713B";
            var file = Combine(tmp, "VC_redist.x64.exe");
            Fetch("https://download.visualstudio.microsoft.com/download/pr/ced55bd0-7b56-4221-832d-ba87f2f40e8c/" + digest + "/VC_redist.x64.exe", file, digest);
            using (var process = Process.Start(file)) {
                process.WaitForExit();
                if (process.ExitCode == 3010) throw new IOException("Restart Windows and run setup again.");
                if (process.ExitCode != 0) throw new IOException("Finish installing Microsoft Visual C++ and try again.");
            }
            break;
        }
    }

    public void Install(bool auto, Action<string> status) {
        CheckClosed();
        if (!File.Exists(Combine(resolve, "Resolve.exe"))) throw new IOException("Install DaVinci Resolve in Program Files first.");
        if (Studio != DetectStudio()) throw new IOException("Resolve changed. Reopen this installer.");
        var node = Combine(support, @"Developer\Workflow Integrations\Examples\SamplePlugin\WorkflowIntegration.node");
        if (Studio && !File.Exists(node)) throw new IOException("Resolve Studio is missing its integration files. Reinstall Studio first.");
        var tmp = Directory.CreateDirectory(Combine(GetTempPath(), "minecut-" + Guid.NewGuid())).FullName;
        try {
            CheckRuntime(tmp);
            status("Preparing minecut…");
            string edition = Studio ? "resolve" : "desktop";
            using (var stream = typeof(Installation).Assembly.GetManifestResourceStream(edition + ".zip"))
            using (var archive = new ZipArchive(stream)) archive.ExtractToDirectory(tmp);
            var resources = Studio ? tmp : Combine(tmp, @"desktop\resources\app");
            var engine = Directory.CreateDirectory(Combine(tmp, "engine")).FullName;
            File.Move(Combine(tmp, "minecut.exe"), Combine(engine, "minecut.exe"));
            if (Run(Combine(engine, "minecut.exe"), "--version") != 0) throw new IOException("The engine could not start. Repair Microsoft Visual C++ and try again.");
            status("Setting up video tools…");
            foreach (var name in new[] {"ffmpeg", "ffprobe"}) {
                var file = Combine(engine, name + ".exe");
                Fetch("https://github.com/eugeneware/ffmpeg-static/releases/download/b6.1.1/" + name + "-win32-x64.gz", file + ".gz",
                    name == "ffmpeg" ? "8883a3dffbd0a16cf4ef95206ea05283f78908dbfb118f73c83f4951dcc06d77" : "f309e6223ad89d2fe54bccd420a7709b66fd27540674e92309578ed491a43c8d");
                using (var input = new GZipStream(File.OpenRead(file + ".gz"), CompressionMode.Decompress))
                using (var output = File.Create(file)) input.CopyTo(output);
                File.Delete(file + ".gz");
                if (Run(file, "-version") != 0) throw new IOException(name + " could not start.");
            }
            status("Getting block icons…");
            var jar = Combine(tmp, "client.jar");
            Fetch("https://piston-data.mojang.com/v1/objects/a7e5a6024bfd3cd614625aa05629adf760020304/client.jar", jar, "c17c450c6e72cc51297daa57ce38f800aa01cf022b743daa21a0512d326d894e");
            var icons = Directory.CreateDirectory(Combine(tmp, "icons")).FullName;
            using (var archive = ZipFile.OpenRead(jar)) {
                foreach (var name in File.ReadAllLines(Combine(resources, @"panel\icons.txt")))
                    archive.GetEntry("assets/minecraft/textures/block/" + name + ".png").ExtractToFile(Combine(icons, name + ".png"));
            }
            status("Connecting to Resolve…");
            CheckClosed();
            if (Studio != DetectStudio()) throw new IOException("Resolve changed. Reopen this installer.");
            if (Studio) {
                Directory.CreateDirectory(GetDirectoryName(plugin));
                File.Copy(node, Combine(tmp, @"panel\WorkflowIntegration.node"));
            }
            RemoveDir(plugin);
            if (Studio) Directory.Move(Combine(tmp, "panel"), plugin);
            Directory.CreateDirectory(Combine(root, "link"));
            Disconnect();
            foreach (var name in new[] {"engine", "icons", "desktop"}) {
                RemoveDir(Combine(root, name));
                if (!Studio || name != "desktop") Directory.Move(Combine(tmp, name), Combine(root, name));
            }
            File.WriteAllText(Combine(root, "tools.json"), new JavaScriptSerializer().Serialize(new {
                ffmpeg = Combine(root, @"engine\ffmpeg.exe"), ffprobe = Combine(root, @"engine\ffprobe.exe")
            }));
            if (Studio) return;
            Directory.CreateDirectory(Combine(scripts, "Utility"));
            File.Copy(Combine(root, @"desktop\resources\app\app\minecut.lua"), Combine(scripts, @"Utility\minecut.lua"));
            Shortcut(shortcut, app, "");
            if (auto) {
                using (var stream = typeof(Installation).Assembly.GetManifestResourceStream("link.exe"))
                using (var output = File.Create(helper)) stream.CopyTo(output);
                Shortcut(login, helper, "--timeline");
                Process.Start(helper, "--timeline");
            }
        } finally { RemoveDir(tmp); }
    }
}

class Setup : Form {
    readonly Installation installation;
    readonly Label title = new Label(), subtitle = new Label(), status = new Label();
    readonly CheckBox automatic = new CheckBox();
    readonly Button install = new Button(), uninstall = new Button();
    readonly ProgressBar progress = new ProgressBar();
    bool busy, done;

    static string Folder(Environment.SpecialFolder folder) { return Environment.GetFolderPath(folder); }

    [STAThread]
    static void Main() {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        var installation = new Installation(Folder(Environment.SpecialFolder.UserProfile),
            Folder(Environment.SpecialFolder.ProgramFiles), Folder(Environment.SpecialFolder.CommonApplicationData),
            Folder(Environment.SpecialFolder.ApplicationData), Folder(Environment.SpecialFolder.Programs),
            Folder(Environment.SpecialFolder.Startup));
        Application.Run(new Setup(installation));
    }

    public Setup(Installation target) {
        installation = target;
        Text = "Install minecut";
        Icon = Icon.ExtractAssociatedIcon(typeof(Setup).Assembly.Location);
        StartPosition = FormStartPosition.CenterScreen;
        FormBorderStyle = FormBorderStyle.FixedSingle;
        MaximizeBox = false;
        AutoScaleDimensions = new SizeF(96, 96);
        AutoScaleMode = AutoScaleMode.Dpi;
        ClientSize = new Size(504, 396);
        Font = new Font("Segoe UI", 10);
        BackColor = Color.FromArgb(26, 28, 31);
        ForeColor = Color.White;
        Controls.Add(new PictureBox { Image = new Icon(typeof(Setup).Assembly.GetManifestResourceStream("minecut.ico"), 64, 64).ToBitmap(), SizeMode = PictureBoxSizeMode.CenterImage, Bounds = new Rectangle(216, 32, 72, 72) });
        foreach (var label in new[] {title, subtitle, status}) {
            label.TextAlign = ContentAlignment.MiddleCenter;
            label.ForeColor = Color.FromArgb(195, 199, 205);
            Controls.Add(label);
        }
        title.SetBounds(0, 115, 504, 44);
        title.ForeColor = Color.White;
        title.Font = new Font("Segoe UI", 19, FontStyle.Bold);
        title.Text = Text;
        subtitle.SetBounds(12, 161, 480, 36);
        subtitle.Font = new Font("Segoe UI", 11);
        subtitle.Text = target.Studio ? "DaVinci Resolve Studio" : "DaVinci Resolve · Free";
        status.SetBounds(24, 247, 456, 58);
        automatic.Text = "Open minecut automatically from Scripts";
        automatic.AutoSize = true;
        automatic.Checked = true;
        automatic.Visible = !target.Studio;
        Controls.Add(automatic);
        automatic.Location = new Point((504 - automatic.PreferredSize.Width) / 2, 222);
        automatic.CheckedChanged += delegate { SetHint(); };
        SetHint();
        progress.SetBounds(145, 229, 214, 6);
        progress.Style = ProgressBarStyle.Marquee;
        progress.Visible = false;
        Controls.Add(progress);
        foreach (var button in new[] { install, uninstall }) {
            button.FlatStyle = FlatStyle.Flat;
            button.FlatAppearance.BorderSize = 0;
            button.Cursor = Cursors.Hand;
            Controls.Add(button);
        }
        install.SetBounds(168, 320, 168, 44);
        install.Text = "Install";
        install.Font = new Font("Segoe UI", 11, FontStyle.Bold);
        install.BackColor = Color.FromArgb(245, 191, 89);
        install.ForeColor = Color.Black;
        install.Click += delegate { if (done) Close(); else Run(false); };
        AcceptButton = install;
        uninstall.SetBounds(35, 320, 115, 44);
        uninstall.Text = "Uninstall…";
        uninstall.ForeColor = status.ForeColor;
        uninstall.Visible = target.Installed;
        uninstall.Click += delegate {
            if (MessageBox.Show(this, "Remove minecut and its local analysis cache?", "Uninstall minecut",
                MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) == DialogResult.Yes) Run(true);
        };
        FormClosing += (s, e) => e.Cancel = busy;
    }

    void SetHint() {
        status.Text = installation.Studio ? "Adds a panel to Workflow Integrations." :
            (automatic.Checked ? "Uses a background startup item." : "Open the app before using the menu.");
    }

    async void Run(bool remove) {
        busy = true;
        bool auto = automatic.Checked;
        automatic.Visible = uninstall.Visible = install.Enabled = false;
        progress.Visible = true;
        status.Text = remove ? "Removing minecut…" : "Checking Resolve…";
        var report = new Progress<string>(text => status.Text = text);
        try {
            await Task.Run(() => {
                if (remove) installation.Uninstall();
                else installation.Install(auto, ((IProgress<string>)report).Report);
            });
            done = true;
            title.Text = remove ? "minecut removed" : "minecut is ready";
            status.Text = "";
            install.Text = "Done";
            subtitle.Height = 98;
            subtitle.Text = remove ? "You can close this window." :
                installation.Studio ? "Open a timeline in Resolve Studio and choose\nWorkspace → Workflow Integrations → minecut." :
                (auto ? "Open a timeline in Resolve and choose" : "Open minecut from Start, then in Resolve choose") + "\nWorkspace → Scripts → minecut.";
        } catch (Exception error) {
            automatic.Visible = !installation.Studio;
            uninstall.Visible = installation.Installed;
            status.Text = error is WebException ? "Download failed. Check your internet connection and try again." :
                error is UnauthorizedAccessException ? "Access denied. Close Resolve and run the installer as administrator." : error.Message;
        } finally {
            busy = progress.Visible = false;
            install.Enabled = true;
        }
    }
}
