using System;
using System.IO;
using System.Diagnostics;
using System.Threading;

[assembly: System.Reflection.AssemblyTitle("minecut link")]

class Link {
    static void Main() {
        string root = AppDomain.CurrentDomain.BaseDirectory;
        string folder = Path.Combine(root, "link");
        if (!Directory.Exists(folder)) return;
        string app = Path.Combine(root, @"desktop\minecut.exe");
        using (var stop = new EventWaitHandle(false, EventResetMode.ManualReset, @"Local\minecut-stop-link"))
        using (var watcher = new FileSystemWatcher(folder, "timeline-*.otio")) {
            watcher.Created += (s, e) => {
                var running = Process.GetProcessesByName("minecut");
                foreach (var process in running) process.Dispose();
                if (running.Length == 0 && File.Exists(app)) Process.Start(app)?.Dispose();
            };
            watcher.EnableRaisingEvents = true;
            stop.WaitOne();
        }
    }
}
