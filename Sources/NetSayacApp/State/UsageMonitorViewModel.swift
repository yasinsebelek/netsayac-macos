import AppKit
import Combine
import Foundation
import NetSayacCore
import Network
import UniformTypeIdentifiers

/// Ultra-lightweight state observed ONLY by the macOS Menu Bar label.
/// Only notifies SwiftUI when the visible menu bar string or icon state actually changes.
@MainActor
final class MenuBarState: ObservableObject {
    @Published private(set) var title: String = ""
    @Published private(set) var isQuotaExceeded: Bool = false
    @Published private(set) var isNetworkConnected: Bool = true

    func update(title newTitle: String, isQuotaExceeded newExceeded: Bool, isNetworkConnected newConnected: Bool) {
        if title != newTitle {
            title = newTitle
        }
        if isQuotaExceeded != newExceeded {
            isQuotaExceeded = newExceeded
        }
        if isNetworkConnected != newConnected {
            isNetworkConnected = newConnected
        }
    }
}

/// Decoupled 1-second live speed state observed ONLY by small live-speed widgets (Canvas sparkline & speed pills).
/// Keeps heavy views like `ChartsView` and `AppsUsageView` completely isolated from 1-second speed ticks!
@MainActor
final class LiveTrafficState: ObservableObject {
    private(set) var currentDownloadSpeed: Double = 0
    private(set) var currentUploadSpeed: Double = 0
    private(set) var liveSamples: [LiveSpeedSample] = []

    init() {
        let now = Date()
        self.liveSamples = (0..<30).map { idx in
            LiveSpeedSample(
                timestamp: now.addingTimeInterval(Double(idx - 30)),
                downloadBytesPerSec: 0,
                uploadBytesPerSec: 0
            )
        }
    }

    func recordSample(timestamp: Date, download: Double, upload: Double, notify: Bool) {
        currentDownloadSpeed = download
        currentUploadSpeed = upload
        liveSamples.append(
            LiveSpeedSample(
                timestamp: timestamp,
                downloadBytesPerSec: download,
                uploadBytesPerSec: upload
            )
        )
        if liveSamples.count > 60 {
            liveSamples.removeFirst(liveSamples.count - 60)
        }
        if notify {
            objectWillChange.send()
        }
    }
}

@MainActor
final class UsageMonitorViewModel: ObservableObject {
    let menuBarState = MenuBarState()
    let liveTrafficState = LiveTrafficState()

    // MARK: - Live Metrics (convenience accessors backed by liveTrafficState)
    var currentDownloadSpeed: Double { liveTrafficState.currentDownloadSpeed }
    var currentUploadSpeed: Double { liveTrafficState.currentUploadSpeed }
    var liveSamples: [LiveSpeedSample] { liveTrafficState.liveSamples }
    private(set) var availableInterfaces: [InterfaceSnapshot] = []
    private(set) var activeInterfaceSummary: String = "Algılanıyor..."
    private(set) var isNetworkConnected: Bool = true

    // MARK: - Usage Data
    private(set) var todayUsage = DailyUsageRecord(dateKey: DateKeyFormatter.dayKey(for: Date()), bytesIn: 0, bytesOut: 0)
    var selectedMonthOffset: Int = 0 {
        didSet {
            guard selectedMonthOffset != oldValue else { return }
            reloadSelectedPeriodData()
        }
    }
    private(set) var selectedPeriod: BillingPeriod = DateKeyFormatter.billingPeriod()
    private(set) var periodDailyRecords: [DailyUsageRecord] = []
    private(set) var periodDownloadBytes: UInt64 = 0
    private(set) var periodUploadBytes: UInt64 = 0
    private(set) var monthlyHistory: [MonthlyUsageRecord] = []
    private(set) var todayAppUsage: [AppUsageRecord] = []
    private(set) var periodAppUsage: [AppUsageRecord] = []
    private(set) var allTimeTotals: (bytesIn: UInt64, bytesOut: UInt64, trackedDays: Int) = (0, 0, 0)

    // MARK: - Settings & System State
    private(set) var settings: AppSettings = .default
    private(set) var isLaunchAtLoginEnabled: Bool = false
    private(set) var isNettopActive: Bool = false
    private(set) var nettopStatusText: String = "Kapalı (Ayarlar'dan açılabilir)"
    private(set) var statusMessage: String?

    // MARK: - Visibility Tracking
    private var isDashboardVisible: Bool = false
    private var isPopoverVisible: Bool = false
    private var isAnyUIVisible: Bool { isDashboardVisible || isPopoverVisible }

    // MARK: - Computed Quota & Recommendations
    var periodTotalBytes: UInt64 {
        periodDownloadBytes &+ periodUploadBytes
    }

    var quotaBytes: UInt64 {
        settings.monthlyQuotaBytes
    }

    var quotaProgress: Double {
        guard quotaBytes > 0 else { return 0 }
        return Double(periodTotalBytes) / Double(quotaBytes)
    }

    var remainingQuotaBytes: Int64 {
        Int64(min(quotaBytes, UInt64(Int64.max))) - Int64(min(periodTotalBytes, UInt64(Int64.max)))
    }

    var isQuotaExceeded: Bool {
        periodTotalBytes > quotaBytes
    }

    var dailyRemainingAllowanceBytes: UInt64 {
        guard selectedPeriod.isCurrentPeriod, remainingQuotaBytes > 0 else { return 0 }
        let daysLeft = max(selectedPeriod.remainingDays + 1, 1)
        return UInt64(remainingQuotaBytes) / UInt64(daysLeft)
    }

    var activeDaysInPeriod: Int {
        periodDailyRecords.filter { $0.totalBytes > 0 }.count
    }

    var packageRecommendation: PackageRecommendation {
        ByteFormatting.recommendPackage(
            usedBytes: periodTotalBytes,
            period: selectedPeriod,
            activeDaysWithData: activeDaysInPeriod,
            standard: settings.unitStandard
        )
    }

    private var currentPeriodTotalBytesForMenuBar: UInt64 = 0
    private var currentPeriodQuotaRatio: Double {
        guard quotaBytes > 0 else { return 0 }
        return Double(currentPeriodTotalBytesForMenuBar) / Double(quotaBytes)
    }

    // MARK: - Internal Services & Buffers
    let database: UsageDatabase
    private let interfaceReader: KernelInterfaceReader
    private let notificationService = NotificationService()
    private var processMonitor: ProcessMonitorService?
    private let pathMonitor = NWPathMonitor()
    private let pathMonitorQueue = DispatchQueue(label: "com.netsayac.pathmonitor", qos: .background)

    private var checkpoints: [String: InterfaceCheckpoint] = [:]
    private var pendingDateKey: String = DateKeyFormatter.dayKey(for: Date())
    private var pendingDeltaIn: UInt64 = 0
    private var pendingDeltaOut: UInt64 = 0
    private var pendingPerInterface: [String: (bytesIn: UInt64, bytesOut: UInt64)] = [:]
    private var lastTickTimestamp: Date = Date()
    private var lastFlushTimestamp: Date = Date()
    private var lastMainUINotifyTimestamp: Date = Date()
    private var lastSecondaryRefreshTimestamp: Date = Date()
    private var hasUnpublishedTrafficChanges: Bool = false
    private var currentPollInterval: TimeInterval? = nil
    private var pollTimer: DispatchSourceTimer?
    private var workspaceObservers: [NSObjectProtocol] = []

    init() {
        do {
            self.database = try UsageDatabase()
        } catch {
            let fallback = FileManager.default.temporaryDirectory.appendingPathComponent("NetSayac/usage.sqlite")
            self.database = try! UsageDatabase(url: fallback)
        }
        self.interfaceReader = KernelInterfaceReader()

        if let loadedSettings = try? database.loadSettings() {
            self.settings = loadedSettings
        }
        if let loadedCheckpoints = try? database.loadInterfaceCheckpoints() {
            self.checkpoints = loadedCheckpoints
        }
        self.isLaunchAtLoginEnabled = LaunchAgentManager.isEnabled()

        notificationService.requestPermissionIfNeeded()
        performInitialKernelSync()
        reloadAllData()
        updateMenuBarState()
        checkAndRunAutoCSVExport()
        startNetworkPathMonitoring()
        reconfigureTimerIfNeeded(force: true)
        syncProcessMonitorState()
        registerSystemLifecycleObservers()
    }

    // MARK: - UI Visibility Hooks

    func setDashboardVisible(_ visible: Bool) {
        guard isDashboardVisible != visible else { return }
        isDashboardVisible = visible
        if visible {
            syncKernelNowAndFlush(notifyUI: false)
            reloadAllData()
        } else {
            // Capture final bytes right as user closes window before switching to low-frequency background timer
            syncKernelNowAndFlush(notifyUI: false)
        }
        reconfigureTimerIfNeeded()
    }

    func setPopoverVisible(_ visible: Bool) {
        guard isPopoverVisible != visible else { return }
        isPopoverVisible = visible
        if visible {
            syncKernelNowAndFlush(notifyUI: false)
            reloadAppUsage()
            objectWillChange.send()
        }
        reconfigureTimerIfNeeded()
    }

    // MARK: - Network Reachability (Pause Completely When Wi-Fi / Network Is Off)

    private func startNetworkPathMonitoring() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let connected = (path.status == .satisfied)
            Task { @MainActor [weak self] in
                self?.handleNetworkReachabilityChange(connected: connected)
            }
        }
        pathMonitor.start(queue: pathMonitorQueue)
    }

    private func handleNetworkReachabilityChange(connected: Bool) {
        let changed = (isNetworkConnected != connected)
        isNetworkConnected = connected

        if !connected {
            // Wi-Fi / network just turned off:
            // 1. Immediately capture final kernel bytes & flush to SQLite BEFORE pausing timer!
            syncKernelNowAndFlush(notifyUI: false)
            liveTrafficState.recordSample(timestamp: Date(), download: 0, upload: 0, notify: isAnyUIVisible)
        } else if changed {
            // Wi-Fi / network came back online:
            // Reconcile kernel counters cleanly (handles driver reset or continuation seamlessly)
            syncKernelNowAndFlush(notifyUI: false)
        }

        reconfigureTimerIfNeeded()
        syncProcessMonitorState()
        updateMenuBarState()
        if isAnyUIVisible {
            objectWillChange.send()
        }
    }

    // MARK: - Optional Per-App Process Monitor (`nettop`)

    private func syncProcessMonitorState() {
        let shouldRun = settings.perAppMonitoringEnabled && isNetworkConnected
        if shouldRun {
            if processMonitor == nil {
                let monitor = ProcessMonitorService(
                    onDeltas: { [weak self] records in
                        Task { @MainActor [weak self] in
                            self?.handleAppDeltas(records)
                        }
                    },
                    onStatusChange: { [weak self] active, message in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.isNettopActive = active
                            self.nettopStatusText = message
                            if self.isAnyUIVisible {
                                self.objectWillChange.send()
                            }
                        }
                    }
                )
                self.processMonitor = monitor
                monitor.start()
            } else {
                processMonitor?.start()
            }
        } else {
            processMonitor?.stop()
            isNettopActive = false
            nettopStatusText = settings.perAppMonitoringEnabled
                ? "Ağ bekleniyor (duraklatıldı)"
                : "Kapalı (Ayarlar'dan açılabilir)"
        }
    }

    // MARK: - Lifecycle & Adaptive Polling

    private func performInitialKernelSync() {
        let now = Date()
        let snapshots = interfaceReader.readInterfaceSnapshots()
        let bootTime = interfaceReader.readSystemBootTime()
        let todayKey = DateKeyFormatter.dayKey(for: now)

        let (delta, updatedCheckpoints) = DeltaCalculator.computeDelta(
            snapshots: snapshots,
            previousCheckpoints: checkpoints,
            currentBootTimeSec: bootTime,
            settings: settings,
            now: now
        )

        self.checkpoints = updatedCheckpoints
        self.availableInterfaces = snapshots
        self.updateActiveInterfaceSummary(snapshots)
        self.pendingDateKey = todayKey
        self.lastTickTimestamp = now
        self.lastFlushTimestamp = now

        try? database.recordTrafficDelta(
            dateKey: todayKey,
            delta: delta,
            checkpoints: updatedCheckpoints,
            now: now
        )
    }

    /// Reads 64-bit kernel counters immediately and flushes everything atomically to SQLite.
    /// Called before Wi-Fi disconnect, sleep, power-off, termination, CSV export, and dashboard open.
    func syncKernelNowAndFlush(notifyUI: Bool = true) {
        let now = Date()
        let snapshots = interfaceReader.readInterfaceSnapshots()
        let bootTime = interfaceReader.readSystemBootTime()
        handleKernelTick(snapshots: snapshots, bootTime: bootTime, now: now, forceFlush: true, suppressLiveSpeed: true)
        if notifyUI && isAnyUIVisible {
            objectWillChange.send()
        }
    }

    /// Computes desired timer interval:
    /// - Offline & UI hidden -> `nil` (STOP timer completely: 0 wakeups, 0.0% CPU!)
    /// - UI visible -> `1.0s` (smooth live Canvas graph)
    /// - Background + connected + MenuBar liveSpeed -> `2.0s`
    /// - Background + connected + MenuBar monthlyUsage/iconOnly -> `settings.backgroundPollingIntervalSec` (default `60s`)
    private func desiredTimerInterval() -> TimeInterval? {
        if isAnyUIVisible {
            return isNetworkConnected ? 1.0 : nil
        }
        guard isNetworkConnected else {
            return nil
        }
        if settings.menuBarDisplayMode == .liveSpeed {
            return 2.0
        }
        return TimeInterval(min(max(settings.backgroundPollingIntervalSec, 5), 600))
    }

    private func reconfigureTimerIfNeeded(force: Bool = false) {
        let desired = desiredTimerInterval()
        guard force || desired != currentPollInterval else { return }
        currentPollInterval = desired

        pollTimer?.cancel()
        pollTimer = nil

        guard let interval = desired else {
            // Completely paused while offline & UI hidden: 0 wakeups, 0.0% CPU!
            return
        }

        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        let leeway: DispatchTimeInterval
        if interval <= 1.0 {
            leeway = .milliseconds(100)
        } else if interval <= 5.0 {
            leeway = .milliseconds(500)
        } else {
            leeway = .seconds(2)
        }

        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: leeway)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let snapshots = self.interfaceReader.readInterfaceSnapshots()
            let bootTime = self.interfaceReader.readSystemBootTime()
            let now = Date()
            Task { @MainActor [weak self] in
                self?.handleKernelTick(snapshots: snapshots, bootTime: bootTime, now: now)
            }
        }
        timer.resume()
        self.pollTimer = timer
    }

    private func handleKernelTick(
        snapshots: [InterfaceSnapshot],
        bootTime: Int64,
        now: Date,
        forceFlush: Bool = false,
        suppressLiveSpeed: Bool = false
    ) {
        let elapsed = max(now.timeIntervalSince(lastTickTimestamp), 0.25)
        lastTickTimestamp = now

        let currentDayKey = DateKeyFormatter.dayKey(for: now)

        if currentDayKey != pendingDateKey {
            flushPendingTrafficToDatabase(now: now)
            pendingDateKey = currentDayKey
            reloadAllData()
            checkAndRunAutoCSVExport()
        }

        let (delta, updatedCheckpoints) = DeltaCalculator.computeDelta(
            snapshots: snapshots,
            previousCheckpoints: checkpoints,
            currentBootTimeSec: bootTime,
            settings: settings,
            now: now
        )

        self.checkpoints = updatedCheckpoints

        if isDashboardVisible || availableInterfaces.count != snapshots.count {
            self.availableInterfaces = snapshots
            self.updateActiveInterfaceSummary(snapshots)
        }

        let downSpeed: Double
        let upSpeed: Double
        if suppressLiveSpeed || elapsed > 6.0 {
            downSpeed = 0
            upSpeed = 0
        } else {
            downSpeed = Double(delta.bytesIn) / elapsed
            upSpeed = Double(delta.bytesOut) / elapsed
        }

        liveTrafficState.recordSample(
            timestamp: now,
            download: downSpeed,
            upload: upSpeed,
            notify: isAnyUIVisible && !suppressLiveSpeed
        )

        if delta.bytesIn > 0 || delta.bytesOut > 0 {
            pendingDeltaIn &+= delta.bytesIn
            pendingDeltaOut &+= delta.bytesOut
            for (ifName, counts) in delta.perInterface {
                let prev = pendingPerInterface[ifName] ?? (0, 0)
                pendingPerInterface[ifName] = (prev.bytesIn &+ counts.bytesIn, prev.bytesOut &+ counts.bytesOut)
            }

            todayUsage = DailyUsageRecord(
                dateKey: currentDayKey,
                bytesIn: todayUsage.bytesIn &+ delta.bytesIn,
                bytesOut: todayUsage.bytesOut &+ delta.bytesOut
            )
            currentPeriodTotalBytesForMenuBar &+= delta.totalBytes

            if selectedMonthOffset == 0 {
                periodDownloadBytes &+= delta.bytesIn
                periodUploadBytes &+= delta.bytesOut
                if let idx = periodDailyRecords.firstIndex(where: { $0.dateKey == currentDayKey }) {
                    periodDailyRecords[idx] = todayUsage
                }
            }
            hasUnpublishedTrafficChanges = true
        }

        updateMenuBarState()

        // Flush to SQLite immediately on forced sync, reboot, or every >= 15 seconds (so every 60s background tick persists immediately!)
        if forceFlush || delta.didDetectReboot || now.timeIntervalSince(lastFlushTimestamp) >= 15.0 {
            flushPendingTrafficToDatabase(now: now)
            checkQuotaAlerts()
        }

        // Heavy views (KPI cards, Quota Ring, ChartsView) refresh at most every 5 seconds when visible!
        if isAnyUIVisible && hasUnpublishedTrafficChanges && now.timeIntervalSince(lastMainUINotifyTimestamp) >= 5.0 {
            lastMainUINotifyTimestamp = now
            hasUnpublishedTrafficChanges = false
            if isDashboardVisible && now.timeIntervalSince(lastSecondaryRefreshTimestamp) >= 30.0 {
                refreshSecondarySummaries(notify: false)
            }
            objectWillChange.send()
        }
    }

    private func updateMenuBarState() {
        let newTitle: String
        switch settings.menuBarDisplayMode {
        case .liveSpeed:
            if !isNetworkConnected {
                newTitle = "Ağ Yok"
            } else {
                let down = ByteFormatting.formatCompactSpeed(currentDownloadSpeed, standard: settings.unitStandard)
                let up = ByteFormatting.formatCompactSpeed(currentUploadSpeed, standard: settings.unitStandard)
                newTitle = "↓\(down) ↑\(up)"
            }
        case .monthlyUsage:
            let gb = ByteFormatting.formatAlwaysGB(currentPeriodTotalBytesForMenuBar, standard: settings.unitStandard, fractionDigits: 1)
            let pct = Int(min(currentPeriodQuotaRatio * 100, 999).rounded())
            newTitle = "\(gb) (%\(pct))"
        case .iconOnly:
            newTitle = ""
        }
        menuBarState.update(
            title: newTitle,
            isQuotaExceeded: currentPeriodTotalBytesForMenuBar > quotaBytes,
            isNetworkConnected: isNetworkConnected
        )
    }

    private func handleAppDeltas(_ records: [AppUsageRecord]) {
        let dayKey = DateKeyFormatter.dayKey(for: Date())
        try? database.recordAppDeltas(dateKey: dayKey, records: records)
        if isAnyUIVisible {
            reloadAppUsage()
            objectWillChange.send()
        }
    }

    func flushPendingTrafficToDatabase(now: Date = Date()) {
        lastFlushTimestamp = now
        let delta = TrafficDelta(
            bytesIn: pendingDeltaIn,
            bytesOut: pendingDeltaOut,
            perInterface: pendingPerInterface,
            didDetectReboot: false
        )
        pendingDeltaIn = 0
        pendingDeltaOut = 0
        pendingPerInterface.removeAll(keepingCapacity: true)

        try? database.recordTrafficDelta(
            dateKey: pendingDateKey,
            delta: delta,
            checkpoints: checkpoints,
            now: now
        )
    }

    func prepareForTermination() {
        syncKernelNowAndFlush(notifyUI: false)
        database.flushToDisk()
        pollTimer?.cancel()
        pollTimer = nil
        pathMonitor.cancel()
        processMonitor?.stop()
    }

    private func registerSystemLifecycleObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        let appCenter = NotificationCenter.default

        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    // Capture final kernel bytes right before sleep so 1-minute interval never loses a byte!
                    self?.syncKernelNowAndFlush(notifyUI: false)
                    self?.database.flushToDisk()
                }
            }
        )

        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.syncKernelNowAndFlush(notifyUI: false)
                    if self.settings.perAppMonitoringEnabled && self.isNetworkConnected {
                        self.processMonitor?.restartAfterWake()
                    }
                    self.reloadAllData()
                }
            }
        )

        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.prepareForTermination()
                }
            }
        )

        workspaceObservers.append(
            appCenter.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.prepareForTermination()
                }
            }
        )
    }

    // MARK: - Data Reloading

    func reloadAllData() {
        let todayKey = DateKeyFormatter.dayKey(for: Date())
        if let fetchedToday = try? database.fetchDailyUsage(for: todayKey) {
            self.todayUsage = DailyUsageRecord(
                dateKey: todayKey,
                bytesIn: fetchedToday.bytesIn &+ (pendingDateKey == todayKey ? pendingDeltaIn : 0),
                bytesOut: fetchedToday.bytesOut &+ (pendingDateKey == todayKey ? pendingDeltaOut : 0)
            )
        }
        reloadSelectedPeriodData(notify: false)
        refreshSecondarySummaries(notify: false)
        updateMenuBarState()
        objectWillChange.send()
    }

    func reloadSelectedPeriodData(notify: Bool = true) {
        let now = Date()
        let period = DateKeyFormatter.billingPeriod(
            for: now,
            cycleStartDay: settings.billingCycleStartDay,
            monthOffset: selectedMonthOffset
        )
        self.selectedPeriod = period

        let rawDays = (try? database.fetchDailyUsage(from: period.startDateKey, to: period.endDateKey)) ?? []
        var byDate = Dictionary(uniqueKeysWithValues: rawDays.map { ($0.dateKey, $0) })

        if period.startDateKey <= pendingDateKey && pendingDateKey <= period.endDateKey {
            let existing = byDate[pendingDateKey] ?? DailyUsageRecord(dateKey: pendingDateKey, bytesIn: 0, bytesOut: 0)
            byDate[pendingDateKey] = DailyUsageRecord(
                dateKey: pendingDateKey,
                bytesIn: existing.bytesIn &+ pendingDeltaIn,
                bytesOut: existing.bytesOut &+ pendingDeltaOut
            )
        }

        let allKeys = DateKeyFormatter.allDayKeys(in: period)
        let fullSeries = allKeys.map { key in
            byDate[key] ?? DailyUsageRecord(dateKey: key, bytesIn: 0, bytesOut: 0)
        }

        self.periodDailyRecords = fullSeries
        self.periodDownloadBytes = fullSeries.reduce(UInt64(0)) { $0 &+ $1.bytesIn }
        self.periodUploadBytes = fullSeries.reduce(UInt64(0)) { $0 &+ $1.bytesOut }

        if selectedMonthOffset == 0 {
            self.currentPeriodTotalBytesForMenuBar = self.periodDownloadBytes &+ self.periodUploadBytes
        } else {
            let currentPeriod = DateKeyFormatter.billingPeriod(for: now, cycleStartDay: settings.billingCycleStartDay, monthOffset: 0)
            let currDays = (try? database.fetchDailyUsage(from: currentPeriod.startDateKey, to: currentPeriod.endDateKey)) ?? []
            self.currentPeriodTotalBytesForMenuBar = currDays.reduce(UInt64(0)) { $0 &+ $1.totalBytes } &+ pendingDeltaIn &+ pendingDeltaOut
        }

        reloadAppUsage()
        if notify {
            objectWillChange.send()
        }
    }

    private func reloadAppUsage() {
        let todayKey = DateKeyFormatter.dayKey(for: Date())
        self.todayAppUsage = (try? database.fetchAppUsage(from: todayKey, to: todayKey)) ?? []
        self.periodAppUsage = (try? database.fetchAppUsage(from: selectedPeriod.startDateKey, to: selectedPeriod.endDateKey)) ?? []
    }

    private func refreshSecondarySummaries(notify: Bool = true) {
        lastSecondaryRefreshTimestamp = Date()
        let rawMonths = (try? database.fetchMonthlySummaries(limit: 12)) ?? []
        self.monthlyHistory = rawMonths.reversed()
        if let totals = try? database.fetchAllTimeTotals() {
            self.allTimeTotals = totals
        }
        if notify {
            objectWillChange.send()
        }
    }

    private func updateActiveInterfaceSummary(_ snapshots: [InterfaceSnapshot]) {
        if !isNetworkConnected {
            activeInterfaceSummary = "Ağ Yok (Duraklatıldı)"
            return
        }
        let trackedActive = snapshots.filter {
            DeltaCalculator.shouldTrack(interface: $0, settings: settings) && $0.isUp && $0.isRunning
        }
        if trackedActive.isEmpty {
            let tracked = snapshots.filter { DeltaCalculator.shouldTrack(interface: $0, settings: settings) }
            activeInterfaceSummary = tracked.first.map { "\($0.displayName) (\($0.name))" } ?? "Aktif ağ yok"
        } else {
            activeInterfaceSummary = trackedActive.map { "\($0.displayName) (\($0.name))" }.joined(separator: ", ")
        }
    }

    // MARK: - Settings & User Actions

    func updateSettings(_ update: (inout AppSettings) -> Void) {
        let previousPerApp = settings.perAppMonitoringEnabled
        update(&settings)
        try? database.saveSettings(settings)
        reloadSelectedPeriodData(notify: false)
        updateActiveInterfaceSummary(availableInterfaces)
        updateMenuBarState()
        reconfigureTimerIfNeeded()
        if previousPerApp != settings.perAppMonitoringEnabled {
            syncProcessMonitorState()
        }
        objectWillChange.send()
    }

    func toggleInterfaceTracking(_ iface: InterfaceSnapshot, enabled: Bool) {
        updateSettings { s in
            if enabled {
                s.excludedInterfaces.remove(iface.name)
                if !iface.isExternalDefault {
                    s.includedInterfacesOverride.insert(iface.name)
                }
            } else {
                s.includedInterfacesOverride.remove(iface.name)
                if iface.isExternalDefault {
                    s.excludedInterfaces.insert(iface.name)
                }
            }
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try LaunchAgentManager.enable()
                isLaunchAtLoginEnabled = true
                showTransientStatus("Otomatik başlatma etkinleştirildi.")
            } else {
                try LaunchAgentManager.disable()
                isLaunchAtLoginEnabled = false
                showTransientStatus("Otomatik başlatma kapatıldı.")
            }
        } catch {
            isLaunchAtLoginEnabled = LaunchAgentManager.isEnabled()
            showTransientStatus("Otomatik başlatma ayarlanamadı: \(error.localizedDescription)")
        }
    }

    func exportSelectedPeriodCSV() {
        syncKernelNowAndFlush(notifyUI: false)
        reloadSelectedPeriodData(notify: false)

        let panel = NSSavePanel()
        panel.title = "Aylık CSV Raporu Kaydet"
        panel.nameFieldStringValue = CSVExporter.suggestedFilename(for: selectedPeriod)
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let csv = CSVExporter.generateMonthlyReportCSV(
            period: selectedPeriod,
            dailyRecords: periodDailyRecords,
            appRecords: periodAppUsage,
            settings: settings
        )

        do {
            try CSVExporter.writeReport(csvContent: csv, to: url)
            showTransientStatus("CSV raporu kaydedildi: \(url.lastPathComponent)")
        } catch {
            showTransientStatus("CSV kaydedilemedi: \(error.localizedDescription)")
        }
    }

    func openAutoExportFolder() {
        let dir = CSVExporter.defaultAutoExportDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    func revealDatabaseInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([database.databaseURL])
    }

    func resetAllUsageData() {
        flushPendingTrafficToDatabase()
        try? database.resetUsageHistory()
        checkpoints.removeAll()
        performInitialKernelSync()
        reloadAllData()
        showTransientStatus("Tüm kullanım geçmişi sıfırlandı.")
    }

    func databaseFileSizeString() -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: database.databaseURL.path)
        let bytes = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
        return ByteFormatting.formatBytes(bytes, standard: settings.unitStandard)
    }

    // MARK: - Alerts & Automatic Month-End CSV

    private func checkQuotaAlerts() {
        let ratio = currentPeriodQuotaRatio
        let currentPeriod = DateKeyFormatter.billingPeriod(for: Date(), cycleStartDay: settings.billingCycleStartDay, monthOffset: 0)

        if settings.quotaAlert80Enabled && ratio >= 0.80 && ratio < 1.0 {
            let key = "alert_80_\(currentPeriod.periodKey)"
            if (try? database.getMetadata(key: key)) != "1" {
                try? database.setMetadata(key: key, value: "1")
                let usedStr = ByteFormatting.formatAlwaysGB(currentPeriodTotalBytesForMenuBar, standard: settings.unitStandard)
                let quotaStr = "\(ByteFormatting.formatNumber(settings.monthlyQuotaGB, fractionDigits: 0)) \(settings.unitStandard.shortUnitGB)"
                notificationService.send(
                    title: "Aylık İnternet Kotasının %80'ine Ulaşıldı",
                    body: "Bu dönem \(usedStr) / \(quotaStr) kullandınız.",
                    identifier: key
                )
            }
        }

        if settings.quotaAlert100Enabled && ratio >= 1.0 {
            let key = "alert_100_\(currentPeriod.periodKey)"
            if (try? database.getMetadata(key: key)) != "1" {
                try? database.setMetadata(key: key, value: "1")
                let usedStr = ByteFormatting.formatAlwaysGB(currentPeriodTotalBytesForMenuBar, standard: settings.unitStandard)
                let quotaStr = "\(ByteFormatting.formatNumber(settings.monthlyQuotaGB, fractionDigits: 0)) \(settings.unitStandard.shortUnitGB)"
                notificationService.send(
                    title: "Aylık İnternet Kotası Aşıldı!",
                    body: "Bu dönem toplam \(usedStr) kullanıldı (Kota: \(quotaStr)).",
                    identifier: key
                )
            }
        }
    }

    private func checkAndRunAutoCSVExport() {
        if let exportedURL = try? CSVExporter.exportCompletedPreviousPeriodIfNeeded(
            database: database,
            settings: settings
        ) {
            notificationService.send(
                title: "Aylık CSV Raporu Otomatik Oluşturuldu",
                body: "\(exportedURL.lastPathComponent) Belgeler/NetSayac Raporlari klasörüne kaydedildi.",
                identifier: "csv_\(exportedURL.lastPathComponent)"
            )
        }
    }

    private func showTransientStatus(_ message: String) {
        statusMessage = message
        objectWillChange.send()
        Task {
            try? await Task.sleep(for: .seconds(4))
            if statusMessage == message {
                statusMessage = nil
                objectWillChange.send()
            }
        }
    }
}
