import AppKit
import DebugGateCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?

    func show(store: AppStore, tab: SettingsTab = .general) {
        store.selectedSettingsTab = tab
        if let window {
            window.makeKeyAndOrderFront(nil)
            activateApp()
            return
        }

        let hosting = NSHostingController(rootView: SettingsView(store: store))
        let window = NSWindow(contentViewController: hosting)
        window.title = "DebugGate Settings"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.minSize = NSSize(width: 640, height: 500)
        window.setContentSize(NSSize(width: 720, height: 560))
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window

        window.makeKeyAndOrderFront(nil)
        activateApp()
    }

    private func activateApp() {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

@main
struct DebugGateApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore()
    private let settingsController = SettingsWindowController()

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(store: store) { tab in
                settingsController.show(store: store, tab: tab)
            }
        } label: {
            Image(systemName: store.statusIconName)
                .accessibilityLabel("DebugGate: \(store.statusText)")
        }
        .menuBarExtraStyle(.window)
    }
}
