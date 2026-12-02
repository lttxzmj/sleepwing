import AppKit
import PerchCore

/// Selects the exact terminal tab hosting an agent session, identified by
/// the session's controlling tty device. Scriptable terminals (Terminal.app,
/// iTerm2) get true tab selection; unscriptable ones fall back to the
/// app-activation path in `PerchModel.focusProvider`.
enum TerminalTabRouter {
    private static let worker = DispatchQueue(label: "app.sleepwing.task-return", qos: .userInitiated)

    static func enqueueFocus(
        ttyName: String,
        completion: @escaping @MainActor @Sendable (TmuxPaneLocator.ReturnOutcome) -> Void
    ) {
        worker.async {
            let outcome = focusTab(ttyName: ttyName)
            DispatchQueue.main.async { completion(outcome) }
        }
    }

    static func focusTab(ttyName: String) -> TmuxPaneLocator.ReturnOutcome {
        let tmux = tmuxExecutableURL()
        return TmuxPaneLocator.returnToTask(
            ttyName: ttyName,
            run: { arguments in tmux.flatMap { output(of: $0, arguments) } },
            focus: { focusDirectTab(device: "/dev/\($0)") }
        ).outcome
    }

    private static func focusDirectTab(device: String) -> Bool {
        if isRunning("com.apple.Terminal"),
           run(appleTerminalScript(device: device)) {
            return true
        }
        if isRunning("com.googlecode.iterm2"),
           run(iterm2Script(device: device)) {
            return true
        }
        return false
    }

    private static func tmuxExecutableURL() -> URL? {
        ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"]
            .map(URL.init(fileURLWithPath:))
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private static func output(
        of executable: URL, _ arguments: [String], timeout: TimeInterval = 2
    ) -> String? {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while process.isRunning, ProcessInfo.processInfo.systemUptime < deadline {
            usleep(20_000)
        }
        if process.isRunning {
            process.terminate()
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        // readToEnd() returns nil for an empty stream, and `tmux
        // list-clients` legitimately prints nothing when a session is
        // detached. Treating that as failure made the detached-pane path
        // unreachable, which falsified a claim we had already published.
        let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
        return String(data: data, encoding: .utf8)
    }

    private static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(
            withBundleIdentifier: bundleID
        ).isEmpty
    }

    private static func run(_ source: String) -> Bool {
        output(of: URL(fileURLWithPath: "/usr/bin/osascript"), ["-e", source], timeout: 3)?
            .trimmingCharacters(in: .whitespacesAndNewlines) == "true"
    }

    private static func appleTerminalScript(device: String) -> String {
        """
        tell application id "com.apple.Terminal"
            repeat with w in windows
                repeat with t in tabs of w
                    if tty of t is "\(device)" then
                        set selected tab of w to t
                        set index of w to 1
                        activate
                        return tty of selected tab of front window is "\(device)"
                    end if
                end repeat
            end repeat
        end tell
        return false
        """
    }

    private static func iterm2Script(device: String) -> String {
        """
        tell application id "com.googlecode.iterm2"
            repeat with w in windows
                repeat with t in tabs of w
                    repeat with s in sessions of t
                        if tty of s is "\(device)" then
                            tell w to select
                            tell t to select
                            tell s to select
                            activate
                            return tty of current session of current window is "\(device)"
                        end if
                    end repeat
                end repeat
            end repeat
        end tell
        return false
        """
    }
}
