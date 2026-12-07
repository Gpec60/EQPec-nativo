import AppKit

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--selftest-audio") {
    let name = i + 1 < args.count ? args[i + 1] : "BlackHole 16ch"
    exit(runAudioSelfTest(outputName: name))
}
let app = NSApplication.shared
let controller = AppController()
app.delegate = controller
app.setActivationPolicy(.regular)
app.run()
