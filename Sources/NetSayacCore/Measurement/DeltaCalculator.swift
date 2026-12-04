import Foundation

/// Pure, deterministic calculator that converts cumulative 64-bit kernel interface counters
/// into exact traffic deltas while safely handling:
/// - First launch initialization (prevents attributing historical pre-install uptime bytes to today)
/// - Normal polling intervals (64-bit subtraction, zero 4 GB wraparound risk)
/// - App restarts & sleep/wake cycles (captures all bytes transferred while app was closed/asleep)
/// - macOS reboots (detected via `kern.boottime` delta > 10s; captures early-boot bytes without double counting)
/// - NIC driver / USB adapter counter resets (`current < previous` within same boot)
public enum DeltaCalculator {
    /// Tolerance in seconds for `kern.boottime` NTP wall-clock drift adjustments.
    public static let bootTimeDriftToleranceSec: Int64 = 10

    /// Returns whether the given interface should be included in total internet usage under `settings`.
    public static func shouldTrack(interface: InterfaceSnapshot, settings: AppSettings) -> Bool {
        if settings.excludedInterfaces.contains(interface.name) {
            return false
        }
        if settings.includedInterfacesOverride.contains(interface.name) {
            return true
        }
        return interface.isExternalDefault
    }

    /// Computes exact byte deltas for tracked interfaces and returns updated checkpoints for all observed interfaces.
    public static func computeDelta(
        snapshots: [InterfaceSnapshot],
        previousCheckpoints: [String: InterfaceCheckpoint],
        currentBootTimeSec: Int64,
        settings: AppSettings,
        now: Date = Date()
    ) -> (delta: TrafficDelta, updatedCheckpoints: [String: InterfaceCheckpoint]) {
        var updated = previousCheckpoints
        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0
        var perInterface: [String: (bytesIn: UInt64, bytesOut: UInt64)] = [:]
        var detectedReboot = false

        for snapshot in snapshots {
            let newCheckpoint = InterfaceCheckpoint(
                interfaceName: snapshot.name,
                lastBytesIn: snapshot.bytesIn,
                lastBytesOut: snapshot.bytesOut,
                bootTimeSec: currentBootTimeSec,
                updatedAt: now
            )

            defer {
                updated[snapshot.name] = newCheckpoint
            }

            // First sighting ever (e.g., fresh install or newly discovered adapter):
            // Establish baseline without inflating today's usage with prior uptime counters.
            guard let previous = previousCheckpoints[snapshot.name] else {
                continue
            }

            let isReboot = previous.bootTimeSec > 0
                && currentBootTimeSec > 0
                && abs(currentBootTimeSec - previous.bootTimeSec) > bootTimeDriftToleranceSec

            if isReboot {
                detectedReboot = true
            }

            // Only accumulate bytes for interfaces active in the user's tracking filter
            guard shouldTrack(interface: snapshot, settings: settings) else {
                continue
            }

            let deltaIn: UInt64
            let deltaOut: UInt64

            if isReboot {
                // Counters reset to 0 on macOS boot; current value equals traffic since boot.
                deltaIn = snapshot.bytesIn
                deltaOut = snapshot.bytesOut
            } else {
                // Same boot session: normal monotonic increment, or NIC reset if current < previous.
                deltaIn = snapshot.bytesIn >= previous.lastBytesIn
                    ? snapshot.bytesIn - previous.lastBytesIn
                    : snapshot.bytesIn
                deltaOut = snapshot.bytesOut >= previous.lastBytesOut
                    ? snapshot.bytesOut - previous.lastBytesOut
                    : snapshot.bytesOut
            }

            if deltaIn > 0 || deltaOut > 0 {
                totalIn &+= deltaIn
                totalOut &+= deltaOut
                perInterface[snapshot.name] = (deltaIn, deltaOut)
            }
        }

        let delta = TrafficDelta(
            bytesIn: totalIn,
            bytesOut: totalOut,
            perInterface: perInterface,
            didDetectReboot: detectedReboot
        )
        return (delta, updated)
    }
}
