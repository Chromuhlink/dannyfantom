import Foundation

struct InstallerError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Installs / removes the privileged helper under /Library using the
/// standard macOS administrator authorization prompt (via osascript).
enum HelperInstaller {
    static let label = "local.dannyfantom.helper"
    static let helperInstallPath = "/Library/PrivilegedHelperTools/local.dannyfantom.helper"
    static let plistInstallPath = "/Library/LaunchDaemons/local.dannyfantom.helper.plist"
    static let logPath = "/var/log/local.dannyfantom.helper.log"

    static var helperBinaryInstalled: Bool {
        FileManager.default.fileExists(atPath: helperInstallPath)
    }

    static func install() throws {
        guard let resourceURL = Bundle.main.resourceURL else {
            throw InstallerError(message: "Cannot locate app resources.")
        }
        let helperSource = resourceURL.appendingPathComponent("local.dannyfantom.helper")
        let plistSource = resourceURL.appendingPathComponent("local.dannyfantom.helper.plist")
        guard FileManager.default.isExecutableFile(atPath: helperSource.path),
              FileManager.default.fileExists(atPath: plistSource.path) else {
            throw InstallerError(message: "Helper files are missing from the app bundle. Rebuild the app.")
        }

        let script = """
        #!/bin/sh
        set -e
        # Remove the legacy helper from the earlier "Fan Control Local" build.
        /bin/launchctl bootout system/local.fancontrol.helper >/dev/null 2>&1 || true
        /bin/rm -f /Library/PrivilegedHelperTools/local.fancontrol.helper /Library/LaunchDaemons/local.fancontrol.helper.plist /var/run/local.fancontrol.sock
        /bin/mkdir -p /Library/PrivilegedHelperTools
        /bin/cp -f \(shellQuote(helperSource.path)) \(helperInstallPath)
        /usr/sbin/chown root:wheel \(helperInstallPath)
        /bin/chmod 755 \(helperInstallPath)
        /bin/cp -f \(shellQuote(plistSource.path)) \(plistInstallPath)
        /usr/sbin/chown root:wheel \(plistInstallPath)
        /bin/chmod 644 \(plistInstallPath)
        /bin/launchctl bootout system/\(label) >/dev/null 2>&1 || true
        /bin/sleep 0.4
        if ! /bin/launchctl bootstrap system \(plistInstallPath); then
            /bin/launchctl bootout system/\(label) >/dev/null 2>&1 || true
            /bin/sleep 0.6
            /bin/launchctl bootstrap system \(plistInstallPath)
        fi
        exit 0
        """
        try runPrivilegedScript(script)

        let deadline = Date().addingTimeInterval(4.0)
        while Date() < deadline {
            if HelperClient.isAvailable() {
                return
            }
            usleep(150_000)
        }
        throw InstallerError(message: "Helper was installed but is not responding. Check \(logPath).")
    }

    static func uninstall() throws {
        let script = """
        #!/bin/sh
        /bin/launchctl bootout system/\(label) >/dev/null 2>&1 || true
        /bin/rm -f \(helperInstallPath) \(plistInstallPath)
        /bin/rm -f /var/run/local.dannyfantom.sock
        exit 0
        """
        try runPrivilegedScript(script)
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func runPrivilegedScript(_ script: String) throws {
        let tmpURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("dannyfantom-install-\(UUID().uuidString).sh")
        try script.write(to: tmpURL, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tmpURL.path)
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        let scriptPath = tmpURL.path
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let appleScript = "do shell script \"/bin/sh '\(scriptPath)'\" with administrator privileges"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", appleScript]
        let errPipe = Pipe()
        process.standardError = errPipe
        process.standardOutput = Pipe()

        do {
            try process.run()
        } catch {
            throw InstallerError(message: "Could not start installer: \(error.localizedDescription)")
        }
        process.waitUntilExit()

        if process.terminationStatus != 0 {
            let data = errPipe.fileHandleForReading.readDataToEndOfFile()
            let message = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let lower = message.lowercased()
            if message.contains("-128") || lower.contains("cancel") || lower.contains("user canceled") {
                throw InstallerError(message: "Installation canceled.")
            }
            throw InstallerError(message: message.isEmpty
                                 ? "Installer failed (exit \(process.terminationStatus))."
                                 : message)
        }
    }
}
