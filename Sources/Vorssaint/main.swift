// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

// LUSKO: Filer reads pictures in a child process (FilerOCRHelper.swift): this copy of the app, started with the flag, only answers frames.
// It is first, before any of the app's own start-up work.
if CommandLine.arguments.contains(FilerOCRHelper.flag) { FilerOCRHelperLoop.runAndExit() }

// LUSKO: the helper that installs an update or goes back runs from this binary; it never starts the app.
if CommandLine.arguments.contains(LuskoSwapHelper.flag) { LuskoSwapHelper.runAndExit() }
// While it works, the app and its data are changing: a Lusko opened now leaves at once.
if LuskoSwapHelper.isRunning() { exit(0) }

// LUSKO: after a start that did not finish, or with Option held, offer to go back before any data is read.
MainActor.assumeIsolated { LuskoUpdateService.offerGoBackAtLaunch() }

// LUSKO: a reset asked for in Settings happens here, before anything reads or writes preferences or files.
LuskoSelfSupport.performPendingReset()

// LUSKO: copy a Lusko install's data to the Lusko identity before anything reads it (docs/lusko/BRANDING.md §9).
LuskoMigration.runAtLaunch()

// LUSKO: Jiggler. Keep Awake's old mouse-jiggle setting moves to the Jiggler module once, before the defaults register.
LuskoJigglerMigration.run()

SuperKeyMappingGuard.runIfRequestedAndExit()
Defaults.register()
NotchControlItem.keyboardLightIsSupported = { BrightnessService.keyboardLightIsSupported }
MouseAccelerationGuard.runIfRequestedAndExit()
MouseAccelerationService.recoverPendingAtLaunch()

if CommandLine.arguments.contains("--selftest") {
    SelfTest.runAndExit()
}
if CommandLine.arguments.contains("--sensors") {
    SensorDump.runAndExit()
}
if CommandLine.arguments.contains("--uninstall") {
    Uninstaller.runAndExit()
}
// LUSKO: validate config.json and the Lusko registry from a shell, with an
// exit code. Same shape as the three above, and placed with them.
if CommandLine.arguments.contains("--config-validate") {
    LuskoConfigValidate.runAndExit()
}
// LUSKO: Filer. `--filer-status` and `--filer-undo` read or put back a run from a shell without starting the app.
if FilerCLI.handles(CommandLine.arguments) {
    let result = FilerCLI.execute(arguments: CommandLine.arguments, directory: LuskoConfigPaths.containerURL.appendingPathComponent("filer", isDirectory: true))
    print(result.output)
    exit(result.code)
}

// LUSKO: Processes. `--processes-dump` prints the grouped memory snapshot as JSON without starting the app.
if LuskoProcessesCLI.handles(CommandLine.arguments) { LuskoProcessesCLI.runAndExit() }

// LUSKO: WP-W. Writer from a shell (--writer-check, --writer-eval, --writer-download) without starting the app.
if LuskoWriterCLI.handles(CommandLine.arguments) { exit(LuskoWriterCLI.run(arguments: CommandLine.arguments)) }


#if VORSSAINT_DEVELOPMENT
// A probe mode on its own would otherwise launch the whole app, and TCC kills
// that from a shell whose host app lacks a Bluetooth usage description. The
// commands above come first, so `--selftest` beside a probe mode runs the
// selftest, not the probe.
if NotchPresentationProbe.isRequested(by: CommandLine.arguments) {
    NotchPresentationProbe.runAndExit()
}

// The developer build has been ended by a SIGTERM from somewhere, which leaves no crash report. Write down who sent it (and who started the
// sender, since a `pkill` is gone a moment later) to ~/Library/Logs/LuskoDeveloper-signals.log, then end as the signal would have.
private func signalSenderLine(_ pid: pid_t) -> String {
    var path = [CChar](repeating: 0, count: 4096)
    let name = proc_pidpath(pid, &path, UInt32(path.count)) > 0 ? String(cString: path) : "?"
    var info = proc_bsdinfo()
    let parent = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 ? pid_t(info.pbi_ppid) : 0
    return "pid \(pid) \(name)" + (parent > 0 ? ", started by " + signalSenderLine(parent).prefix(300) : "")
}
var signalAction = sigaction()
signalAction.__sigaction_u.__sa_sigaction = { signal, info, _ in
    let sender = info?.pointee.si_pid ?? 0
    var line = "\(Date()) signal \(signal) from " + (sender > 0 ? signalSenderLine(sender) : "the kernel") + "\n"
    // The sender is often gone already, so also what was running then: the script or session behind it is usually still there.
    let ps = Process()
    ps.executableURL = URL(fileURLWithPath: "/bin/ps")
    ps.arguments = ["-axo", "pid,ppid,lstart,command"]
    let out = Pipe()
    ps.standardOutput = out
    if (try? ps.run()) != nil {
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        line += text.split(separator: "\n").filter { !$0.contains("/System/") && !$0.contains("/usr/libexec/") }.map { "    " + $0.prefix(400) }.joined(separator: "\n") + "\n"
    }
    let log = NSHomeDirectory() + "/Library/Logs/LuskoDeveloper-signals.log"
    if let handle = FileHandle(forWritingAtPath: log) ?? (FileManager.default.createFile(atPath: log, contents: nil) ? FileHandle(forWritingAtPath: log) : nil) {
        handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close()
    }
    Darwin.signal(signal, SIG_DFL)
    raise(signal)
}
signalAction.sa_flags = SA_SIGINFO
sigaction(SIGTERM, &signalAction, nil)
sigaction(SIGHUP, &signalAction, nil)
#endif

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
