// [INPUT]: App bundle paths and the update worker's explicit expected installation path
// [OUTPUT]: A pure gate that rejects staging and backup launches before HID starts
// [POS]: Startup boundary shared by ControllerVM, the App delegate, and regression tests.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import Foundation

public enum UpdateLaunchPolicy {
    public static func permits(_ bundle: URL, expectedInstallation: URL? = nil) -> Bool {
        let path = bundle.standardizedFileURL.resolvingSymlinksInPath()
        if let expectedInstallation,
           path != expectedInstallation.standardizedFileURL.resolvingSymlinksInPath() { return false }
        let parts = path.pathComponents
        if parts.contains(where: {
            $0.hasPrefix(".MAGE-update-") || $0.hasPrefix(".MAGE-backup-")
                || $0.hasPrefix("mage-update-") || $0.hasPrefix(".mage-install-")
        }) { return false }
        if let index = parts.firstIndex(of: "UpdateBackups"), index > 0,
           parts[index - 1] == "MAGE Controller" { return false }
        return path.pathExtension != "app" || path.lastPathComponent == "MAGE Controller.app"
    }

    public static func permitsCurrentProcess() -> Bool {
        let arguments = CommandLine.arguments
        var expected: URL?
        if let index = arguments.firstIndex(of: "--expected-installation"),
           arguments.indices.contains(index + 1) {
            expected = URL(fileURLWithPath: arguments[index + 1])
        }
        return permits(Bundle.main.bundleURL, expectedInstallation: expected)
    }
}
