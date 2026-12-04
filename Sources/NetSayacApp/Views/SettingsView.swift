import NetSayacCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var viewModel: UsageMonitorViewModel

    @State private var customQuotaText: String = ""
    @State private var showResetConfirmation: Bool = false

    private let quotaPresets: [(label: String, gb: Double)] = [
        ("100 GB", 100),
        ("250 GB", 250),
        ("500 GB", 500),
        ("750 GB", 750),
        ("1 TB", 1000),
        ("2 TB", 2000)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                quotaSettingsCard
                startupAndAppearanceCard
                csvExportCard
                interfacesCard
                storageAndPrivacyCard
            }
            .padding(20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            customQuotaText = String(format: "%.0f", viewModel.settings.monthlyQuotaGB)
        }
        .alert("Tüm Kullanım Geçmişi Sıfırlansın mı?", isPresented: $showResetConfirmation) {
            Button("İptal", role: .cancel) {}
            Button("Sıfırla", role: .destructive) {
                viewModel.resetAllUsageData()
            }
        } message: {
            Text("Tüm günlük, aylık ve uygulama bazlı geçmiş veriler yerel veritabanından kalıcı olarak silinecektir. Bu işlem geri alınamaz.")
        }
    }

    // MARK: - Quota & Billing Cycle
    private var quotaSettingsCard: some View {
        settingsCard(title: "Aylık Kota ve Fatura Dönemi", icon: "gauge.with.dots.needle.67percent") {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Hazır Kota Seçenekleri")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        ForEach(quotaPresets, id: \.gb) { preset in
                            let isSelected = abs(viewModel.settings.monthlyQuotaGB - preset.gb) < 0.5
                            Button(preset.label) {
                                viewModel.updateSettings { $0.monthlyQuotaGB = preset.gb }
                                customQuotaText = String(format: "%.0f", preset.gb)
                            }
                            .buttonStyle(.bordered)
                            .tint(isSelected ? .blue : .secondary)
                            .controlSize(.small)
                        }
                    }
                }

                HStack(spacing: 10) {
                    Text("Özel Aylık Kota (GB):")
                        .font(.subheadline)
                    TextField("500", text: $customQuotaText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 95)
                        .onSubmit { applyCustomQuota() }
                    Button("Uygula") { applyCustomQuota() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Spacer()
                }

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Fatura / Kota Yenileme Günü")
                            .font(.subheadline)
                        Text("Takvim ayı için 1 seçili bırakın; Superbox/TurboBox fatura kesim gününüze göre değiştirebilirsiniz.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("", selection: Binding(
                        get: { viewModel.settings.billingCycleStartDay },
                        set: { newDay in viewModel.updateSettings { $0.billingCycleStartDay = newDay } }
                    )) {
                        ForEach(1...28, id: \.self) { day in
                            Text(day == 1 ? "Ayın 1'i (Takvim Ayı)" : "Ayın \(day). günü").tag(day)
                        }
                    }
                    .frame(width: 190)
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("Ölçüm Birim Standardı")
                        .font(.subheadline)
                    Picker("", selection: Binding(
                        get: { viewModel.settings.unitStandard },
                        set: { std in viewModel.updateSettings { $0.unitStandard = std } }
                    )) {
                        ForEach(ByteUnitStandard.allCases) { std in
                            Text(std.displayName).tag(std)
                        }
                    }
                    .pickerStyle(.radioGroup)
                }
            }
        }
    }

    private let pollingPresets: [(label: String, seconds: Int)] = [
        ("10 saniye", 10),
        ("30 saniye", 30),
        ("1 dakika (Önerilen)", 60),
        ("5 dakika", 300)
    ]

    // MARK: - Startup, Menu Bar & Alerts
    private var startupAndAppearanceCard: some View {
        settingsCard(title: "Otomatik Başlatma, Performans ve Menü Çubuğu", icon: "gearshape.2") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: Binding(
                    get: { viewModel.isLaunchAtLoginEnabled },
                    set: { viewModel.setLaunchAtLogin($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Mac açıldığında otomatik olarak arka planda başlat")
                            .font(.subheadline)
                        Text("macOS LaunchAgent (~/Library/LaunchAgents/com.netsayac.app.plist) ile yönetici şifresi gerektirmeden çalışır.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Divider()

                Toggle(isOn: Binding(
                    get: { viewModel.settings.perAppMonitoringEnabled },
                    set: { enabled in viewModel.updateSettings { $0.perAppMonitoringEnabled = enabled } }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Uygulama bazlı internet takibini etkinleştir (opsiyonel)")
                            .font(.subheadline)
                        Text("Kapalıyken arka planda ek nettop süreci çalışmaz (%0,0 CPU). Toplam indirme/yükleme ve aylık kota ölçümü her zaman aktiftir.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Arka Plan Ölçüm Sıklığı (Wi-Fi Açıkken)")
                            .font(.subheadline)
                        Text("Çekirdek sayaçları kümülatif olduğu için 1 dk aralık %100 aynı GB sonucunu verir. Wi-Fi kapanınca ölçüm tamamen durur; kapanmadan/uykudan önce son baytlar anında kaydedilir.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("", selection: Binding(
                        get: { viewModel.settings.backgroundPollingIntervalSec },
                        set: { sec in viewModel.updateSettings { $0.backgroundPollingIntervalSec = sec } }
                    )) {
                        ForEach(pollingPresets, id: \.seconds) { preset in
                            Text(preset.label).tag(preset.seconds)
                        }
                    }
                    .frame(width: 190)
                    .disabled(viewModel.settings.menuBarDisplayMode == .liveSpeed)
                }

                if viewModel.settings.menuBarDisplayMode == .liveSpeed {
                    Text("Not: Menü çubuğunda \"Anlık Hız\" seçili olduğu için arka planda 2 saniyede bir güncellenir. 1 dakikalık ultra-tasarruf modu için menü çubuğunu \"Aylık Kullanım\" veya \"Sadece İkon\" yapabilirsiniz.")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Menü Çubuğu Görünümü")
                            .font(.subheadline)
                        Text("Üst çubukta hangi bilginin gösterileceğini seçin.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("", selection: Binding(
                        get: { viewModel.settings.menuBarDisplayMode },
                        set: { mode in viewModel.updateSettings { $0.menuBarDisplayMode = mode } }
                    )) {
                        ForEach(MenuBarDisplayMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .frame(width: 210)
                }

                Divider()

                Toggle("Kota %80'e ulaştığında yerel bildirim gönder", isOn: Binding(
                    get: { viewModel.settings.quotaAlert80Enabled },
                    set: { enabled in viewModel.updateSettings { $0.quotaAlert80Enabled = enabled } }
                ))

                Toggle("Kota %100'ü aştığında yerel bildirim gönder", isOn: Binding(
                    get: { viewModel.settings.quotaAlert100Enabled },
                    set: { enabled in viewModel.updateSettings { $0.quotaAlert100Enabled = enabled } }
                ))
            }
        }
    }

    // MARK: - CSV Export Settings
    private var csvExportCard: some View {
        settingsCard(title: "Aylık CSV Raporları", icon: "doc.text") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: Binding(
                    get: { viewModel.settings.autoExportCSVAtMonthEnd },
                    set: { enabled in viewModel.updateSettings { $0.autoExportCSVAtMonthEnd = enabled } }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ay / dönem bittiğinde otomatik CSV raporu oluştur")
                            .font(.subheadline)
                        Text("Yeni döneme geçildiğinde önceki ayın tam raporu Belgeler/NetSayac Raporlari klasörüne otomatik kaydedilir.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        viewModel.exportSelectedPeriodCSV()
                    } label: {
                        Label("Seçili Dönemi Şimdi CSV Olarak Kaydet", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        viewModel.openAutoExportFolder()
                    } label: {
                        Label("Rapor Klasörünü Aç", systemImage: "folder")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: - Network Interfaces
    private var interfacesCard: some View {
        settingsCard(title: "İzlenen Ağ Arayüzleri (64-bit Çekirdek Sayaçları)", icon: "network") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Varsayılan olarak yalnızca gerçek dış ağ arayüzleri (Wi-Fi, Ethernet, USB Modem) sayılır. VPN tünelleri (utun*), yerel döngü (lo0) ve AirDrop (awdl0) çift sayımı önlemek için otomatik hariç tutulur.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(viewModel.availableInterfaces) { iface in
                    let isTracked = DeltaCalculator.shouldTrack(interface: iface, settings: viewModel.settings)
                    HStack {
                        Toggle(isOn: Binding(
                            get: { isTracked },
                            set: { viewModel.toggleInterfaceTracking(iface, enabled: $0) }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(iface.displayName)
                                        .font(.subheadline.weight(.medium))
                                    Text("(\(iface.name))")
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                    if iface.isUp && iface.isRunning {
                                        Text("Aktif")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(Color.green.opacity(0.15), in: Capsule())
                                            .foregroundStyle(.green)
                                    }
                                }
                                Text(iface.hardwareType.localizedLabel)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text("↓ \(ByteFormatting.formatBytes(iface.bytesIn, standard: viewModel.settings.unitStandard))  ↑ \(ByteFormatting.formatBytes(iface.bytesOut, standard: viewModel.settings.unitStandard))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    // MARK: - Storage & Privacy
    private var storageAndPrivacyCard: some View {
        settingsCard(title: "Yerel Depolama ve Gizlilik", icon: "lock.shield") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                    Text("%100 Yerel Çalışma: NetSayaç hiçbir sunucuya bağlanmaz, telemetri toplamaz ve verilerinizi cihazınızdan dışarı göndermez.")
                        .font(.caption)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("SQLite Veritabanı Konumu")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text(viewModel.database.databaseURL.path)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                        Text("Dosya boyutu: \(viewModel.databaseFileSizeString())")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                HStack(spacing: 10) {
                    Button {
                        viewModel.revealDatabaseInFinder()
                    } label: {
                        Label("Finder'da Göster", systemImage: "folder")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    Button(role: .destructive) {
                        showResetConfirmation = true
                    } label: {
                        Label("Kullanım Geçmişini Sıfırla", systemImage: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    private func settingsCard<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.headline)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    private func applyCustomQuota() {
        let normalized = customQuotaText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespacesAndNewlines)
        if let val = Double(normalized), val >= 1, val <= 100_000 {
            viewModel.updateSettings { $0.monthlyQuotaGB = val }
        } else {
            customQuotaText = String(format: "%.0f", viewModel.settings.monthlyQuotaGB)
        }
    }
}
