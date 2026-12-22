import AppKit

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--selftest-audio") {
    let name = i + 1 < args.count ? args[i + 1] : "BlackHole 16ch"
    exit(runAudioSelfTest(outputName: name))
}
if let i = args.firstIndex(of: "--selftest-volume") {
    exit(runVolumeSelfTest(outputName: i + 1 < args.count ? args[i + 1] : "BlackHole 16ch"))
}
if let i = args.firstIndex(of: "--selftest-rate") {
    exit(runRateSelfTest(outputName: i + 1 < args.count ? args[i + 1] : "BlackHole 16ch"))
}
if let i = args.firstIndex(of: "--selftest-split") {
    exit(runSplitSelfTest(outputName: i + 1 < args.count ? args[i + 1] : "BlackHole 16ch"))
}
if let i = args.firstIndex(of: "--selftest-clock") {
    exit(runClockSelfTest(outputName: i + 1 < args.count ? args[i + 1] : "BlackHole 16ch"))
}
let app = NSApplication.shared
let controller = AppController()
app.delegate = controller
app.setActivationPolicy(.regular)
app.run()
