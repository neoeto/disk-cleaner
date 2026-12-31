import AppKit
import SwiftUI

final class DiskLensAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var viewModel: AppViewModel?
    private var menuBarController: MenuBarMonitorController?
    private weak var mainWindow: NSWindow?
    private var isQuitting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        isQuitting = true
        return .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(viewModel?.showMenuBarMonitor ?? false)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        }
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if !isQuitting && (viewModel?.showMenuBarMonitor ?? false) {
            sender.orderOut(nil)
            return false
        }
        return true
    }

    @MainActor
    func attach(window: NSWindow, viewModel: AppViewModel) {
        if self.viewModel == nil {
            self.viewModel = viewModel
            viewModel.onRequestTerminateForUpdate = { [weak self] in
                self?.isQuitting = true
                NSApp.terminate(nil)
            }
            self.menuBarController = MenuBarMonitorController(
                viewModel: viewModel,
                onShowMainWindow: { [weak self] in
                    self?.showMainWindow()
                },
                onQuit: { [weak self] in
                    self?.isQuitting = true
                    NSApp.terminate(nil)
                }
            )
        }
        if self.mainWindow !== window {
            self.mainWindow = window
            window.delegate = self
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.styleMask.insert(.fullSizeContentView)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.isMovableByWindowBackground = false
        }
    }

    func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = mainWindow {
            window.makeKeyAndOrderFront(nil)
        } else if let first = NSApp.windows.first {
            mainWindow = first
            first.delegate = self
            first.makeKeyAndOrderFront(nil)
        }
    }
}

private struct WindowBridgeView: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        attachIfNeeded(view: view, coordinator: context.coordinator)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        attachIfNeeded(view: nsView, coordinator: context.coordinator)
    }

    private func attachIfNeeded(view: NSView, coordinator: Coordinator) {
        if let window = view.window {
            if coordinator.attachedWindow === window { return }
            coordinator.attachedWindow = window
            DispatchQueue.main.async {
                onWindow(window)
            }
            return
        }
        DispatchQueue.main.async {
            guard let window = view.window, coordinator.attachedWindow !== window else { return }
            coordinator.attachedWindow = window
            onWindow(window)
        }
    }

    final class Coordinator {
        weak var attachedWindow: NSWindow?
    }
}

@main
struct DiskLensApp: App {
    @NSApplicationDelegateAdaptor(DiskLensAppDelegate.self) private var appDelegate
    @StateObject private var viewModel = AppViewModel()

    var body: some Scene {
        WindowGroup("DiskLens") {
            MainWindowView(viewModel: viewModel)
                .background(WindowBridgeView { window in
                    appDelegate.attach(window: window, viewModel: viewModel)
                })
        }
        .windowStyle(TitleBarWindowStyle())
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) {
                Button("设置...") {
                    viewModel.openSettings()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(after: .appInfo) {
                Button("检查更新...") {
                    viewModel.checkForUpdates(userInitiated: true)
                }
            }
        }
    }
}
