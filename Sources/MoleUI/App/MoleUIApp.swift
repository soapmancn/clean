import AppKit
import MoleUICore
import SwiftUI

@MainActor
public final class MoleAppDelegate: NSObject, NSApplicationDelegate {
    public static var keepMenuBarOnQuit: Bool = true
    public static var forceTerminateRequested: Bool = false
    private var closeObserver: NSObjectProtocol?

    public static func quitCompletely() {
        forceTerminateRequested = true
        NSApp.terminate(nil)
    }

    public static func showMainWindow(openWindowAction: OpenWindowAction) {
        NSApp.setActivationPolicy(.regular)
        if let existing = NSApp.windows.first(where: { $0.identifier?.rawValue.contains("main") == true || $0.title == "Mole" }) {
            existing.makeKeyAndOrderFront(nil)
        } else {
            openWindowAction(id: "main")
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Sync initial appearance after NSApp is fully initialized
        let savedTheme = UserDefaults.standard.string(forKey: "mole_ui_theme") ?? AppColorTheme.dark.rawValue
        let theme = AppColorTheme(rawValue: savedTheme) ?? .dark
        switch theme {
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .system: NSApp.appearance = nil
        }

        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let closedWindow = note.object as? NSWindow else { return }
            Task { @MainActor in
                self?.handleWindowDidClose(closedWindow)
            }
        }
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !Self.keepMenuBarOnQuit
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if Self.forceTerminateRequested || !Self.keepMenuBarOnQuit {
            return .terminateNow
        }
        // Hide main windows and stay resident in the menu bar instead of terminating on Cmd+Q
        for window in sender.windows where isMainAppWindow(window) {
            window.close()
        }
        sender.setActivationPolicy(.accessory)
        return .terminateCancel
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        sender.setActivationPolicy(.regular)
        if !flag {
            for window in sender.windows where isMainAppWindow(window) {
                window.makeKeyAndOrderFront(nil)
                break
            }
        }
        sender.activate(ignoringOtherApps: true)
        return true
    }

    private func handleWindowDidClose(_ closedWindow: NSWindow) {
        guard Self.keepMenuBarOnQuit else { return }
        let remainingMainWindows = NSApp.windows.filter {
            $0 !== closedWindow && $0.isVisible && isMainAppWindow($0)
        }
        if remainingMainWindows.isEmpty {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private func isMainAppWindow(_ window: NSWindow) -> Bool {
        let className = NSStringFromClass(type(of: window))
        if className.contains("StatusBar") || className.contains("MenuBarExtra") {
            return false
        }
        return window.level == .normal
    }
}

@main
public struct MoleUIApp: App {
    @NSApplicationDelegateAdaptor(MoleAppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState()
    @Environment(\.openWindow) private var openWindow

    public init() {
        NSApplication.shared.setActivationPolicy(.regular)
    }

    public var body: some Scene {
        WindowGroup("Mole", id: "main") {
            MainWindowView()
                .environmentObject(appState)
                .frame(minWidth: 960, minHeight: 620)
                .background(WindowGlassConfigurator())
                .preferredColorScheme(appState.preferredColorScheme)
                .onAppear {
                    appState.applyAppearance()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1120, height: 740)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置与白名单...") {
                    appState.showSettingsSheet = true
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }

        MenuBarExtra {
            MenuBarHUDView(
                appState: appState,
                monitor: appState.systemMonitor,
                openMainWindow: {
                    MoleAppDelegate.showMainWindow(openWindowAction: openWindow)
                },
                quitCompletely: {
                    MoleAppDelegate.quitCompletely()
                }
            )
            .preferredColorScheme(appState.preferredColorScheme)
        } label: {
            MenuBarLabelView(appState: appState, monitor: appState.systemMonitor)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
private struct MenuBarLabelView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var monitor: SystemMonitorViewModel

    var body: some View {
        let hasAnyItem = appState.menuBarShowCPU ||
            appState.menuBarShowMemory ||
            appState.menuBarShowDisk ||
            appState.menuBarShowTemperature ||
            appState.menuBarShowNetwork

        if appState.showMenuBarLiveText && hasAnyItem {
            Image(nsImage: MenuBarStatusRenderer.render(appState: appState, snapshot: monitor.snapshot))
        } else {
            Image(systemName: "sparkles")
        }
    }
}
