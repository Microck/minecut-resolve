import SwiftUI

@main
struct Setup: App {
    var body: some Scene {
        Window("Install minecut", id: "setup") {
            Installer().onAppear { NSApp.activate(ignoringOtherApps: true) }
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}

struct Installer: View {
    private let studio = FileManager.default.isExecutableFile(atPath: "/Applications/DaVinci Resolve/DaVinci Resolve.app/Contents/Applications/.hidden/Electron.app/Contents/MacOS/Electron")
    private let installed = FileManager.default.fileExists(atPath: NSHomeDirectory() + "/.minecut/engine/minecut")
    @State private var auto = true
    @State private var busy = false
    @State private var done = false
    @State private var removing = false
    @State private var status = ""
    @State private var confirm = false
    private let gold = Color(red: 0.96, green: 0.75, blue: 0.35)

    private var instructions: String {
        if removing { return "You can close this window." }
        if studio { return "Open a timeline in Resolve Studio and choose\nWorkspace → Workflow Integrations → minecut." }
        return (auto ? "Open a timeline in Resolve and choose" : "Open minecut from Applications, then in Resolve choose") + "\nWorkspace → Scripts → minecut."
    }

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 86, height: 86)
            Text(done ? (removing ? "minecut removed" : "minecut is ready") : "Install minecut")
                .font(.system(size: 28, weight: .bold)).padding(.top, 10)
            Text(done ? instructions : (studio ? "DaVinci Resolve Studio" : "DaVinci Resolve · Free"))
                .font(.system(size: 16, weight: .medium)).foregroundStyle(.secondary)
                .lineSpacing(5).multilineTextAlignment(.center).padding(.top, 9)
            Spacer()
            if busy {
                ProgressView().controlSize(.small)
                Text(status).padding(.top, 10)
            } else if !done {
                if !studio {
                    Toggle("Open minecut automatically from Scripts", isOn: $auto)
                        .toggleStyle(.checkbox).tint(gold)
                }
                Text(status.isEmpty ? (studio ? "Adds a panel to Workflow Integrations." : (auto ? "Uses a background login item." : "Open the app before using the menu.")) : status)
                    .foregroundStyle(status.isEmpty ? Color.secondary : gold)
                    .multilineTextAlignment(.center).padding(.top, 6)
            }
            Spacer()
            ZStack {
                if !done && installed && !busy {
                    Button("Uninstall…") { confirm = true }.buttonStyle(.plain).foregroundStyle(.secondary).offset(x: -148)
                        .alert("Remove minecut and its local analysis cache?", isPresented: $confirm) {
                            Button("Cancel", role: .cancel) {}
                            Button("Uninstall", role: .destructive) { run(remove: true) }
                        }
                }
                Button {
                    if done { NSApp.terminate(nil) } else { run(remove: false) }
                } label: {
                    Text(done ? "Done" : (busy ? (removing ? "Removing…" : "Installing…") : "Install"))
                        .font(.system(size: 15, weight: .semibold)).foregroundColor(.black)
                        .frame(width: 164, height: 40).background(gold, in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain).keyboardShortcut(.defaultAction)
            }.disabled(busy)
        }
        .padding(.horizontal, 28).padding(.vertical, 32).frame(width: 488, height: 366)
        .background(Color(red: 0.102, green: 0.11, blue: 0.122)).preferredColorScheme(.dark)
        .onDisappear { NSApp.terminate(nil) }
    }

    private func run(remove: Bool) {
        removing = remove
        busy = true
        status = remove ? "Removing minecut…" : "Checking Resolve…"
        NSApp.keyWindow?.standardWindowButton(.closeButton)?.isEnabled = false
        let args = [Bundle.main.path(forResource: "mac", ofType: "sh")!, remove ? "remove" : (studio ? "resolve" : "desktop"), auto ? "auto" : "manual"]
        Task {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = args
            let pipe = Pipe()
            process.standardOutput = pipe
            var errorText = "Installation failed. Check disk space and permissions, then try again."
            do {
                try process.run()
                for try await line in pipe.fileHandleForReading.bytes.lines {
                    if line.hasPrefix("error:") { errorText = String(line.dropFirst(6)) }
                    else { status = line }
                }
                process.waitUntilExit()
                done = process.terminationStatus == 0
            } catch { errorText = error.localizedDescription }
            status = done ? "" : errorText
            busy = false
            NSApp.keyWindow?.standardWindowButton(.closeButton)?.isEnabled = true
        }
    }
}
