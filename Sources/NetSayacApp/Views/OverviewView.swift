import NetSayacCore
import SwiftUI

private struct OverviewLiveSpeedCard: View {
    @ObservedObject var liveState: LiveTrafficState
    let unit: ByteUnitStandard
    let activeInterfaceSummary: String
    let allTimeTotalText: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Anlık İnternet Hızı (Son 60 Saniye)", systemImage: "waveform.path.ecg")
                    .font(.headline)
                Spacer()
                HStack(spacing: 14) {
                    HStack(spacing: 5) {
                        Circle().fill(.blue).frame(width: 8, height: 8)
                        Text("İndirme: \(ByteFormatting.formatSpeed(liveState.currentDownloadSpeed, standard: unit))")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                    HStack(spacing: 5) {
                        Circle().fill(.green).frame(width: 8, height: 8)
                        Text("Yükleme: \(ByteFormatting.formatSpeed(liveState.currentUploadSpeed, standard: unit))")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                }
            }

            LiveSpeedCanvasChart(
                samples: liveState.liveSamples,
                showAxes: true,
                unitStandard: unit
            )
            .frame(height: 165)

            HStack {
                Label("Aktif Arayüz: \(activeInterfaceSummary)", systemImage: "wifi")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(allTimeTotalText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }
}

struct OverviewView: View {
    @ObservedObject var viewModel: UsageMonitorViewModel

    private var unit: ByteUnitStandard { viewModel.settings.unitStandard }

    private var quotaColor: Color {
        if viewModel.quotaProgress >= 1.0 { return .red }
        if viewModel.quotaProgress >= 0.80 { return .orange }
        return .blue
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Top KPI Cards
                LazyVGrid(columns: [
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14)
                ], spacing: 14) {
                    kpiCard(
                        title: "Dönem Toplamı",
                        value: ByteFormatting.formatAlwaysGB(viewModel.periodTotalBytes, standard: unit),
                        subtitle: viewModel.selectedPeriod.label,
                        icon: "globe",
                        accent: .indigo
                    )
                    kpiCard(
                        title: "Toplam İndirme",
                        value: ByteFormatting.formatBytes(viewModel.periodDownloadBytes, standard: unit),
                        subtitle: downloadShareText,
                        icon: "arrow.down.circle.fill",
                        accent: .blue
                    )
                    kpiCard(
                        title: "Toplam Yükleme",
                        value: ByteFormatting.formatBytes(viewModel.periodUploadBytes, standard: unit),
                        subtitle: uploadShareText,
                        icon: "arrow.up.circle.fill",
                        accent: .green
                    )
                    kpiCard(
                        title: "Bugün",
                        value: ByteFormatting.formatBytes(viewModel.todayUsage.totalBytes, standard: unit),
                        subtitle: "↓ \(ByteFormatting.formatBytes(viewModel.todayUsage.bytesIn, standard: unit))  ↑ \(ByteFormatting.formatBytes(viewModel.todayUsage.bytesOut, standard: unit))",
                        icon: "calendar",
                        accent: .teal
                    )
                }

                // Middle Row: Quota Ring + Superbox / TurboBox Package Advisor
                HStack(alignment: .top, spacing: 16) {
                    quotaCard
                    packageAdvisorCard
                }

                // Bottom Row: Live Real-Time Speed Chart
                liveSpeedCard
            }
            .padding(20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var downloadShareText: String {
        guard viewModel.periodTotalBytes > 0 else { return "Henüz veri yok" }
        let ratio = Double(viewModel.periodDownloadBytes) / Double(viewModel.periodTotalBytes)
        return "Toplamın \(ByteFormatting.formatPercent(ratio))'i"
    }

    private var uploadShareText: String {
        guard viewModel.periodTotalBytes > 0 else { return "Henüz veri yok" }
        let ratio = Double(viewModel.periodUploadBytes) / Double(viewModel.periodTotalBytes)
        return "Toplamın \(ByteFormatting.formatPercent(ratio))'i"
    }

    private func kpiCard(title: String, value: String, subtitle: String, icon: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: icon)
                    .font(.callout)
                    .foregroundStyle(accent)
            }
            Text(value)
                .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    private var quotaCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Aylık Kota Durumu", systemImage: "gauge.with.dots.needle.67percent")
                    .font(.headline)
                Spacer()
                Text("\(ByteFormatting.formatNumber(viewModel.settings.monthlyQuotaGB, fractionDigits: 0)) \(unit.shortUnitGB) Kota")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(quotaColor.opacity(0.14), in: Capsule())
                    .foregroundStyle(quotaColor)
            }

            HStack(spacing: 20) {
                // Circular Progress Ring
                ZStack {
                    Circle()
                        .stroke(Color.primary.opacity(0.08), lineWidth: 14)
                    Circle()
                        .trim(from: 0, to: min(viewModel.quotaProgress, 1.0))
                        .stroke(
                            quotaColor.gradient,
                            style: StrokeStyle(lineWidth: 14, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(.easeInOut(duration: 0.35), value: Int((viewModel.quotaProgress * 1000).rounded()))

                    VStack(spacing: 2) {
                        Text(ByteFormatting.formatPercent(viewModel.quotaProgress))
                            .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(quotaColor)
                        Text("Kullanıldı")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 112, height: 112)

                // Breakdown metrics
                VStack(alignment: .leading, spacing: 10) {
                    metricRow(
                        label: "Kullanılan",
                        value: ByteFormatting.formatAlwaysGB(viewModel.periodTotalBytes, standard: unit),
                        valueColor: .primary
                    )

                    if viewModel.isQuotaExceeded {
                        let over = viewModel.periodTotalBytes - viewModel.quotaBytes
                        metricRow(
                            label: "Kota Aşımı",
                            value: "+\(ByteFormatting.formatAlwaysGB(over, standard: unit))",
                            valueColor: .red
                        )
                    } else {
                        let rem = UInt64(max(viewModel.remainingQuotaBytes, 0))
                        metricRow(
                            label: "Kalan İnternet",
                            value: ByteFormatting.formatAlwaysGB(rem, standard: unit),
                            valueColor: .green
                        )
                    }

                    if viewModel.selectedPeriod.isCurrentPeriod {
                        metricRow(
                            label: "Günlük Kalan Hak",
                            value: "\(ByteFormatting.formatAlwaysGB(viewModel.dailyRemainingAllowanceBytes, standard: unit))/gün",
                            valueColor: .secondary
                        )
                        Text("Dönem bitimine \(viewModel.selectedPeriod.remainingDays) gün kaldı (\(viewModel.selectedPeriod.elapsedDays)/\(viewModel.selectedPeriod.totalDays) gün)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Tamamlanmış dönem (\(viewModel.selectedPeriod.totalDays) gün)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    private var packageAdvisorCard: some View {
        let rec = viewModel.packageRecommendation
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Superbox / TurboBox Paket Önerisi", systemImage: "antenna.radiowaves.left.and.right")
                    .font(.headline)
                Spacer()
                if rec.isPreliminary {
                    Text("Ön Tahmin")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.16), in: Capsule())
                        .foregroundStyle(.orange)
                }
            }

            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Önerilen Paket")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(rec.recommendedTierLabel)
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundStyle(.indigo)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 8) {
                    metricRow(
                        label: "Günlük Ortalama",
                        value: "\(ByteFormatting.formatNumber(rec.dailyAverageGB, fractionDigits: 2)) \(unit.shortUnitGB)/gün",
                        valueColor: .primary
                    )
                    metricRow(
                        label: viewModel.selectedPeriod.isCurrentPeriod ? "Ay Sonu Tahmini" : "Dönem Toplamı",
                        value: "\(ByteFormatting.formatNumber(rec.projectedMonthEndGB, fractionDigits: 1)) \(unit.shortUnitGB)",
                        valueColor: .indigo
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Text(rec.confidenceNote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                Text("64-bit macOS çekirdek sayaçları (if_data64) ile VPN çift sayımı olmadan ölçülür.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    private var liveSpeedCard: some View {
        OverviewLiveSpeedCard(
            liveState: viewModel.liveTrafficState,
            unit: unit,
            activeInterfaceSummary: viewModel.activeInterfaceSummary,
            allTimeTotalText: "Tüm zamanlar toplamı: \(ByteFormatting.formatAlwaysGB(viewModel.allTimeTotals.bytesIn &+ viewModel.allTimeTotals.bytesOut, standard: unit)) (\(viewModel.allTimeTotals.trackedDays) gün)"
        )
    }

    private func metricRow(label: String, value: String, valueColor: Color) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(valueColor)
        }
    }
}
