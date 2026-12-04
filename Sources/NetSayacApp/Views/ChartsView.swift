import Charts
import NetSayacCore
import SwiftUI

struct ChartsView: View {
    @ObservedObject var viewModel: UsageMonitorViewModel
    @State private var selectedDayKey: String?

    private var unit: ByteUnitStandard { viewModel.settings.unitStandard }

    private struct StackedDayPoint: Identifiable {
        let id: String
        let dateKey: String
        let shortLabel: String
        let category: String
        let gb: Double
    }

    private var dailyPoints: [StackedDayPoint] {
        viewModel.periodDailyRecords.flatMap { rec -> [StackedDayPoint] in
            let label = DateKeyFormatter.shortDayLabel(for: rec.dateKey)
            return [
                StackedDayPoint(
                    id: "\(rec.dateKey)-in",
                    dateKey: rec.dateKey,
                    shortLabel: label,
                    category: "İndirme",
                    gb: ByteFormatting.toGB(rec.bytesIn, standard: unit)
                ),
                StackedDayPoint(
                    id: "\(rec.dateKey)-out",
                    dateKey: rec.dateKey,
                    shortLabel: label,
                    category: "Yükleme",
                    gb: ByteFormatting.toGB(rec.bytesOut, standard: unit)
                )
            ]
        }
    }

    private var dailyAverageGB: Double {
        viewModel.packageRecommendation.dailyAverageGB
    }

    private var inspectedDay: DailyUsageRecord? {
        guard let selectedDayKey else { return nil }
        return viewModel.periodDailyRecords.first { $0.dateKey == selectedDayKey }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                dailyChartCard
                monthlyHistoryCard
                dailyTableCard
            }
            .padding(20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Daily Bar Chart
    private var dailyChartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Günlük İnternet Tüketimi — \(viewModel.selectedPeriod.label)", systemImage: "chart.bar.fill")
                        .font(.headline)
                    Text("Günlük ortalama: \(ByteFormatting.formatNumber(dailyAverageGB, fractionDigits: 2)) \(unit.shortUnitGB)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let day = inspectedDay {
                    HStack(spacing: 10) {
                        Text(DateKeyFormatter.shortDayLabel(for: day.dateKey))
                            .font(.caption.weight(.semibold))
                        Text("↓ \(ByteFormatting.formatBytes(day.bytesIn, standard: unit))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.blue)
                        Text("↑ \(ByteFormatting.formatBytes(day.bytesOut, standard: unit))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.green)
                        Text("Toplam: \(ByteFormatting.formatBytes(day.totalBytes, standard: unit))")
                            .font(.caption.weight(.bold).monospacedDigit())
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                }
            }

            Chart {
                ForEach(dailyPoints) { point in
                    BarMark(
                        x: .value("Gün", point.dateKey),
                        y: .value(unit.shortUnitGB, point.gb)
                    )
                    .foregroundStyle(by: .value("Tür", point.category))
                    .cornerRadius(3)
                    .opacity(selectedDayKey == nil || selectedDayKey == point.dateKey ? 1.0 : 0.45)
                }

                if dailyAverageGB > 0 {
                    RuleMark(y: .value("Ortalama", dailyAverageGB))
                        .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
                        .foregroundStyle(.orange)
                        .annotation(position: .top, alignment: .trailing) {
                            Text("Ort. \(ByteFormatting.formatNumber(dailyAverageGB, fractionDigits: 1)) \(unit.shortUnitGB)")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.orange)
                        }
                }
            }
            .chartForegroundStyleScale([
                "İndirme": Color.blue,
                "Yükleme": Color.green
            ])
            .chartLegend(position: .top, alignment: .trailing)
            .chartXSelection(value: $selectedDayKey)
            .chartXAxis {
                AxisMarks(values: xAxisDayKeys) { val in
                    AxisGridLine()
                    AxisValueLabel {
                        if let key = val.as(String.self) {
                            Text(DateKeyFormatter.shortDayLabel(for: key))
                                .font(.caption2)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { val in
                    AxisGridLine()
                    AxisValueLabel {
                        if let gb = val.as(Double.self) {
                            Text("\(ByteFormatting.formatNumber(gb, fractionDigits: gb >= 10 ? 0 : 1)) \(unit.shortUnitGB)")
                                .font(.caption2.monospacedDigit())
                        }
                    }
                }
            }
            .frame(height: 230)
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    private var xAxisDayKeys: [String] {
        let keys = viewModel.periodDailyRecords.map(\.dateKey)
        guard keys.count > 8 else { return keys }
        let strideStep = max(keys.count / 7, 1)
        return keys.enumerated().compactMap { idx, key in
            (idx % strideStep == 0 || idx == keys.count - 1) ? key : nil
        }
    }

    // MARK: - Monthly History Chart
    private var monthlyHistoryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Aylık Geçmiş Karşılaştırması", systemImage: "calendar.badge.clock")
                        .font(.headline)
                    Text("Geçmiş ayların toplam tüketimi ve tanımlı kota (\(ByteFormatting.formatNumber(viewModel.settings.monthlyQuotaGB, fractionDigits: 0)) \(unit.shortUnitGB)) karşılaştırması")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if viewModel.monthlyHistory.isEmpty {
                ContentUnavailableView(
                    "Henüz Aylık Geçmiş Yok",
                    systemImage: "chart.bar.xaxis",
                    description: Text("Kullanım verileri toplandıkça geçmiş aylar burada karşılaştırılacaktır.")
                )
                .frame(height: 170)
            } else {
                Chart {
                    ForEach(viewModel.monthlyHistory) { month in
                        let inGB = ByteFormatting.toGB(month.bytesIn, standard: unit)
                        let outGB = ByteFormatting.toGB(month.bytesOut, standard: unit)
                        let label = DateKeyFormatter.monthDisplayName(for: month.monthKey)

                        BarMark(
                            x: .value("Ay", label),
                            y: .value(unit.shortUnitGB, inGB)
                        )
                        .foregroundStyle(by: .value("Tür", "İndirme"))
                        .cornerRadius(4)

                        BarMark(
                            x: .value("Ay", label),
                            y: .value(unit.shortUnitGB, outGB)
                        )
                        .foregroundStyle(by: .value("Tür", "Yükleme"))
                        .cornerRadius(4)
                    }

                    RuleMark(y: .value("Kota", viewModel.settings.monthlyQuotaGB))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .foregroundStyle(.red.opacity(0.8))
                        .annotation(position: .top, alignment: .trailing) {
                            Text("Kota: \(ByteFormatting.formatNumber(viewModel.settings.monthlyQuotaGB, fractionDigits: 0)) \(unit.shortUnitGB)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.red)
                        }
                }
                .chartForegroundStyleScale([
                    "İndirme": Color.indigo,
                    "Yükleme": Color.teal
                ])
                .chartLegend(position: .top, alignment: .trailing)
                .chartYAxis {
                    AxisMarks(position: .leading) { val in
                        AxisGridLine()
                        AxisValueLabel {
                            if let gb = val.as(Double.self) {
                                Text("\(ByteFormatting.formatNumber(gb, fractionDigits: 0)) \(unit.shortUnitGB)")
                                    .font(.caption2.monospacedDigit())
                            }
                        }
                    }
                }
                .frame(height: 210)
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    // MARK: - Daily Data Table
    private var dailyTableCard: some View {
        let nonZeroDays = viewModel.periodDailyRecords.filter { $0.totalBytes > 0 }.reversed()
        let periodTotal = max(viewModel.periodTotalBytes, 1)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Günlük Döküm", systemImage: "list.bullet.rectangle")
                    .font(.headline)
                Spacer()
                Text("\(nonZeroDays.count) aktif gün")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if nonZeroDays.isEmpty {
                Text("Bu dönem için henüz kaydedilmiş günlük veri bulunmuyor.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                VStack(spacing: 0) {
                    HStack {
                        Text("Tarih").frame(width: 110, alignment: .leading)
                        Text("İndirme").frame(maxWidth: .infinity, alignment: .trailing)
                        Text("Yükleme").frame(maxWidth: .infinity, alignment: .trailing)
                        Text("Toplam").frame(maxWidth: .infinity, alignment: .trailing)
                        Text("Dönem Payı").frame(width: 90, alignment: .trailing)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 10)

                    Divider()

                    ForEach(Array(nonZeroDays)) { day in
                        let share = Double(day.totalBytes) / Double(periodTotal)
                        HStack {
                            Text(day.dateKey)
                                .font(.subheadline.monospacedDigit())
                                .frame(width: 110, alignment: .leading)
                            Text(ByteFormatting.formatBytes(day.bytesIn, standard: unit))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.blue)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            Text(ByteFormatting.formatBytes(day.bytesOut, standard: unit))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.green)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            Text(ByteFormatting.formatBytes(day.totalBytes, standard: unit))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            Text(ByteFormatting.formatPercent(share))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 90, alignment: .trailing)
                        }
                        .padding(.vertical, 7)
                        .padding(.horizontal, 10)
                        Divider()
                    }
                }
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
