import AppKit
import Darwin
import NetSayacCore
import SwiftUI

private let showDashboardDistributedNotification = Notification.Name("com.netsayac.app.showDashboard")

/// Kernel-enforced single-instance lock using `flock(LOCK_EX | LOCK_NB)`.
/// Prevents two instances (e.g. `dist/NetSayac.app` and `/Applications/NetSayac.app`)
/// from running simultaneously and double-counting traffic.
/// The macOS kernel automatically releases the lock if the process exits or crashes.
final class SingleInstanceLock: @unchecked Sendable {
    static let shared = SingleInstanceLock()
    private var fileDescriptor: Int32 = -1

    /// Attempts to acquire the exclusive lock. Returns `true` if this is the sole instance.
    func acquire() -> Bool {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("NetSayac", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let lockPath = dir.appendingPathComponent("netsayac.lock").path

        let fd = open(lockPath, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { return true }

        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
            self.fileDescriptor = fd
            return true
        } else {
            close(fd)
            return false
        }
    }

    /// Notifies the already-running instance to show its dashboard window (unless launched with `--background`).
    func notifyExistingInstance(showWindow: Bool) {
        if showWindow {
            DistributedNotificationCenter.default().post(
                name: showDashboardDistributedNotification,
                object: nil
            )
        }
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.netsayac.app")
        for app in running where app.processIdentifier != currentPID {
            if showWindow {
                app.activate()
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var openDashboardHandler: (() -> Void)?
    var dashboardVisibilityHandler: ((Bool) -> Void)?
    private var dashboardWindow: NSWindow?
    private let launchedInBackground = CommandLine.arguments.contains("--background")
    private var distributedObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        distributedObserver = DistributedNotificationCenter.default().addObserver(
            forName: showDashboardDistributedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.openDashboardHandler?()
            }
        }

        if launchedInBackground {
            NSApp.setActivationPolicy(.accessory)
        } else {
            NSApp.setActivationPolicy(.regular)
            // Delay slightly so SwiftUI scene registration finishes
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.openDashboardHandler?()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep measuring seamlessly in the Menu Bar when the user closes the dashboard window.
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            openDashboardHandler?()
        }
        return true
    }

    func showDashboardWindow(viewModel: UsageMonitorViewModel) {
        NSApp.setActivationPolicy(.regular)
        viewModel.setDashboardVisible(true)

        if let existing = dashboardWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let contentView = DashboardWindowView(viewModel: viewModel)
        let hostingController = NSHostingController(rootView: contentView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "NetSayaç — İnternet Kullanım Takibi"
        window.titlebarAppearsTransparent = false
        window.contentViewController = hostingController
        window.setFrameAutosaveName("NetSayacDashboardWindow")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()

        self.dashboardWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        // Fully tear down the Dashboard SwiftUI view tree so background CPU/RAM stays near 0%
        dashboardVisibilityHandler?(false)
        if let closingWindow = notification.object as? NSWindow, closingWindow === dashboardWindow {
            closingWindow.contentViewController = nil
            dashboardWindow = nil
        }
        DispatchQueue.main.async {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func windowDidMiniaturize(_ notification: Notification) {
        dashboardVisibilityHandler?(false)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        dashboardVisibilityHandler?(true)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let win = notification.object as? NSWindow, win === dashboardWindow else { return }
        let visible = win.occlusionState.contains(.visible) && !win.isMiniaturized
        dashboardVisibilityHandler?(visible)
    }
}

private struct MenuBarLabelView: View {
    @ObservedObject var state: MenuBarState

    private var iconName: String {
        if !state.isNetworkConnected {
            return "wifi.slash"
        }
        if state.isQuotaExceeded {
            return "exclamationmark.triangle.fill"
        }
        return "network"
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: iconName)
            if !state.title.isEmpty {
                Text(state.title)
                    .monospacedDigit()
            }
        }
    }
}

@main
struct NetSayacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let viewModel: UsageMonitorViewModel

    init() {
        if !SingleInstanceLock.shared.acquire() {
            let launchedInBackground = CommandLine.arguments.contains("--background")
            SingleInstanceLock.shared.notifyExistingInstance(showWindow: !launchedInBackground)
            exit(0)
        }
        self.viewModel = UsageMonitorViewModel()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(viewModel: viewModel) {
                appDelegate.showDashboardWindow(viewModel: viewModel)
            }
            .onAppear {
                wireHandlers()
            }
        } label: {
            MenuBarLabelView(state: viewModel.menuBarState)
                .onAppear {
                    wireHandlers()
                }
        }
        .menuBarExtraStyle(.window)
    }

    private func wireHandlers() {
        let vm = viewModel
        appDelegate.openDashboardHandler = { [weak appDelegate] in
            appDelegate?.showDashboardWindow(viewModel: vm)
        }
        appDelegate.dashboardVisibilityHandler = { visible in
            vm.setDashboardVisible(visible)
        }
    }
}
