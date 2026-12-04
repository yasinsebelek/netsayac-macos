import AppKit
import NetSayacCore
import SwiftUI

private struct PopoverLiveSection: View {
    @ObservedObject var liveState: LiveTrafficState
    let unit: ByteUnitStandard
    let isNetworkConnected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                speedPill(
                    title: "İndirme",
                    icon: "arrow.down.circle.fill",
                    color: .blue,
                    speed: isNetworkConnected
                        ? ByteFormatting.formatSpeed(liveState.currentDownloadSpeed, standard: unit)
                        : "Ağ Yok"
                )
                speedPill(
                    title: "Yükleme",
                    icon: "arrow.up.circle.fill",
                    color: .green,
                    speed: isNetworkConnected
                        ? ByteFormatting.formatSpeed(liveState.currentUploadSpeed, standard: unit)
                        : "Ağ Yok"
                )
            }

            LiveSpeedCanvasChart(
                samples: Array(liveState.liveSamples.suffix(30)),
                showAxes: false,
                unitStandard: unit
            )
            .frame(height: 44)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func speedPill(title: String, icon: String, color: Color, speed: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(speed)
                    .font(.system(.subheadline, design: .rounded).weight(.semibold).monospacedDigit())
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct MenuBarPopoverView: View {
    @ObservedObject var viewModel: UsageMonitorViewModel
    let onOpenDashboard: () -> Void

    private var quotaColor: Color {
        if viewModel.quotaProgress >= 1.0 { return .red }
        if viewModel.quotaProgress >= 0.8 { return .orange }
        return .blue
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: viewModel.isNetworkConnected ? "network.badge.shield.half.filled" : "wifi.slash")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(viewModel.isNetworkConnected ? .blue : .secondary)
                    Text("NetSayaç")
                        .font(.headline)
                }
                Spacer()
                Text(viewModel.activeInterfaceSummary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 165, alignment: .trailing)
            }

            // Live Speed Pills + Canvas Sparkline (isolated from main ViewModel)
            PopoverLiveSection(
                liveState: viewModel.liveTrafficState,
                unit: viewModel.settings.unitStandard,
                isNetworkConnected: viewModel.isNetworkConnected
            )

            Divider()

            // Today & Monthly Quota
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Bugün")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    HStack(spacing: 8) {
                        Label(
                            ByteFormatting.formatBytes(viewModel.todayUsage.bytesIn, standard: viewModel.settings.unitStandard),
                            systemImage: "arrow.down"
                        )
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.blue)
                        Label(
                            ByteFormatting.formatBytes(viewModel.todayUsage.bytesOut, standard: viewModel.settings.unitStandard),
                            systemImage: "arrow.up"
                        )
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.green)
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(viewModel.selectedPeriod.label)
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text("\(ByteFormatting.formatAlwaysGB(viewModel.periodTotalBytes, standard: viewModel.settings.unitStandard)) / \(ByteFormatting.formatNumber(viewModel.settings.monthlyQuotaGB, fractionDigits: 0)) \(viewModel.settings.unitStandard.shortUnitGB)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                    }

                    ProgressView(value: min(viewModel.quotaProgress, 1.0))
                        .tint(quotaColor)

                    HStack {
                        if viewModel.isQuotaExceeded {
                            let over = viewModel.periodTotalBytes - viewModel.quotaBytes
                            Text("Kota aşımı: +\(ByteFormatting.formatAlwaysGB(over, standard: viewModel.settings.unitStandard))")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.red)
                        } else {
                            let rem = UInt64(max(viewModel.remainingQuotaBytes, 0))
                            Text("Kalan: \(ByteFormatting.formatAlwaysGB(rem, standard: viewModel.settings.unitStandard))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(ByteFormatting.formatPercent(viewModel.quotaProgress))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(quotaColor)
                    }
                }
            }

            // Top Apps Today (shown when optional per-app tracking is enabled and has data)
            if viewModel.settings.perAppMonitoringEnabled && !viewModel.todayAppUsage.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Bugün En Çok Kullanan Uygulamalar")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ForEach(viewModel.todayAppUsage.prefix(4)) { app in
                        HStack(spacing: 8) {
                            Image(nsImage: AppIconCache.shared.icon(for: app.bundlePath))
                                .resizable()
                                .frame(width: 16, height: 16)
                            Text(app.displayName)
                                .font(.caption)
                                .lineLimit(1)
                            Spacer()
                            Text(ByteFormatting.formatBytes(app.totalBytes, standard: viewModel.settings.unitStandard))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Divider()

            // Footer Actions
            HStack(spacing: 8) {
                Button {
                    onOpenDashboard()
                } label: {
                    Label("Paneli Aç", systemImage: "macwindow")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button {
                    viewModel.exportSelectedPeriodCSV()
                } label: {
                    Label("CSV", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Bu dönemin CSV raporunu dışa aktar")

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("NetSayaç'tan Çık")
            }
        }
        .padding(14)
        .frame(width: 340)
        .background(
            WindowVisibilityObserver { visible in
                viewModel.setPopoverVisible(visible)
            }
        )
        .onDisappear {
            viewModel.setPopoverVisible(false)
        }
    }
}
