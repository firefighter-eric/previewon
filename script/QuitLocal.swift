import AppKit

let target = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
let matches = NSRunningApplication.runningApplications(withBundleIdentifier: "app.previewon.mac")
    .filter { $0.bundleURL?.standardizedFileURL.path == target.path }
for app in matches {
    app.terminate()
    let deadline = Date().addingTimeInterval(8)
    while !app.isTerminated && deadline > Date() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    if !app.isTerminated {
        print("PreviewOn is still open. Resolve any unsaved changes in that window and try again.")
        exit(1)
    }
}
