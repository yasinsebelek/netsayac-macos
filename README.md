# NetSayaç — macOS (Apple Silicon) Yerel İnternet Kullanım Takibi

**NetSayaç**, Apple Silicon (M1/M2/M3/M4) Mac cihazlar için sıfır sunucu bağlantısı, sıfır abonelik ve ultra düşük pil/CPU tüketimiyle geliştirilmiş tamamen yerel bir macOS (**SwiftUI + Swift Charts + SQLite3**) internet kullanım ve aylık kota takip uygulamasıdır.

Ay sonunda MacBook'unuzun toplam kaç GB internet harcadığını kesin biçimde görerek **Superbox / TurboBox** veya mobil/kotalı internet paketi seçiminizi gerçek verilere göre yapmanızı sağlar.

---

## Ölçüm Doğruluğu ve Ultra Düşük Kaynak Tüketimi

1. **64-bit XNU Çekirdek Sayaçları (`sysctl(NET_RT_IFLIST2)` / `if_data64`)**
   - Standart `getifaddrs()` çağrısı macOS'ta 32-bit sayaç kullandığı için **4 GB'ta sıfırlanma (wraparound)** riski taşır. NetSayaç doğrudan **64-bit `if_data64`** (`ifi_ibytes`, `ifi_obytes`) çekirdek sayaçlarını okur.
   - **Çift sayım koruması:** Yalnızca gerçek dış ağ arayüzleri (`en0` Wi-Fi, Ethernet, USB-C Ethernet, iPhone USB) varsayılan olarak izlenir. VPN tünelleri (`utun*`, `ipsec*`), AirDrop/Continuity (`awdl0`, `llw0`) ve yerel döngü (`lo0`) otomatik hariç tutulur.
   - **Yeniden başlatma, uyku ve sürücü sıfırlanma dayanıklılığı:** Her arayüzün son sayacı ve `kern.boottime` değeri yerel SQLite (`WAL` modu) veritabanında tutulur. Wi-Fi kesilirken, Mac uykuya geçerken, kapanırken veya sürücü sayacı sıfırlandığında son baytlar anında kaydedilir; veri kaybı veya çift sayım olmaz.
   - **Operatör standardı:** Varsayılan olarak operatörlerin faturalandırmada kullandığı **ondalık GB (`1 GB = 1.000.000.000 Byte`)** kullanılır; Ayarlar'dan ikili `GiB (1024^3)` seçilebilir.

2. **Akıllı Güç ve CPU Tasarrufu**
   - **Wi-Fi / Ağ kapalıyken tam durma (`NWPathMonitor`):** Bağlantı kesildiğinde zamanlayıcı tamamen durur (`0` uyandırma, `%0,0 CPU`); ağ geldiğinde kaldığı yerden devam eder.
   - **Ayarlanabilir arka plan aralığı:** Çekirdek sayaçları kümülatif olduğu için varsayılan **1 dakikalık** arka plan okuması (%100 aynı bayt doğruluğuyla) neredeyse sıfır CPU tüketir. Menü çubuğuna tıkladığınızda veya ana pencereyi açtığınızda otomatik olarak **1 saniyelik** canlı moda geçer.
   - **Hafif `Canvas` canlı grafik & tek kopya koruması (`flock`):** Canlı hız grafiği `Canvas` ile çizilir; aynı anda iki uygulama örneğinin çalışıp çift sayım yapması çekirdek düzeyinde engellenir.

3. **Opsiyonel Uygulama Bazlı Ölçüm (`nettop`)**
   - Varsayılan olarak **kapalıdır** (arka planda ek alt süreç çalışmaz). İstediğiniz zaman **Uygulamalar** veya **Ayarlar & Kota** sekmesinden açabilirsiniz; kök yetkisi (`sudo`) gerektirmeden aktif uygulamaların kullanımını gruplayarak gösterir.

---

## Özellikler

- **İndirme (Download) & Yükleme (Upload)** ayrı ayrı ve toplam olarak ölçülür.
- **Menü çubuğu modu:** Aylık Kullanım (`GB / %`), Anlık Hız (`↓ / ↑`) veya Sadece İkon.
- **Günlük & Aylık interaktif grafikler** (Swift Charts) ve 12 aylık geçmiş karşılaştırması.
- **Superbox / TurboBox Paket Önerisi:** Günlük ortalamanıza göre ay sonu tahmini ve %15 güvenlik payıyla en uygun paket tavsiyesi.
- **Özelleştirilebilir Aylık Kota:** 100 GB – 2 TB hazır seçenekler veya özel GB değeri, fatura kesim günü (1–28) ve %80 / %100 yerel macOS bildirimleri.
- **CSV Raporlama:** Excel/Numbers uyumlu (UTF-8 BOM) tek tıkla CSV dışa aktarma + ay sonunda `~/Documents/NetSayac Raporlari/` klasörüne otomatik CSV oluşturma.
- **Açılışta otomatik ve arka planda çalışma:** Pencere kapandığında menü çubuğunda sessizce çalışır; `LaunchAgent` ile Mac açılışında otomatik başlar.

---

## Kurulum ve Çalıştırma

### Gereksinimler
- macOS 14.0+ (Apple Silicon önerilir)
- Xcode (Swift 6+)

### 1. Derleme ve `/Applications` Klasörüne Kurulum (Önerilen)
```bash
git clone <repo-url>
cd netsayac
./Scripts/build_app.sh
./Scripts/install_app.sh
open /Applications/NetSayac.app
```

### 2. Yalnızca Derleyip Çalıştırma
```bash
./Scripts/build_app.sh
open ./dist/NetSayac.app
```

---

## Yerel Dosya Konumları (Tamamen Çevrimdışı)

- **SQLite Veritabanı:** `~/Library/Application Support/NetSayac/usage.sqlite`
- **Otomatik Aylık CSV Raporları:** `~/Documents/NetSayac Raporlari/NetSayac_Rapor_YYYY-MM.csv`
- **Otomatik Başlatma (LaunchAgent):** `~/Library/LaunchAgents/com.netsayac.app.plist`

---

## Geliştirme ve Test

```bash
# Birim testlerini çalıştır (18 test)
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --scratch-path /tmp/netsayac-build

# Release .app paketini yeniden derle
./Scripts/build_app.sh
```
