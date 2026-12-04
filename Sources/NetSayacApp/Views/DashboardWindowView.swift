import NetSayacCore
import SwiftUI

enum DashboardTab: String, CaseIterable, Identifiable {
    case overview = "Genel Bakış"
    case charts = "Grafikler & Geçmiş"
    case apps = "Uygulamalar"
    case settings = "Ayarlar & Kota"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.67percent"
        case .charts: return "chart.bar.xaxis"
        case .apps: return "square.grid.2x2"
        case .settings: return "gearshape"
        }
    }
}

private struct SidebarLiveFooter: View {
    @ObservedObject var liveState: LiveTrafficState
    let unit: ByteUnitStandard
    let isNetworkConnected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(isNetworkConnected ? Color.green : Color.secondary)
                    .frame(width: 7, height: 7)
                Text(isNetworkConnected ? "İzleniyor" : "Ağ Yok (Duraklatıldı)")
                    .font(.caption.weight(.medium))
            }
            HStack {
                Text("↓ \(ByteFormatting.formatSpeed(liveState.currentDownloadSpeed, standard: unit))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.blue)
                Spacer()
                Text("↑ \(ByteFormatting.formatSpeed(liveState.currentUploadSpeed, standard: unit))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.green)
            }
        }
        .padding(12)
    }
}

struct DashboardWindowView: View {
    @ObservedObject var viewModel: UsageMonitorViewModel
    @State private var selectedTab: DashboardTab = .overview

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                List(DashboardTab.allCases, selection: $selectedTab) { tab in
                    Label(tab.rawValue, systemImage: tab.icon)
                        .tag(tab)
                }
                .listStyle(.sidebar)

                Divider()

                SidebarLiveFooter(
                    liveState: viewModel.liveTrafficState,
                    unit: viewModel.settings.unitStandard,
                    isNetworkConnected: viewModel.isNetworkConnected
                )
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 240)
        } detail: {
            ZStack(alignment: .bottom) {
                Group {
                    switch selectedTab {
                    case .overview:
                        OverviewView(viewModel: viewModel)
                    case .charts:
                        ChartsView(viewModel: viewModel)
                    case .apps:
                        AppsUsageView(viewModel: viewModel)
                    case .settings:
                        SettingsView(viewModel: viewModel)
                    }
                }

                if let status = viewModel.statusMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text(status)
                            .font(.caption.weight(.medium))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(radius: 6)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: viewModel.statusMessage)
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                HStack(spacing: 4) {
                    Button {
                        viewModel.selectedMonthOffset -= 1
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .help("Önceki dönem")

                    Text(viewModel.selectedPeriod.label)
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: 120)

                    Button {
                        if viewModel.selectedMonthOffset < 0 {
                            viewModel.selectedMonthOffset += 1
                        }
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(viewModel.selectedMonthOffset >= 0)
                    .help("Sonraki dönem")

                    if viewModel.selectedMonthOffset < 0 {
                        Button("Bu Ay") {
                            viewModel.selectedMonthOffset = 0
                        }
                        .controlSize(.small)
                    }
                }
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    viewModel.exportSelectedPeriodCSV()
                } label: {
                    Label("CSV Raporu", systemImage: "square.and.arrow.up")
                }
                .help("Seçili dönemin kullanım raporunu CSV formatında dışa aktar")
            }
        }
        .frame(minWidth: 880, minHeight: 620)
    }
}
