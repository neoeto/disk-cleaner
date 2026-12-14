import AppKit
import Combine
import DiskCore
import Foundation

@MainActor
final class MenuBarMonitorController: NSObject {
    private let viewModel: AppViewModel
    private let onShowMainWindow: () -> Void
    private let onQuit: () -> Void

    private var statusItem: NSStatusItem?
    private var timer: Timer?
    private var cancellables = Set<AnyCancellable>()

    init(
        viewModel: AppViewModel,
        onShowMainWindow: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.onShowMainWindow = onShowMainWindow
        self.onQuit = onQuit
        super.init()

        viewModel.$showMenuBarMonitor
            .removeDuplicates()
            .sink { [weak self] enabled in
                self?.setEnabled(enabled)
            }
            .store(in: &cancellables)

        viewModel.$lowSpaceThresholdGB
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.refreshStatusBar()
            }
            .store(in: &cancellables)

        viewModel.$volumes
            .sink { [weak self] _ in
                self?.refreshStatusBar()
            }
            .store(in: &cancellables)

        viewModel.$availableUpdate
            .sink { [weak self] _ in
                self?.refreshStatusBar()
            }
            .store(in: &cancellables)

        setEnabled(viewModel.showMenuBarMonitor)
    }

    private func setEnabled(_ enabled: Bool) {
        if enabled {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                statusItem = item
            }
            if timer == nil {
                timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
                    Task { @MainActor in
                        self?.viewModel.refreshVolumes()
                        self?.refreshStatusBar()
                    }
                }
            }
            refreshStatusBar()
        } else {
            timer?.invalidate()
            timer = nil
            if let existing = statusItem {
                NSStatusBar.system.removeStatusItem(existing)
                statusItem = nil
            }
        }
    }

    func refreshStatusBar() {
        guard let item = statusItem else { return }

        let primary = viewModel.primaryVolume
        let availableBytes = primary?.availableBytes ?? 0
        let thresholdBytes = Int64(viewModel.lowSpaceThresholdGB) * 1_000_000_000
        let isLowSpace = primary != nil && availableBytes < thresholdBytes

        if let button = item.button {
            let symbolName = isLowSpace ? "exclamationmark.triangle" : "internaldrive"
            if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "DiskLens") {
                image.isTemplate = true
                button.image = image
                button.imagePosition = .imageLeading
            }
            let spaceStr = primary.map { ByteFormatting.format($0.availableBytes) } ?? "DiskLens"
            button.title = isLowSpace ? " \(spaceStr) !" : " \(spaceStr)"
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        }

        let menu = NSMenu()

        if let update = viewModel.availableUpdate {
            let updateItem = NSMenuItem(
                title: "发现新版本 \(update.tagName) — 点击查看更新",
                action: #selector(handleOpenUpdate),
                keyEquivalent: ""
            )
            updateItem.target = self
            menu.addItem(updateItem)
            menu.addItem(.separator())
        }

        if isLowSpace, let primary = primary {
            let warn = NSMenuItem(
                title: "磁盘空间低于 \(viewModel.lowSpaceThresholdGB) GB（仅剩 \(ByteFormatting.format(primary.availableBytes))）",
                action: #selector(handleSmartClean),
                keyEquivalent: ""
            )
            warn.target = self
            menu.addItem(warn)
            menu.addItem(.separator())
        }

        for vol in viewModel.volumes {
            let line = "\(vol.name) — 剩 \(ByteFormatting.format(vol.availableBytes)) / 共 \(ByteFormatting.format(vol.totalBytes))"
            let volItem = NSMenuItem(title: line, action: #selector(handleOpenVolume(_:)), keyEquivalent: "")
            volItem.representedObject = vol.mountURL
            volItem.target = self
            menu.addItem(volItem)
        }

        menu.addItem(.separator())

        let openMain = NSMenuItem(title: "打开 DiskLens 主窗口", action: #selector(handleShowMain), keyEquivalent: "")
        openMain.target = self
        menu.addItem(openMain)

        let openSmartClean = NSMenuItem(title: "扫描可清理垃圾", action: #selector(handleSmartClean), keyEquivalent: "")
        openSmartClean.target = self
        menu.addItem(openSmartClean)

        let openDuplicates = NSMenuItem(title: "重复文件查重", action: #selector(handleDuplicates), keyEquivalent: "")
        openDuplicates.target = self
        menu.addItem(openDuplicates)

        menu.addItem(.separator())

        let checkUpdates = NSMenuItem(title: "检查更新...", action: #selector(handleCheckUpdates), keyEquivalent: "")
        checkUpdates.target = self
        menu.addItem(checkUpdates)

        let settings = NSMenuItem(title: "偏好设置...", action: #selector(handleSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        let quit = NSMenuItem(title: "退出 DiskLens", action: #selector(handleQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        item.menu = menu
    }

    @objc private func handleShowMain() {
        onShowMainWindow()
    }

    @objc private func handleSmartClean() {
        onShowMainWindow()
        viewModel.selectedTab = .smartClean
        viewModel.scanJunk()
    }

    @objc private func handleDuplicates() {
        onShowMainWindow()
        viewModel.selectedTab = .duplicates
    }

    @objc private func handleOpenVolume(_ sender: NSMenuItem) {
        onShowMainWindow()
        if let url = sender.representedObject as? URL {
            viewModel.startScan(url: url)
        }
    }

    @objc private func handleSettings() {
        onShowMainWindow()
        viewModel.showSettingsSheet = true
    }

    @objc private func handleOpenUpdate() {
        onShowMainWindow()
        viewModel.activeSheet = .update
    }

    @objc private func handleCheckUpdates() {
        onShowMainWindow()
        viewModel.checkForUpdates(userInitiated: true)
    }

    @objc private func handleQuit() {
        onQuit()
    }
}
