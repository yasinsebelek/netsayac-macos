import AppKit
import NetSayacCore
import SwiftUI

struct AppsUsageView: View {
    @ObservedObject var viewModel: UsageMonitorViewModel

    enum Scope: String, CaseIterable, Identifiable {
        case period = "Seçili Dönem"
        case today = "Bugün"
        var id: String { rawValue }
    }

    enum SortField: String, CaseIterable, Identifiable {
        case total = "Toplam"
        case download = "İndirme"
        case upload = "Yükleme"
        var id: String { rawValue }
    }

    @State private var scope: Scope = .period
    @State private var sortField: SortField = .total
    @State private var searchText: String = ""

    private var unit: ByteUnitStandard { viewModel.settings.unitStandard }

    private var sourceRecords: [AppUsageRecord] {
        scope == .period ? viewModel.periodAppUsage : viewModel.todayAppUsage
    }

    private var filteredRecords: [AppUsageRecord] {
        let base = searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? sourceRecords
            : sourceRecords.filter { $0.displayName.localizedCaseInsensitiveContains(searchText) }

        return base.sorted { lhs, rhs in
            switch sortField {
            case .total: return lhs.totalBytes > rhs.totalBytes
            case .download: return lhs.bytesIn > rhs.bytesIn
            case .upload: return lhs.bytesOut > rhs.bytesOut
            }
        }
    }

    private var maxBytesInList: UInt64 {
        filteredRecords.map(\.totalBytes).max() ?? 1
    }

    private var totalAppBytes: UInt64 {
        sourceRecords.reduce(UInt64(0)) { $0 &+ $1.totalBytes }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Controls Bar
            HStack(spacing: 12) {
                Picker("Kapsam", selection: $scope) {
                    ForEach(Scope.allCases) { s in
                        Text(s.rawValue).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 220)

                TextField("Uygulama ara...", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)

                Spacer()

                Picker("Sırala", selection: $sortField) {
                    ForEach(SortField.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .frame(width: 150)

                HStack(spacing: 6) {
                    Circle()
                        .fill(viewModel.isNettopActive ? Color.green : (viewModel.settings.perAppMonitoringEnabled ? Color.orange : Color.secondary))
                        .frame(width: 8, height: 8)
                    Text(viewModel.nettopStatusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Toggle("", isOn: Binding(
                    get: { viewModel.settings.perAppMonitoringEnabled },
                    set: { enabled in viewModel.updateSettings { $0.perAppMonitoringEnabled = enabled } }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .help("Uygulama bazlı internet takibini aç / kapat")
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)

            // Info / Opt-In Banner
            if !viewModel.settings.perAppMonitoringEnabled {
                HStack(spacing: 10) {
                    Image(systemName: "bolt.shield.fill")
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Uygulama Bazlı Takip Tasarruf Modunda Kapalı")
                            .font(.caption.weight(.semibold))
                        Text("Toplam GB ve günlük/aylık kotanız arka planda çekirdek sayaçlarıyla %100 eksiksiz ölçülmeye devam eder. Hangi uygulamanın ne kadar kullandığını da görmek isterseniz bu özelliği istediğiniz zaman açabilirsiniz.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Şimdi Aç") {
                        viewModel.updateSettings { $0.perAppMonitoringEnabled = true }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(12)
                .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 20)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.blue)
                    Text("Uygulama bazlı dağılım macOS nettop ile aktif Wi-Fi/Ethernet soketlerinden 10 sn aralıklarla ölçülür. Aylık toplam kota hesabınız ise 64-bit çekirdek arayüz sayaçlarına dayanır.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .background(Color.blue.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 20)
            }

            // App List
            if filteredRecords.isEmpty {
                ContentUnavailableView(
                    sourceRecords.isEmpty
                        ? (viewModel.settings.perAppMonitoringEnabled ? "Henüz Uygulama Trafiği Kaydedilmedi" : "Uygulama Bazlı Takip Kapalı")
                        : "Eşleşen Uygulama Bulunamadı",
                    systemImage: viewModel.settings.perAppMonitoringEnabled ? "app.dashed" : "leaf.fill",
                    description: Text(
                        sourceRecords.isEmpty
                            ? (viewModel.settings.perAppMonitoringEnabled
                                ? "Uygulamalar internet kullandıkça (her 10 saniyede bir) burada listelenecektir."
                                : "Düşük pil ve CPU tüketimi için kapalıdır. Yukarıdan tek tıkla açabilirsiniz.")
                            : "Farklı bir arama terimi deneyin."
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(filteredRecords) { app in
                            appRow(app)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func appRow(_ app: AppUsageRecord) -> some View {
        let ratio = maxBytesInList > 0 ? Double(app.totalBytes) / Double(maxBytesInList) : 0
        let share = totalAppBytes > 0 ? Double(app.totalBytes) / Double(totalAppBytes) : 0

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Image(nsImage: AppIconCache.shared.icon(for: app.bundlePath))
                    .resizable()
                    .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(app.displayName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text("Pay: \(ByteFormatting.formatPercent(share))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 18) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("İndirme")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(ByteFormatting.formatBytes(app.bytesIn, standard: unit))
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(.blue)
                    }
                    .frame(width: 82, alignment: .trailing)

                    VStack(alignment: .trailing, spacing: 1) {
                        Text("Yükleme")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(ByteFormatting.formatBytes(app.bytesOut, standard: unit))
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(.green)
                    }
                    .frame(width: 82, alignment: .trailing)

                    VStack(alignment: .trailing, spacing: 1) {
                        Text("Toplam")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(ByteFormatting.formatBytes(app.totalBytes, standard: unit))
                            .font(.subheadline.weight(.bold).monospacedDigit())
                    }
                    .frame(width: 90, alignment: .trailing)
                }
            }

            // Proportional bar showing download vs upload split
            GeometryReader { geo in
                let totalWidth = max(geo.size.width * ratio, 3)
                let downFrac = app.totalBytes > 0 ? Double(app.bytesIn) / Double(app.totalBytes) : 1.0
                let downWidth = totalWidth * downFrac
                let upWidth = totalWidth - downWidth

                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.06))
                    HStack(spacing: 0) {
                        Rectangle().fill(Color.blue.opacity(0.85)).frame(width: downWidth)
                        Rectangle().fill(Color.green.opacity(0.85)).frame(width: upWidth)
                    }
                    .clipShape(Capsule())
                }
            }
            .frame(height: 6)
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }
}
