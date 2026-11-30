import AppKit
import STalkCore
import STalkKit
import STalkPackages

/// Hooks the Packages window into the IDE: File ▸ Packages… and double-clicks on the Packages section of the
/// project outline. Linked by the IDE only (the distribution runner does not fetch packages).
@MainActor
public enum STalkPackagesUI {
    /// Makes the fetcher of an operation (tests substitute one); nil: `STPackageFetcher` with `cacheDirectory`.
    public static var fetcherFactory: ((STPackageCancellation) -> STPackageFetching)?
    /// Download cache (nil: `STALK_PACKAGE_CACHE` or `~/Library/Caches/s-talk/packages`).
    public static var cacheDirectory: String?

    public static func install() {
        STalk.shared.packagesWindowOpener = { pw, name in
            MainActor.assumeIsolated { _ = PackagesWindowController.show(for: pw, select: name) }
        }
        installMenuItem()
    }

    /// File ▸ Packages…, after the other project commands.
    static func installMenuItem() {
        guard let file = NSApp.mainMenu?.item(withTitle: "File")?.submenu, file.item(withTitle: "Packages…") == nil else { return }
        let item = NSMenuItem(title: "Packages…", action: #selector(MenuTarget.showPackages(_:)), keyEquivalent: "")
        item.target = MenuTarget.shared
        var at = file.indexOfItem(withTitle: "Export as Application…")
        if at < 0 { at = file.indexOfItem(withTitle: "Open Project…") }
        file.insertItem(item, at: at >= 0 ? at + 1 : file.numberOfItems)
    }

    /// The project of the front window (a project window or its Packages window), else the only open project.
    public static func frontProject() -> ProjectWindowController? {
        let all = STalk.shared.projectWindows
        if let key = all.first(where: { $0.window?.isKeyWindow == true || $0.window?.isMainWindow == true }) { return key }
        if let pk = NSApp.keyWindow?.windowController as? PackagesWindowController ?? NSApp.mainWindow?.windowController as? PackagesWindowController,
           let pw = pk.projectWindow { return pw }
        return all.count == 1 ? all[0] : nil
    }

    final class MenuTarget: NSObject, NSMenuItemValidation {
        static let shared = MenuTarget()
        @objc func showPackages(_ sender: Any?) {
            MainActor.assumeIsolated {
                guard let pw = STalkPackagesUI.frontProject() else { NSSound.beep(); return }
                PackagesWindowController.show(for: pw, select: nil)
            }
        }
        func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { MainActor.assumeIsolated { STalkPackagesUI.frontProject() != nil } }
    }
}
