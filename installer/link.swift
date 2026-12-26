import Foundation

// launchd also reports responses and deletions. Only new exports need an app.
let home = FileManager.default.homeDirectoryForCurrentUser
let folder = home.appendingPathComponent(".minecut/link")
for file in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
    guard file.hasPrefix("timeline-"), file.hasSuffix(".otio"),
          let id = Int(file.dropFirst(9).dropLast(5)),
          abs(Date().timeIntervalSince1970 - Double(id)) < 120,
          !FileManager.default.fileExists(atPath: folder.appendingPathComponent("open-\(id)").path)
    else { continue }
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = [home.appendingPathComponent("Applications/minecut.app").path]
    try open.run()
    open.waitUntilExit()
    break
}
