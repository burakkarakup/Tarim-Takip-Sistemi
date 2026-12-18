# AgroSense — Akıllı Tarım ve Otonom Sulama Sistemi

**AgroSense**, sahadaki **ESP32** sensör düğümünü, **MQTT** bulut haberleşmesini, **Open-Meteo** meteoroloji tahminlerini ve **Google Gemini** yapay zeka karar desteğini bir araya getiren uçtan uca bir akıllı tarım platformudur.

---

## Öne Çıkan Özellikler

### 1. ESP32 Saha Düğümü (`src/`, `include/`, `platformio.ini`)
- **Non-blocking Mimari:** `millis()` tabanlı zamanlama ile pompa çalışırken bile sistem kilitlenmez; acil durdurma (`DUR`) komutları anında işlenir.
- **Hava Durumu Destekli Otomatik Sulama:** Nem `%35` altına düştüğünde ESP32 sulamadan önce **Open-Meteo API** üzerinden önümüzdeki 6 saatlik yağış tahminini kontrol eder. `%60+` ihtimalle ve `>= 1.5 mm` yağış bekleniyorsa sulamayı otomatik olarak erteler.
- **Kuru Çalışma ve Sensör Arıza Koruması:** Üst üste 2 sulamaya rağmen topraktaki nem artmazsa (su bitmesi, hortum çıkması vb.) otomatik sulamayı kalıcı olarak kapatır, durumu NVS (`Preferences`) hafızasına kaydeder ve uygulamaya uyarı gönderir.
- **Hassas Manuel Sulama:** `0.5` saniyeden `30` saniyeye kadar ondalıklı sürelerle uzaktan pompa kontrolü.

### 2. Flutter Mobil Uygulaması (`flutter_app/`)
- **Canlı İzleme & Bento Arayüz:** Toprak nemi (`%35–%45` ideal aralık göstergesi), ortam sıcaklığı ve bağıl nemi anlık takip, 7 günlük `CustomPainter` sensör grafiği.
- **7 Günlük Meteoroloji & Zirai Notlar:** Seçili tarlanın şehrine göre canlı hava tahmini ve günlük zirai öneriler.
- **Proaktif Ziraat AI Danışmanı:** Don riski, kuvvetli rüzgar, yaklaşan yağış veya düşük nem durumlarında otomatik öneri balonu; Gemini REST API (`gemini-3.5-flash-lite` / `3.6-flash` / `3.8-flash`) üzerinden tarlaya özel sohbet ve internet/API kesintilerine karşı yerel kural motoru sigortası.
- **Çoklu Tarla Yönetimi:** Farklı şehir, ürün, dekar ve MQTT kanalına sahip birden fazla tarla tanımlama ve otomatik konum senkronizasyonu.

---

## Donanım Bağlantıları (ESP32)

| Bileşen | ESP32 Pini | Not |
| :--- | :--- | :--- |
| **DHT11** (Sıcaklık & Nem) | `GPIO 4` | Data pini |
| **Kapasitif Toprak Nem Sensörü** | `GPIO 34` | Analog çıkış (`AOUT`), 10 örnekli ortalama |
| **5V Röle Modülü** (Pompa) | `GPIO 26` | `OUTPUT_OPEN_DRAIN` (`ROLE_ACTIVE_LOW = 1`) |

---

## Proje Yapısı

```text
agrosense/
├── include/
│   └── secrets.example.h    # Wi-Fi ayarları şablonu
├── src/
│   └── main.cpp             # ESP32 Arduino/PlatformIO kodu
├── platformio.ini           # ESP32 kütüphane bağımlılıkları
└── flutter_app/             # Flutter mobil uygulaması
    ├── lib/
    │   ├── main.dart
    │   ├── models/
    │   ├── theme/
    │   └── widgets/
    └── pubspec.yaml
```

---

## Kurulum

### 1. ESP32 (PlatformIO)
1. `include/secrets.example.h` dosyasını `include/secrets.h` olarak kopyalayın ve kendi Wi-Fi bilgilerinizi girin:
   ```cpp
   const char* WIFI_SSID = "WIFI_ADINIZ";
   const char* WIFI_PASS = "WIFI_SIFRENIZ";
   ```
2. VS Code PlatformIO üzerinden projeyi derleyip ESP32 kartına yükleyin.

### 2. Flutter Uygulaması
1. Bağımlılıkları yükleyin:
   ```bash
   cd flutter_app
   flutter pub get
   ```
2. Gemini API anahtarınızla uygulamayı çalıştırın:
   ```bash
   flutter run --dart-define=GEMINI_API_KEY=SENIN_GEMINI_API_ANAHTARIN
   ```

---

## Güvenlik Notu
Bu proje prototip/eğitim amaçlı olarak herkese açık `broker.emqx.io:1883` MQTT sunucusunu kullanmaktadır. Gerçek saha kurulumlarında TLS (`8883` portu) ve kullanıcı adı/parola doğrulamalı özel bir MQTT broker kullanılması önerilir.
