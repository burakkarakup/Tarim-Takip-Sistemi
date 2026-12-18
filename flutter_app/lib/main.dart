import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models/agro_models.dart';
import 'theme/agro_theme.dart';
import 'widgets/ai_formatted_text.dart';
import 'widgets/cizgi_grafik_painter.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
    ),
  );
  runApp(const AgroSenseApp());
}

class AgroSenseApp extends StatelessWidget {
  const AgroSenseApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AgroSense',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: AgroColors.background,
        colorScheme: ColorScheme.fromSeed(
          seedColor: AgroColors.pine,
          surface: AgroColors.surface,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: AgroColors.background,
          foregroundColor: AgroColors.textPrimary,
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
        snackBarTheme: SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      home: const MainNavigationScreen(),
    );
  }
}

class MainNavigationScreen extends StatefulWidget {
  const MainNavigationScreen({super.key});

  @override
  State<MainNavigationScreen> createState() => _MainNavigationScreenState();
}

class _MainNavigationScreenState extends State<MainNavigationScreen> {
  int _seciliSekme = 0;

  // =========================================================
  // 1. YAPAY ZEKA VE MQTT AYARLARI
  // =========================================================
  static const String geminiApiKey = String.fromEnvironment(
    'GEMINI_API_KEY',
    defaultValue: 'BURAYA_GEMINI_API_ANAHTARINI_YAZIN',
  );
  final String mqttBroker = "broker.emqx.io";

  MqttServerClient? client;
  bool mqttBagli = false;
  String? _aktifAboneTopic;

  // POMPA / MANUEL SULAMA DURUMU
  bool pompaCalisiyor = false;
  bool otoSulamaAcik = false;
  bool yagisErtelemeAktif = false;
  String otoUyari = "";
  String _sonOtoUyari = "";
  double seciliSulamaSuresi = 2.0;
  Timer? _pompaZamanlayici;

  String _sureEtiketi(double sn) =>
      sn == sn.roundToDouble() ? sn.toInt().toString() : sn.toStringAsFixed(1);

  String get aktifKomutTopic =>
      aktifTarla.mqttTopic.replaceFirst('/veri', '/komut');

  // =========================================================
  // 2. ESP32'DEN GELEN SENSÖR VERİLERİ VE 7 GÜNLÜK GEÇMİŞ
  // =========================================================
  double havaSicaklik = 19.2;
  double havaNem = 28.0;
  bool dhtHatasi = false;
  int toprakNem = 28;
  String sonGuncelleme = "--:--";
  DateTime? _sonVeriZamani;
  bool kartBagli = false;
  Timer? _kartKontrolZamanlayici;

  List<String> gecmisGunEtiketleri = [
    "6g Önce",
    "5g Önce",
    "4g Önce",
    "3g Önce",
    "2g Önce",
    "Dün",
    "Bugün"
  ];
  List<double> haftalikToprakNem = [44, 41, 38, 35, 32, 30, 28];
  List<double> haftalikSicaklik = [16.5, 17.2, 18.0, 20.4, 21.1, 19.8, 19.2];

  // =========================================================
  // 3. TARLA LİSTESİ VE AKTİF TARLA YÖNETİMİ
  // =========================================================
  List<TarlaModel> tarlalar = [
    TarlaModel(
      id: "1",
      ad: "1. Tarla (Merkez)",
      sehir: "Sivas",
      ekin: "Buğday",
      dekar: 25.0,
      mqttTopic: "agrosense/tarla01/veri",
    ),
  ];
  int aktifTarlaIndex = 0;

  TarlaModel get aktifTarla => tarlalar[aktifTarlaIndex];

  final Map<String, Map<String, double>> sehirKoordinatlari = {
    "Sivas": {"lat": 39.7477, "lon": 37.0179},
    "Kayseri": {"lat": 38.7312, "lon": 35.4787},
    "Ordu": {"lat": 40.9839, "lon": 37.8764},
    "Konya": {"lat": 37.8713, "lon": 32.4846},
    "Ankara": {"lat": 39.9334, "lon": 32.8597},
  };

  final List<String> ekinListesi = [
    "Buğday",
    "Mısır",
    "Şeker Pancarı",
    "Domates",
    "Ayçiçeği",
    "Patates"
  ];

  // =========================================================
  // 4. 7 GÜNLÜK METEOROLOJİ VE YAPAY ZEKA ÇIKTILARI
  // =========================================================
  int yagisIhtimali = 15;
  double beklenenYagisMm = 0.0;
  bool havaYukleniyor = false;
  List<GunlukHava> haftalikHava = [];

  String aiTavsiyeMetni =
      "Sulama analizi için yukarıdaki butonu kullanabilir veya tarlanızla ilgili doğrudan soru sorabilirsiniz.";
  String? sonSorulanSoru;
  final List<Map<String, String>> _aiSohbet = [];
  bool aiYukleniyor = false;
  final TextEditingController _soruController = TextEditingController();

  // Proaktif AI öneri balonu
  String? _proaktifBaslik;
  String? _proaktifOneri;
  String _sonProaktifKod = "";
  bool _proaktifBalonAcik = false;
  bool _proaktifKritikMi = false;

  final List<String> hazirSorular = [
    "İlaçlama için hava uygun mu?",
    "Gübreleme ne zaman yapmalıyım?",
    "Bu hafta sulama planı nasıl olmalı?",
    "Toprak nemi ürünüm için yeterli mi?",
  ];

  @override
  void initState() {
    super.initState();
    _gecmisGunEtiketleriniHazirla();
    _varsayilanHaftalikHavaOlustur();
    _tarlalariYukle();
    mqttBaglan();
    _kartKontrolZamanlayici = Timer.periodic(const Duration(seconds: 5), (_) {
      final bool bagli = _sonVeriZamani != null &&
          DateTime.now().difference(_sonVeriZamani!).inSeconds < 40;
      if (bagli != kartBagli && mounted) setState(() => kartBagli = bagli);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _proaktifOneriGuncelle();
    });
  }

  @override
  void dispose() {
    _pompaZamanlayici?.cancel();
    _kartKontrolZamanlayici?.cancel();
    _soruController.dispose();
    client?.disconnect();
    super.dispose();
  }

  void _gecmisGunEtiketleriniHazirla() {
    const gunler = ["Pzt", "Sal", "Çar", "Per", "Cum", "Cmt", "Paz"];
    final simdi = DateTime.now();
    gecmisGunEtiketleri = List.generate(7, (i) {
      final tarih = simdi.subtract(Duration(days: 6 - i));
      if (i == 6) return "Bugün";
      return gunler[tarih.weekday - 1];
    });
  }

  void _varsayilanHaftalikHavaOlustur() {
    const gunKisaltma = ["Pzt", "Sal", "Çar", "Per", "Cum", "Cmt", "Paz"];
    final simdi = DateTime.now();
    final ornekKodlar = [1, 2, 61, 3, 0, 0, 2];
    final ornekMax = [19.0, 18.0, 14.0, 16.0, 20.0, 21.0, 19.0];
    final ornekMin = [6.0, 5.0, 4.0, 3.0, 6.0, 7.0, 6.0];
    final ornekYagis = [15, 25, 75, 30, 10, 5, 20];
    final ornekMm = [0.0, 0.4, 6.2, 0.8, 0.0, 0.0, 0.2];

    haftalikHava = List.generate(7, (i) {
      final dt = simdi.add(Duration(days: i));
      return GunlukHava(
        tarih:
            "${dt.day.toString().padLeft(2, '0')}.${dt.month.toString().padLeft(2, '0')}",
        gunAdi: i == 0 ? "Bugün" : gunKisaltma[dt.weekday - 1],
        havaKodu: ornekKodlar[i],
        maxSicaklik: ornekMax[i],
        minSicaklik: ornekMin[i],
        yagisIhtimali: ornekYagis[i],
        yagisMm: ornekMm[i],
        ruzgarHizi: 11.0 + i,
      );
    });
  }

  Future<void> _tarlalariYukle() async {
    final prefs = await SharedPreferences.getInstance();
    final String? kayitliJson = prefs.getString('tarla_listesi');
    final int? kayitliIndex = prefs.getInt('aktif_tarla_index');

    if (kayitliJson != null) {
      final List<dynamic> decoded = jsonDecode(kayitliJson);
      if (decoded.isNotEmpty && mounted) {
        setState(() {
          tarlalar = decoded.map((e) => TarlaModel.fromJson(e)).toList();
          aktifTarlaIndex =
              (kayitliIndex != null && kayitliIndex < tarlalar.length)
                  ? kayitliIndex
                  : 0;
        });
      }
    }
    _mqttTopicGuncelle();
    havaDurumuCek();
  }

  Future<void> _tarlalariKaydet() async {
    final prefs = await SharedPreferences.getInstance();
    final String encoded =
        jsonEncode(tarlalar.map((t) => t.toJson()).toList());
    await prefs.setString('tarla_listesi', encoded);
    await prefs.setInt('aktif_tarla_index', aktifTarlaIndex);
  }

  void _mqttTopicGuncelle() {
    if (client == null || !mqttBagli) return;
    final String hedefTopic = aktifTarla.mqttTopic;
    if (_aktifAboneTopic == hedefTopic) return;

    if (_aktifAboneTopic != null) {
      client!.unsubscribe(_aktifAboneTopic!);
    }
    client!.subscribe(hedefTopic, MqttQos.atLeastOnce);
    _aktifAboneTopic = hedefTopic;

    if (mounted) {
      setState(() {
        _sonVeriZamani = null;
        kartBagli = false;
        pompaCalisiyor = false;
        yagisErtelemeAktif = false;
        otoUyari = "";
      });
    }
    _esp32KonumGonder();
  }

  void _esp32KonumGonder() {
    if (client == null || !mqttBagli) return;
    final coords = sehirKoordinatlari[aktifTarla.sehir] ??
        sehirKoordinatlari["Sivas"]!;
    final builder = MqttClientPayloadBuilder();
    builder.addString(jsonEncode({
      "komut": "KONUM",
      "lat": coords["lat"],
      "lon": coords["lon"],
    }));
    client!.publishMessage(
      aktifKomutTopic,
      MqttQos.atLeastOnce,
      builder.payload!,
    );
  }

  // --- MQTT BAĞLANTISI ---
  Future<void> mqttBaglan() async {
    final String clientId =
        'Flutter_AgroSense_${DateTime.now().millisecondsSinceEpoch}';
    client = MqttServerClient(mqttBroker, clientId);
    client!.port = 1883;
    client!.keepAlivePeriod = 60;
    client!.autoReconnect = true;

    client!.onConnected = () {
      if (mounted) setState(() => mqttBagli = true);
      _mqttTopicGuncelle();
    };
    client!.onDisconnected = () {
      if (mounted) setState(() => mqttBagli = false);
    };

    try {
      await client!.connect();
      _mqttTopicGuncelle();

      client!.updates?.listen((List<MqttReceivedMessage<MqttMessage>> c) {
        if (c[0].topic != aktifTarla.mqttTopic) return;
        final recMess = c[0].payload as MqttPublishMessage;
        final payload =
            MqttPublishPayload.bytesToStringAsString(recMess.payload.message);

        if (payload.trim().isEmpty) return;

        try {
          final data = jsonDecode(payload);
          if (mounted) {
            final double gelenSicaklik =
                (data['hava_sicaklik'] ?? -999.0).toDouble();
            final double gelenNem = (data['hava_nem'] ?? -999.0).toDouble();
            final bool dhtOk = gelenSicaklik > -100 && gelenNem >= 0;

            setState(() {
              dhtHatasi = !dhtOk;
              if (dhtOk) {
                havaSicaklik = gelenSicaklik;
                havaNem = gelenNem;
                haftalikSicaklik[6] = havaSicaklik;
              }
              toprakNem = (data['toprak_nem'] ?? 0).toInt();

              if (data.containsKey('oto_acik')) {
                otoSulamaAcik = data['oto_acik'] == true;
              }

              final String otoNeden = (data['oto_neden'] ?? '').toString();
              yagisErtelemeAktif = (data['yagis_bekleniyor'] == true) ||
                  (otoNeden == 'yagis_bekleniyor');
              otoUyari = otoNeden == 'nem_yukselmedi'
                  ? "Son 2 sulama nemi yükseltmediği için otomatik sulama kapatıldı. Su kaynağı, hortum ve sensör temasını kontrol edin."
                  : "";

              if (data.containsKey('pompa_acik')) {
                pompaCalisiyor = data['pompa_acik'] == true;
              }

              haftalikToprakNem[6] = toprakNem.toDouble();

              final now = DateTime.now();
              sonGuncelleme =
                  "${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}";
              _sonVeriZamani = now;
              kartBagli = true;
            });

            if (otoUyari.isNotEmpty && otoUyari != _sonOtoUyari) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(otoUyari),
                  backgroundColor: AgroColors.amber,
                  duration: const Duration(seconds: 8),
                ),
              );
            }
            _sonOtoUyari = otoUyari;
            _proaktifOneriGuncelle();
          }
        } catch (e) {
          debugPrint("JSON Çözümleme Hatası: $e");
        }
      });
    } catch (e) {
      debugPrint("MQTT Bağlantı Hatası: $e");
      client?.disconnect();
    }
  }

  // --- OTOMATİK SULAMAYI AÇ / KAPAT ---
  void otoSulamaAyarla(bool acik) {
    if (!mqttBagli || client == null) {
      _mesajGoster("MQTT bağlantısı henüz kurulmadı.", AgroColors.coral);
      return;
    }
    if (!kartBagli) {
      _mesajGoster(
        "Kart çevrimdışı görünüyor, ayar gönderilemedi.",
        AgroColors.coral,
      );
      return;
    }
    final builder = MqttClientPayloadBuilder();
    builder.addString(jsonEncode({"komut": "OTO", "acik": acik}));
    client!.publishMessage(
        aktifKomutTopic, MqttQos.atLeastOnce, builder.payload!);
    setState(() {
      otoSulamaAcik = acik;
      otoUyari = "";
    });
  }

  // --- ESP32'YE SULA / DUR KOMUTU GÖNDER ---
  void sulamaKomutuGonder({required bool baslat}) {
    if (!mqttBagli || client == null) {
      _mesajGoster("MQTT bağlantısı yok, lütfen bekleyin.", AgroColors.coral);
      return;
    }

    if (baslat && !kartBagli) {
      _mesajGoster(
        "Kart çevrimdışı, sulama komutu gönderilemedi.",
        AgroColors.coral,
      );
      return;
    }

    final builder = MqttClientPayloadBuilder();
    final payload = baslat
        ? jsonEncode({"komut": "SULA", "sure_sn": seciliSulamaSuresi})
        : jsonEncode({"komut": "DUR"});
    builder.addString(payload);

    client!.publishMessage(
      aktifKomutTopic,
      MqttQos.atLeastOnce,
      builder.payload!,
      retain: false,
    );

    _pompaZamanlayici?.cancel();
    if (baslat) {
      setState(() => pompaCalisiyor = true);
      _mesajGoster(
        "Pompa ${_sureEtiketi(seciliSulamaSuresi)} sn çalıştırılıyor",
        AgroColors.water,
      );
      _pompaZamanlayici = Timer(
        Duration(milliseconds: (seciliSulamaSuresi * 1000).round() + 2000),
        () {
          if (mounted) setState(() => pompaCalisiyor = false);
        },
      );
    } else {
      setState(() => pompaCalisiyor = false);
      _mesajGoster("Pompa durduruldu", AgroColors.amber);
    }
  }

  void _mesajGoster(String mesaj, Color renk) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(mesaj),
        backgroundColor: renk,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  // --- CANLI 7 GÜNLÜK HAVA DURUMU (OPEN-METEO) ---
  Future<void> havaDurumuCek() async {
    setState(() => havaYukleniyor = true);
    final coords = sehirKoordinatlari[aktifTarla.sehir] ??
        sehirKoordinatlari["Sivas"]!;
    final url = Uri.parse(
        "https://api.open-meteo.com/v1/forecast?latitude=${coords['lat']}&longitude=${coords['lon']}&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_sum,precipitation_probability_max,wind_speed_10m_max&timezone=auto");

    try {
      final response = await http.get(url).timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final daily = data['daily'];
        final List<dynamic> times = daily['time'] ?? [];
        final List<dynamic> codes =
            daily['weather_code'] ?? daily['weathercode'] ?? [];
        final List<dynamic> maxTemps = daily['temperature_2m_max'] ?? [];
        final List<dynamic> minTemps = daily['temperature_2m_min'] ?? [];
        final List<dynamic> probs = daily['precipitation_probability_max'] ?? [];
        final List<dynamic> sums = daily['precipitation_sum'] ?? [];
        final List<dynamic> winds = daily['wind_speed_10m_max'] ?? [];

        const gunKisaltma = ["Pzt", "Sal", "Çar", "Per", "Cum", "Cmt", "Paz"];
        List<GunlukHava> liste = [];

        for (int i = 0; i < times.length && i < 7; i++) {
          final dt = DateTime.tryParse(times[i].toString()) ??
              DateTime.now().add(Duration(days: i));
          final String gunAdi = i == 0 ? "Bugün" : gunKisaltma[dt.weekday - 1];

          liste.add(GunlukHava(
            tarih:
                "${dt.day.toString().padLeft(2, '0')}.${dt.month.toString().padLeft(2, '0')}",
            gunAdi: gunAdi,
            havaKodu: (i < codes.length && codes[i] != null)
                ? (codes[i] as num).toInt()
                : 1,
            maxSicaklik: (i < maxTemps.length && maxTemps[i] != null)
                ? (maxTemps[i] as num).toDouble()
                : 18.0,
            minSicaklik: (i < minTemps.length && minTemps[i] != null)
                ? (minTemps[i] as num).toDouble()
                : 5.0,
            yagisIhtimali: (i < probs.length && probs[i] != null)
                ? (probs[i] as num).toInt()
                : 0,
            yagisMm: (i < sums.length && sums[i] != null)
                ? (sums[i] as num).toDouble()
                : 0.0,
            ruzgarHizi: (i < winds.length && winds[i] != null)
                ? (winds[i] as num).toDouble()
                : 12.0,
          ));
        }

        if (mounted && liste.isNotEmpty) {
          setState(() {
            haftalikHava = liste;
            yagisIhtimali = liste[0].yagisIhtimali;
            beklenenYagisMm = liste[0].yagisMm;
          });
          _proaktifOneriGuncelle();
        }
      }
    } catch (e) {
      debugPrint("Hava durumu çekilemedi: $e");
    } finally {
      if (mounted) setState(() => havaYukleniyor = false);
    }
  }

  // --- HAVA DURUMU İKONLARI ---
  IconData _havaIkonu(int kod) {
    if (kod == 0) return Icons.wb_sunny_rounded;
    if (kod <= 3) return Icons.wb_cloudy_rounded;
    if (kod == 45 || kod == 48) return Icons.foggy;
    if (kod >= 51 && kod <= 67) return Icons.water_drop_rounded;
    if (kod >= 71 && kod <= 77) return Icons.ac_unit_rounded;
    if (kod >= 80 && kod <= 82) return Icons.grain_rounded;
    if (kod >= 95) return Icons.thunderstorm_rounded;
    return Icons.cloud_rounded;
  }

  Color _havaIkonRengi(int kod) {
    if (kod == 0) return const Color(0xFFFBBF24);
    if (kod <= 3) return Colors.white70;
    if (kod >= 51 && kod <= 82) return const Color(0xFF7DD3FC);
    if (kod >= 71 && kod <= 77) return const Color(0xFFA5F3FC);
    return Colors.white;
  }

  String _havaAciklamasi(int kod) {
    if (kod == 0) return "Açık ve Güneşli";
    if (kod <= 3) return "Parçalı Bulutlu";
    if (kod == 45 || kod == 48) return "Puslu / Sisli";
    if (kod >= 51 && kod <= 67) return "Yağmurlu";
    if (kod >= 71 && kod <= 77) return "Kar Yağışlı";
    if (kod >= 80 && kod <= 82) return "Sağanak Yağışlı";
    if (kod >= 95) return "Gök Gürültülü Sağanak";
    return "Çok Bulutlu";
  }

  String _gunlukZiraiNot(GunlukHava g) {
    if (g.yagisIhtimali >= 55 || g.yagisMm >= 3.0) {
      return "Yağış bekleniyor; sulama ve ilaçlama ertelenmeli.";
    }
    if (g.ruzgarHizi >= 25) {
      return "Rüzgar kuvvetli; yaprak gübresi ve ilaçlama önerilmez.";
    }
    if (g.maxSicaklik >= 28) {
      return "Sıcaklık yüksek; buharlaşmayı önlemek için akşam sulaması uygun.";
    }
    return "Tarla işleri ve kontrollü damla sulama için hava elverişli.";
  }

  void _proaktifOneriGuncelle() {
    String kod = "";
    String? baslik;
    String? oneri;
    bool kritik = false;

    final bool veriVar = _sonVeriZamani != null;
    final double ruzgar =
        haftalikHava.isNotEmpty ? haftalikHava[0].ruzgarHizi : 0;
    final double maxSic =
        haftalikHava.isNotEmpty ? haftalikHava[0].maxSicaklik : havaSicaklik;
    final double minSic =
        haftalikHava.isNotEmpty ? haftalikHava[0].minSicaklik : 10;

    GunlukHava? yakinYagis;
    for (final g in haftalikHava.take(3)) {
      if (g.yagisIhtimali >= 55 || g.yagisMm >= 3.0) {
        yakinYagis = g;
        break;
      }
    }

    if (otoUyari.isNotEmpty) {
      kod = "oto_hata";
      baslik = "Sulama Güvenlik Uyarısı";
      oneri =
          "Son sulamalar nemi artırmadı. Pompa, su kaynağı ve sensörü kontrol et.";
      kritik = true;
    } else if (veriVar && toprakNem < 35 && yagisIhtimali >= 55) {
      kod = "nem_dusuk_yagis_var";
      baslik = "Sulamayı Erteleyebilirsin";
      oneri =
          "Toprak nemi %$toprakNem ama %$yagisIhtimali yağış bekleniyor (${beklenenYagisMm} mm).";
      kritik = false;
    } else if (veriVar && toprakNem < 35) {
      kod = "nem_kritik";
      baslik = "Sulama Zamanı Yaklaştı";
      oneri =
          "${aktifTarla.ekin} için toprak nemi %$toprakNem seviyesine düştü. Sulama analizi önerilir.";
      kritik = true;
    } else if (minSic <= 2) {
      kod = "don_riski";
      baslik = "Düşük Sıcaklık / Don Riski";
      oneri =
          "Minimum sıcaklık ${minSic.round()}°C'ye düşüyor. Hassas bitkiler için önlem alınmalı.";
      kritik = true;
    } else if (ruzgar >= 25) {
      kod = "ruzgar_yuksek";
      baslik = "Rüzgar Uyarısı (${ruzgar.round()} km/s)";
      oneri =
          "Kuvvetli rüzgar nedeniyle bugün ilaçlama ve yaprak gübresi önerilmez.";
      kritik = false;
    } else if (yakinYagis != null) {
      kod = "yakin_yagis_${yakinYagis.gunAdi}";
      baslik = "${yakinYagis.gunAdi} Yağış Bekleniyor";
      oneri =
          "%${yakinYagis.yagisIhtimali} yağış ihtimali (${yakinYagis.yagisMm} mm) var. Sulama ve ilaçlamayı buna göre planla.";
      kritik = false;
    } else if (maxSic >= 30) {
      kod = "sicaklik_yuksek";
      baslik = "Yüksek Buharlaşma Riski";
      oneri =
          "Sıcaklık ${maxSic.round()}°C'ye çıkıyor. Sulamayı akşam serinliğinde yapmalısın.";
      kritik = false;
    }

    if (!mounted) return;
    setState(() {
      _proaktifBaslik = baslik;
      _proaktifOneri = oneri;
      _proaktifKritikMi = kritik;
      if (kod.isNotEmpty && kod != _sonProaktifKod) {
        _proaktifBalonAcik = true;
        _sonProaktifKod = kod;
      } else if (kod.isEmpty) {
        _proaktifBalonAcik = false;
        _sonProaktifKod = "";
      }
    });
  }

  // --- YEREL ANALİZ & GEMINI AI ---
  String _sensorPromptBilgisi() {
    if (_sonVeriZamani == null) {
      return "Sensör Durumu: ESP32 sensöründen henüz canlı veri alınmadı (toprak nemi ve ortam sıcaklığı bilinmiyor). "
          "Cevabında canlı veri olmadığını belirt ve yalnızca meteoroloji ile tarla bilgisine göre yorum yap; nem yüzdesi uydurma.";
    }
    if (!kartBagli) {
      return "Sensör Durumu: Kart şu an çevrimdışı; son gelen verilere ($sonGuncelleme itibarıyla) göre "
          "Toprak Nemi: %$toprakNem, Sıcaklık: $havaSicaklik °C, Hava Nemi: %$havaNem. "
          "Cevabının başında şu an canlı veri olmadığını, son verilere göre yorum yaptığını belirt.";
    }
    return "Canlı Sensör Verileri: Toprak Nemi: %$toprakNem, Sıcaklık: $havaSicaklik °C, Hava Nemi: %$havaNem.";
  }

  String yerelAnalizUret() {
    bool yagmurVar = (yagisIhtimali >= 60 && beklenenYagisMm >= 5.0);
    int tasarrufSu = (aktifTarla.dekar * 600).toInt();

    if (_sonVeriZamani == null) {
      return "1. Durum: Sensör Verisi Bekleniyor\n"
          "2. Ne Yapmalı?: ESP32'den henüz canlı toprak nemi verisi gelmediği için yalnızca hava durumuna göre değerlendirme yapılabiliyor.\n"
          "3. Sulama Vakti & Miktarı: ${yagmurVar ? 'Önümüzdeki saatlerde yağış ($beklenenYagisMm mm) bekleniyor, sensör bağlanana kadar bekleyin.' : 'Sensör bağlantısı sağlandıktan sonra nem %35 altındaysa akşam sulaması planlayın.'}\n"
          "4. Kazanç: Doğrulanmamış gereksiz sulama önlendi.";
    }

    final String onEk = !kartBagli
        ? "Not: Kart şu an çevrimdışı (son veri: $sonGuncelleme).\n\n"
        : "";

    if (toprakNem >= 40) {
      return "${onEk}1. Durum: Sulama Yapma (Toprak Nemli)\n"
          "2. Ne Yapmalı?: Topraktaki nem oranı %$toprakNem ile ${aktifTarla.ekin} için yeterli, ek sulamaya gerek yok.\n"
          "3. Sulama Vakti: Şu an sulama vanalarını açmayın.\n"
          "4. Kazanç: Gereksiz sulama engellenerek $tasarrufSu Litre su tasarrufu sağlandı.";
    } else if (yagmurVar) {
      return "${onEk}1. Durum: Sulamayı Ertele (Yağmur Geliyor)\n"
          "2. Ne Yapmalı?: Toprak nemi %$toprakNem ancak yakında $beklenenYagisMm mm yağış bekleniyor.\n"
          "3. Sulama Vakti: Yağmur sonrasına kadar bekleyin.\n"
          "4. Kazanç: Doğal yağışla $tasarrufSu Litre su ve elektrik tasarruf edildi.";
    } else {
      int ihtiyacSu = (aktifTarla.dekar * 800).toInt();
      return "${onEk}1. Durum: Acil Sulama Gerekli\n"
          "2. Ne Yapmalı?: Toprak nemi kritik seviyede (%$toprakNem) ve yağış görünmüyor.\n"
          "3. Sulama Vakti & Miktarı: Akşam serinliğinde dekar başına 800 L (Toplam: $ihtiyacSu L) su verilmeli.\n"
          "4. Kazanç: ${aktifTarla.ekin} ürününün kuruma stresi ve verim kaybı önlendi.";
    }
  }

  String yerelSoruYanitla(String soru) {
    final s = soru.toLowerCase();
    final ruzgar =
        haftalikHava.isNotEmpty ? haftalikHava[0].ruzgarHizi.round() : 12;

    if (s.contains("ilaç")) {
      if (yagisIhtimali >= 50 || ruzgar >= 20) {
        return "${aktifTarla.sehir} bölgesinde yağış ihtimali %$yagisIhtimali ve rüzgar $ruzgar km/s seviyesinde. İlacın yıkanmaması ve savrulmaması için bugün ilaçlama yapmayın; rüzgarsız ve yağışsız günü bekleyin.";
      }
      return "${aktifTarla.sehir} için yağış riski düşük (%$yagisIhtimali) ve rüzgar uygun ($ruzgar km/s). ${aktifTarla.ekin} tarlanızda sabah erken veya akşam serinliğinde ilaçlama yapabilirsiniz.";
    }
    if (s.contains("gübre")) {
      if (toprakNem < 30 && yagisIhtimali < 40) {
        return "Toprak nemi şu an %$toprakNem ile düşük seviyede. Kuru toprağa atılan gübre bitki köklerine ulaşamaz; gübrelemeyi yağış öncesinde veya sulama ile birlikte yapmanız önerilir.";
      }
      return "${aktifTarla.ekin} için toprak nemi (%$toprakNem) ve sıcaklık (${havaSicaklik.toStringAsFixed(1)}°C) gübre uygulamasına elverişli. Yağıştan veya sulamadan hemen önce uygulama verimi artırır.";
    }
    if (s.contains("hafta") || s.contains("plan")) {
      final yagmurluGunler = haftalikHava
          .where((g) => g.yagisIhtimali >= 50)
          .map((g) => g.gunAdi)
          .toList();
      if (yagmurluGunler.isNotEmpty) {
        return "Önümüzdeki 7 günde ${yagmurluGunler.join(', ')} günlerinde yağış bekleniyor. Bu günler öncesinde sulamayı durdurup doğal yağıştan faydalanabilir, toprak nemi %35 altına inerse kurak günlerde damla sulama yapabilirsiniz.";
      }
      return "Önümüzdeki 1 hafta boyunca ${aktifTarla.sehir} bölgesinde belirgin bir yağış görünmüyor. Toprak nemi şu an %$toprakNem seviyesinde olduğu için 2 günde bir akşam saatlerinde kontrollü sulama planlamalısınız.";
    }
    if (s.contains("nem") || s.contains("yeterli") || s.contains("sula")) {
      return "${aktifTarla.ekin} tarlanızda canlı toprak nemi %$toprakNem ölçülüyor. ${toprakNem < 35 ? 'Nem ideal seviyenin (%35-%45) altında kaldığı için akşam serinliğinde sulama yapmanız gerekiyor.' : 'Mevcut nem bitki gelişimi için yeterli seviyede, şu an sulamaya gerek yok.'}";
    }
    if (s.contains("hasat") || s.contains("biçim")) {
      return "${aktifTarla.ekin} hasadı için tanenin nem oranının düşmesi ve yağışsız kuru hava şartları gereklidir. Şu anki %$yagisIhtimali yağış ihtimali ve ${havaSicaklik.toStringAsFixed(1)}°C sıcaklık değerlerini takip ederek yağışsız 3-4 günlük periyotta hasat planlayabilirsiniz.";
    }
    if (s.contains("hastalık") || s.contains("pas") || s.contains("sarı")) {
      return "${aktifTarla.ekin} bitkisinde yaprak sararması veya mantari hastalıklar genellikle aşırı nem veya azot eksikliğinden kaynaklanır. Şu an toprak neminiz %$toprakNem ve bağıl nem %${havaNem.toInt()}; yaprak altlarını kontrol edip gerekirse uygun fungisit veya yaprak gübresi uygulayabilirsiniz.";
    }

    return "${aktifTarla.sehir} bölgesindeki ${aktifTarla.dekar.toInt()} dekar ${aktifTarla.ekin} tarlanızın canlı verilerine göre (Toprak Nemi: %$toprakNem, Sıcaklık: ${havaSicaklik.toStringAsFixed(1)}°C, Yağış İhtimali: %$yagisIhtimali) bitki gelişimi için nem dengesini %35-%45 aralığında tutmanız ve işlemlerinizi rüzgarsız sabah/akşam saatlerinde yapmanız önerilir.";
  }

  String? _sonGeminiHatasi;

  Future<String?> _geminiSdkIstegiAt(String tamPrompt) async {
    _sonGeminiHatasi = null;
    final key = geminiApiKey.trim();
    if (key.isEmpty || key == 'BURAYA_GEMINI_API_ANAHTARINI_YAZIN') {
      _sonGeminiHatasi = "API anahtarı girilmemiş";
      return null;
    }

    final List<String> modeller = [
      'gemini-3.5-flash-lite',
      'gemini-3.6-flash',
      'gemini-3.8-flash',
    ];

    for (final modelAdi in modeller) {
      try {
        final uri = Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/$modelAdi:generateContent',
        );
        final response = await http
            .post(
              uri,
              headers: {
                'Content-Type': 'application/json',
                'x-goog-api-key': key,
              },
              body: jsonEncode({
                'contents': [
                  {
                    'parts': [
                      {'text': tamPrompt}
                    ]
                  }
                ],
              }),
            )
            .timeout(const Duration(seconds: 20));

        if (response.statusCode == 200) {
          final data = jsonDecode(response.body);
          final candidates = data['candidates'] as List<dynamic>?;
          if (candidates != null && candidates.isNotEmpty) {
            final parts =
                candidates[0]['content']?['parts'] as List<dynamic>?;
            if (parts != null && parts.isNotEmpty) {
              final text = parts[0]['text']?.toString().trim();
              if (text != null && text.isNotEmpty) return text;
            }
          }
          _sonGeminiHatasi = "Boş yanıt döndü";
        } else {
          String mesaj = "HTTP ${response.statusCode}";
          try {
            final err = jsonDecode(response.body);
            final apiMsg = err['error']?['message']?.toString();
            if (apiMsg != null && apiMsg.isNotEmpty) {
              mesaj = "${response.statusCode}: $apiMsg";
            }
          } catch (_) {}
          _sonGeminiHatasi = mesaj;
          debugPrint("Gemini REST hatası ($modelAdi): $mesaj");
        }
      } catch (e) {
        _sonGeminiHatasi = e.toString();
        debugPrint("Gemini REST istisnası ($modelAdi): $e");
      }
    }
    return null;
  }

  Future<void> ozelSoruSor(String soru, {VoidCallback? onModalUpdate}) async {
    final temizSoru = soru.trim();
    if (temizSoru.isEmpty) return;

    FocusScope.of(context).unfocus();
    _soruController.clear();
    setState(() {
      aiYukleniyor = true;
      sonSorulanSoru = temizSoru;
      aiTavsiyeMetni = "Sorunuz değerlendiriliyor...";
      _aiSohbet.add({'rol': 'kullanici', 'metin': temizSoru});
    });
    onModalUpdate?.call();

    final String haftalikOzet = haftalikHava
        .take(5)
        .map((g) =>
            "${g.gunAdi}: ${g.maxSicaklik.round()}°/${g.minSicaklik.round()}°, yağış %${g.yagisIhtimali}")
        .join(", ");

    final String prompt =
        "Sen uzman bir Türk Ziraat Mühendisisin. Çiftçinin telefonda rahatça okuyabilmesi için gereksiz uzatmadan, net ve öz yanıt ver; cümlelerini asla yarım bırakma.\n"
        "İlk cümlede doğrudan net cevabı **kalın** ver, ardından yalnızca gerekli detayları kısa ve anlaşılır şekilde açıkla (maddeler arasında boş satır bırak).\n"
        "Çiftçinin Sorusu: $temizSoru\n"
        "Tarla Bilgisi: ${aktifTarla.sehir}, ${aktifTarla.ekin}, ${aktifTarla.dekar.toInt()} dekar.\n"
        "${_sensorPromptBilgisi()}\n"
        "Meteoroloji: Yağış ihtimali %$yagisIhtimali, 5 günlük hava: $haftalikOzet.";

    final String? cevap = await _geminiSdkIstegiAt(prompt);

    if (mounted) {
      final String nihaiCevap = cevap ??
          "${yerelSoruYanitla(temizSoru)}${_sonGeminiHatasi != null ? '\n\n(Yerel yanıt · Gemini: $_sonGeminiHatasi)' : ''}";
      setState(() {
        aiTavsiyeMetni = nihaiCevap;
        _aiSohbet.add({'rol': 'ai', 'metin': nihaiCevap});
        aiYukleniyor = false;
      });
      onModalUpdate?.call();
    }
  }

  Future<void> sulamaAnaliziYap({VoidCallback? onModalUpdate}) async {
    FocusScope.of(context).unfocus();
    setState(() {
      aiYukleniyor = true;
      sonSorulanSoru = null;
      aiTavsiyeMetni = "Tarla ve meteoroloji verileri analiz ediliyor...";
      _aiSohbet.add({
        'rol': 'kullanici',
        'metin': 'Güncel verilerle sulama analizi yap',
      });
    });
    onModalUpdate?.call();

    final String prompt =
        "Sen tecrübeli bir Türk Ziraat Mühendisisin. Aşağıdaki tarla verilerine göre çiftçiye şu 4 kısa maddeyle sulama kararı ver; madde başlıklarını **kalın** yaz ve her madde arasında boş satır bırak:\n"
        "1. **Durum:** (Sulama Yapma / Acil Sula / Beklemede Kal / Sensör Bekleniyor)\n\n"
        "2. **Ne Yapmalı?:** (1 cümle)\n\n"
        "3. **Sulama Vakti & Miktarı:** (1 cümle)\n\n"
        "4. **Kazanç:** (1 cümle)\n\n"
        "Tarla: ${aktifTarla.sehir}, ${aktifTarla.ekin}, ${aktifTarla.dekar.toInt()} Dekar.\n"
        "${_sensorPromptBilgisi()}\n"
        "24s Yağış İhtimali: %$yagisIhtimali, Beklenen Yağış: $beklenenYagisMm mm.";

    final String? cevap = await _geminiSdkIstegiAt(prompt);

    if (mounted) {
      final String nihaiCevap = cevap ??
          "${yerelAnalizUret()}${_sonGeminiHatasi != null ? '\n\n(Yerel yanıt · Gemini: $_sonGeminiHatasi)' : ''}";
      setState(() {
        aiTavsiyeMetni = nihaiCevap;
        _aiSohbet.add({'rol': 'ai', 'metin': nihaiCevap});
        aiYukleniyor = false;
      });
      onModalUpdate?.call();
    }
  }

  // =========================================================
  // MODALLAR (HAVA DETAY, GRAFİK, TARLA FORMU, AI TAM EKRAN)
  // =========================================================
  void _havaDetayEkraniAc({int baslangicGunIndex = 0}) {
    if (haftalikHava.isEmpty) return;
    int seciliGun = baslangicGunIndex;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AgroColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.78,
          minChildSize: 0.55,
          maxChildSize: 0.92,
          expand: false,
          builder: (context, scrollController) {
            return StatefulBuilder(
              builder: (context, setModalState) {
                final g = haftalikHava[seciliGun];
                return ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                  children: [
                    _modalHandle(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          "${aktifTarla.sehir} · 7 Günlük Tahmin",
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AgroColors.textPrimary,
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [AgroColors.slateDark, AgroColors.slateLight],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    "${g.gunAdi} · ${g.tarih}",
                                    style: const TextStyle(
                                      color: Colors.white60,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _havaAciklamasi(g.havaKodu),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 20,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                              Icon(
                                _havaIkonu(g.havaKodu),
                                size: 46,
                                color: _havaIkonRengi(g.havaKodu),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              _detayMiniBilgi(
                                "Sıcaklık",
                                "${g.maxSicaklik.round()}° / ${g.minSicaklik.round()}°",
                                Icons.thermostat_rounded,
                              ),
                              _detayMiniBilgi(
                                "Yağış",
                                "%${g.yagisIhtimali} (${g.yagisMm} mm)",
                                Icons.water_drop_rounded,
                              ),
                              _detayMiniBilgi(
                                "Rüzgar",
                                "${g.ruzgarHizi.round()} km/s",
                                Icons.air_rounded,
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.08),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.tips_and_updates_rounded,
                                  color: Color(0xFFFBBF24),
                                  size: 18,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    _gunlukZiraiNot(g),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12.5,
                                      height: 1.4,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      "Haftalık Görünüm",
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AgroColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    ...List.generate(haftalikHava.length, (i) {
                      final gun = haftalikHava[i];
                      final bool aktif = i == seciliGun;
                      return GestureDetector(
                        onTap: () => setModalState(() => seciliGun = i),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: aktif
                                ? AgroColors.sageSoft
                                : AgroColors.surfaceMuted,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: aktif
                                  ? AgroColors.pine
                                  : Colors.transparent,
                              width: 1.2,
                            ),
                          ),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 82,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      gun.gunAdi,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: aktif
                                            ? AgroColors.forest
                                            : AgroColors.textPrimary,
                                      ),
                                    ),
                                    Text(
                                      gun.tarih,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: AgroColors.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                _havaIkonu(gun.havaKodu),
                                color: AgroColors.water,
                                size: 22,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _havaAciklamasi(gun.havaKodu),
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: AgroColors.textPrimary,
                                      ),
                                    ),
                                    Text(
                                      "Yağış %${gun.yagisIhtimali} · ${gun.yagisMm} mm",
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: AgroColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Text(
                                "${gun.maxSicaklik.round()}° / ${gun.minSicaklik.round()}°",
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _detayMiniBilgi(String baslik, String deger, IconData ikon) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(ikon, color: Colors.white60, size: 14),
            const SizedBox(width: 4),
            Text(baslik,
                style: const TextStyle(color: Colors.white60, fontSize: 11.5)),
          ],
        ),
        const SizedBox(height: 3),
        Text(
          deger,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: 13.5,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  void _aiTamEkranAc({String? baslangicSoru, bool otomatikAnaliz = false}) {
    final ScrollController chatScrollController = ScrollController();
    final double ekranYuksekligi = MediaQuery.of(context).size.height;
    final double ustGuvenli = MediaQuery.of(context).padding.top;

    void enAltaKaydir() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (chatScrollController.hasClients) {
          chatScrollController.animateTo(
            chatScrollController.position.maxScrollExtent,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
          );
        }
      });
    }

    bool baslangicTetiklendi = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AgroColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            void modalGuncelle() {
              setModalState(() {});
              enAltaKaydir();
            }

            if (!baslangicTetiklendi) {
              baslangicTetiklendi = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (otomatikAnaliz) {
                  sulamaAnaliziYap(onModalUpdate: modalGuncelle);
                } else if (baslangicSoru != null &&
                    baslangicSoru.trim().isNotEmpty) {
                  ozelSoruSor(baslangicSoru, onModalUpdate: modalGuncelle);
                }
              });
            }

            final double klavyeYuksekligi =
                MediaQuery.of(context).viewInsets.bottom;
            final double kullanilabilirYukseklik =
                ekranYuksekligi - klavyeYuksekligi - ustGuvenli - 48;
            final double pencereYuksekligi = kullanilabilirYukseklik > 0
                ? kullanilabilirYukseklik.clamp(0.0, ekranYuksekligi * 0.82).toDouble().toDouble()
                : 0.0;
            final bool hazirSorulariGoster = pencereYuksekligi > 360;

            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 12,
                bottom: klavyeYuksekligi + 16,
              ),
              child: SizedBox(
                height: pencereYuksekligi,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _modalHandle(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: AgroColors.sageSoft,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Icon(
                                Icons.auto_awesome_rounded,
                                color: AgroColors.pine,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  "Ziraat Danışmanı",
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    color: AgroColors.textPrimary,
                                  ),
                                ),
                                Text(
                                  "${aktifTarla.sehir} · ${aktifTarla.ekin} · Nem ${_sonVeriZamani != null ? '%$toprakNem' : '--'}",
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AgroColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 44,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: AgroColors.forest,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: aiYukleniyor
                            ? null
                            : () => sulamaAnaliziYap(
                                  onModalUpdate: modalGuncelle,
                                ),
                        icon: const Icon(Icons.analytics_outlined, size: 18),
                        label: const Text(
                          "Güncel Verilerle Sulama Analizi Yap",
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AgroColors.background,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: AgroColors.border),
                        ),
                        child: _aiSohbet.isEmpty && !aiYukleniyor
                            ? SingleChildScrollView(
                                child: Align(
                                  alignment: Alignment.topLeft,
                                  child: Container(
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(
                                      color: AgroColors.surface,
                                      borderRadius: BorderRadius.circular(16),
                                      border:
                                          Border.all(color: AgroColors.border),
                                    ),
                                    child: AiFormattedText(
                                      metin: aiTavsiyeMetni,
                                    ),
                                  ),
                                ),
                              )
                            : ListView.builder(
                                controller: chatScrollController,
                                itemCount:
                                    _aiSohbet.length + (aiYukleniyor ? 1 : 0),
                                itemBuilder: (context, index) {
                                  if (index == _aiSohbet.length) {
                                    return Align(
                                      alignment: Alignment.centerLeft,
                                      child: Container(
                                        margin: const EdgeInsets.only(top: 6),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 14, vertical: 10),
                                        decoration: BoxDecoration(
                                          color: AgroColors.surface,
                                          borderRadius:
                                              BorderRadius.circular(16),
                                          border: Border.all(
                                              color: AgroColors.border),
                                        ),
                                        child: const Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            SizedBox(
                                              width: 14,
                                              height: 14,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: AgroColors.pine,
                                              ),
                                            ),
                                            SizedBox(width: 10),
                                            Text(
                                              "Yanıt hazırlanıyor...",
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                color: AgroColors.textSecondary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  }

                                  final mesaj = _aiSohbet[index];
                                  final bool kullaniciMi =
                                      mesaj['rol'] == 'kullanici';

                                  if (kullaniciMi) {
                                    return Align(
                                      alignment: Alignment.centerRight,
                                      child: Container(
                                        margin:
                                            const EdgeInsets.only(bottom: 10),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 14, vertical: 10),
                                        decoration: BoxDecoration(
                                          color: AgroColors.forest,
                                          borderRadius:
                                              BorderRadius.circular(16),
                                        ),
                                        child: Text(
                                          mesaj['metin'] ?? '',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                    );
                                  }

                                  return Align(
                                    alignment: Alignment.centerLeft,
                                    child: Container(
                                      margin: const EdgeInsets.only(bottom: 12),
                                      padding: const EdgeInsets.all(14),
                                      decoration: BoxDecoration(
                                        color: AgroColors.surface,
                                        borderRadius: BorderRadius.circular(16),
                                        border: Border.all(
                                            color: AgroColors.border),
                                      ),
                                      child: AiFormattedText(
                                        metin: mesaj['metin'] ?? '',
                                      ),
                                    ),
                                  );
                                },
                              ),
                      ),
                    ),
                    if (hazirSorulariGoster) ...[
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 36,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: hazirSorular.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(width: 8),
                          itemBuilder: (context, i) {
                            return ActionChip(
                              backgroundColor: AgroColors.surfaceMuted,
                              side: BorderSide.none,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(20),
                              ),
                              label: Text(
                                hazirSorular[i],
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AgroColors.textPrimary,
                                ),
                              ),
                              onPressed: aiYukleniyor
                                  ? null
                                  : () async {
                                      await ozelSoruSor(
                                        hazirSorular[i],
                                        onModalUpdate: modalGuncelle,
                                      );
                                    },
                            );
                          },
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _soruController,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (val) async {
                              if (!aiYukleniyor && val.trim().isNotEmpty) {
                                await ozelSoruSor(
                                  val,
                                  onModalUpdate: modalGuncelle,
                                );
                              }
                            },
                            decoration: InputDecoration(
                              hintText: "Sorunuzu yazın...",
                              filled: true,
                              fillColor: AgroColors.surfaceMuted,
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 14),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          height: 48,
                          width: 48,
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: AgroColors.forest,
                              padding: EdgeInsets.zero,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            onPressed: aiYukleniyor
                                ? null
                                : () async {
                                    if (_soruController.text
                                        .trim()
                                        .isNotEmpty) {
                                      await ozelSoruSor(
                                        _soruController.text,
                                        onModalUpdate: modalGuncelle,
                                      );
                                    }
                                  },
                            child: aiYukleniyor
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.arrow_upward_rounded),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    ).whenComplete(() {
      chatScrollController.dispose();
      _aiSohbet.clear();
    });
  }

  void _gecmisGrafikPenceresiAc({
    required String baslik,
    required String birim,
    required List<double> degerler,
    required Color renk,
    required IconData ikon,
  }) {
    final double ortalama =
        degerler.reduce((a, b) => a + b) / degerler.length;
    final double enYuksek = degerler.reduce((a, b) => a > b ? a : b);
    final double enDusuk = degerler.reduce((a, b) => a < b ? a : b);

    showModalBottomSheet(
      context: context,
      backgroundColor: AgroColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _modalHandle(),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: renk.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(ikon, color: renk, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    "Son 7 Günlük $baslik",
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: AgroColors.textPrimary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: _ozetStatKutusu(
                      "Ortalama",
                      birim == "%"
                          ? "%${ortalama.toStringAsFixed(1)}"
                          : "${ortalama.toStringAsFixed(1)}°",
                      renk,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ozetStatKutusu(
                      "En Düşük",
                      birim == "%"
                          ? "%${enDusuk.toInt()}"
                          : "${enDusuk.toStringAsFixed(1)}°",
                      AgroColors.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ozetStatKutusu(
                      "En Yüksek",
                      birim == "%"
                          ? "%${enYuksek.toInt()}"
                          : "${enYuksek.toStringAsFixed(1)}°",
                      AgroColors.amber,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Container(
                height: 190,
                padding: const EdgeInsets.fromLTRB(14, 24, 14, 12),
                decoration: BoxDecoration(
                  color: AgroColors.background,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AgroColors.border),
                ),
                child: Column(
                  children: [
                    Expanded(
                      child: CustomPaint(
                        size: const Size(double.infinity, double.infinity),
                        painter: CizgiGrafikPainter(
                          degerler: degerler,
                          renk: renk,
                          birim: birim,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: gecmisGunEtiketleri
                          .map(
                            (gun) => Text(
                              gun,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: gun == "Bugün"
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: gun == "Bugün"
                                    ? AgroColors.textPrimary
                                    : AgroColors.textMuted,
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _ozetStatKutusu(String etiket, String deger, Color renk) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      decoration: BoxDecoration(
        color: AgroColors.surfaceMuted,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          Text(
            etiket,
            style: const TextStyle(
              fontSize: 11,
              color: AgroColors.textSecondary,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            deger,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: renk,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  void _tarlaFormuAc({TarlaModel? duzenlenecekTarla, int? index}) {
    final bool duzenlemeModu = duzenlenecekTarla != null;
    final TextEditingController adController = TextEditingController(
      text: duzenlemeModu
          ? duzenlenecekTarla.ad
          : "${tarlalar.length + 1}. Tarla",
    );
    String seciliSehir = duzenlemeModu ? duzenlenecekTarla.sehir : "Sivas";
    String seciliEkin = duzenlemeModu ? duzenlenecekTarla.ekin : "Buğday";
    double seciliDekar = duzenlemeModu ? duzenlenecekTarla.dekar : 25.0;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AgroColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 12,
                bottom: MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _modalHandle(),
                  Text(
                    duzenlemeModu ? "Tarla Bilgilerini Düzenle" : "Yeni Tarla Ekle",
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: AgroColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: adController,
                    decoration: InputDecoration(
                      labelText: "Tarla Adı",
                      prefixIcon: const Icon(Icons.label_outline_rounded),
                      filled: true,
                      fillColor: AgroColors.surfaceMuted,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: seciliSehir,
                    decoration: InputDecoration(
                      labelText: "Şehir",
                      prefixIcon: const Icon(Icons.location_on_outlined),
                      filled: true,
                      fillColor: AgroColors.surfaceMuted,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    items: sehirKoordinatlari.keys
                        .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                        .toList(),
                    onChanged: (val) {
                      if (val != null) setModalState(() => seciliSehir = val);
                    },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: seciliEkin,
                    decoration: InputDecoration(
                      labelText: "Ekili Ürün",
                      prefixIcon: const Icon(Icons.eco_outlined),
                      filled: true,
                      fillColor: AgroColors.surfaceMuted,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    items: ekinListesi
                        .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                        .toList(),
                    onChanged: (val) {
                      if (val != null) setModalState(() => seciliEkin = val);
                    },
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        "Alan Büyüklüğü",
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: AgroColors.textSecondary,
                        ),
                      ),
                      Text(
                        "${seciliDekar.toInt()} Dekar",
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AgroColors.pine,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: seciliDekar,
                    activeColor: AgroColors.pine,
                    min: 5,
                    max: 200,
                    divisions: 39,
                    onChanged: (val) => setModalState(() => seciliDekar = val),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 52,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: AgroColors.forest,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: () async {
                        final String tarlaAdi = adController.text.trim().isEmpty
                            ? "Tarla ${tarlalar.length + 1}"
                            : adController.text.trim();

                        setState(() {
                          if (duzenlemeModu && index != null) {
                            tarlalar[index] = TarlaModel(
                              id: duzenlenecekTarla.id,
                              ad: tarlaAdi,
                              sehir: seciliSehir,
                              ekin: seciliEkin,
                              dekar: seciliDekar,
                              mqttTopic: duzenlenecekTarla.mqttTopic,
                            );
                          } else {
                            final yeniNo = tarlalar.length + 1;
                            tarlalar.add(TarlaModel(
                              id: DateTime.now()
                                  .millisecondsSinceEpoch
                                  .toString(),
                              ad: tarlaAdi,
                              sehir: seciliSehir,
                              ekin: seciliEkin,
                              dekar: seciliDekar,
                              mqttTopic: "agrosense/tarla0$yeniNo/veri",
                            ));
                            aktifTarlaIndex = tarlalar.length - 1;
                          }
                        });

                        await _tarlalariKaydet();
                        _mqttTopicGuncelle();
                        _esp32KonumGonder();
                        havaDurumuCek();
                        if (mounted) Navigator.pop(ctx);
                      },
                      child: Text(
                        duzenlemeModu ? "Değişiklikleri Kaydet" : "Tarlayı Ekle",
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _modalHandle() {
    return Center(
      child: Container(
        width: 40,
        height: 4,
        margin: const EdgeInsets.only(bottom: 14),
        decoration: BoxDecoration(
          color: AgroColors.border,
          borderRadius: BorderRadius.circular(10),
        ),
      ),
    );
  }

  // =========================================================
  // ANA YAPI VE NAVİGASYON
  // =========================================================
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            _ustBaslik(),
            Expanded(
              child: _seciliSekme == 0
                  ? _anaPanelEkrani()
                  : _tarlalarimEkrani(),
            ),
          ],
        ),
      ),
      floatingActionButton: _seciliSekme == 0
          ? _yuzenAiButonuVeOneri()
          : FloatingActionButton.extended(
              backgroundColor: AgroColors.forest,
              foregroundColor: Colors.white,
              elevation: 2,
              onPressed: () => _tarlaFormuAc(),
              icon: const Icon(Icons.add_rounded),
              label: const Text(
                "Yeni Tarla",
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: AgroColors.surface,
          border: Border(top: BorderSide(color: AgroColors.border)),
        ),
        child: NavigationBar(
          height: 68,
          backgroundColor: AgroColors.surface,
          indicatorColor: AgroColors.sageSoft,
          selectedIndex: _seciliSekme,
          onDestinationSelected: (index) =>
              setState(() => _seciliSekme = index),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.space_dashboard_outlined,
                  color: AgroColors.textSecondary),
              selectedIcon:
                  Icon(Icons.space_dashboard_rounded, color: AgroColors.forest),
              label: 'Panel',
            ),
            NavigationDestination(
              icon: Icon(Icons.landscape_outlined,
                  color: AgroColors.textSecondary),
              selectedIcon:
                  Icon(Icons.landscape_rounded, color: AgroColors.forest),
              label: 'Tarlalarım',
            ),
          ],
        ),
      ),
    );
  }

  Widget _ustBaslik() {
    final Color durumRengi = !mqttBagli
        ? const Color(0xFFFCA5A5)
        : (kartBagli ? AgroColors.sage : const Color(0xFFFCD34D));
    final String durumMetni =
        !mqttBagli ? "Bağlanıyor" : (kartBagli ? "Canlı" : "Kart Yok");
    final double ustBosluk = MediaQuery.of(context).padding.top;

    return Container(
      padding: EdgeInsets.fromLTRB(18, ustBosluk + 8, 18, 11),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [AgroColors.slateDark, AgroColors.slateLight],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: Colors.white.withOpacity(0.14),
                  ),
                ),
                child: const Icon(
                  Icons.eco_rounded,
                  color: AgroColors.sage,
                  size: 20,
                ),
              ),
              const SizedBox(width: 11),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    "AgroSense",
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                      color: Colors.white,
                    ),
                  ),
                  Text(
                    aktifTarla.ad,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: Colors.white70,
                    ),
                  ),
                ],
              ),
            ],
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.10),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white.withOpacity(0.16)),
            ),
            child: Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: durumRengi,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  durumMetni,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: durumRengi,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // =========================================================
  // SEKME 1: ANA PANEL
  // =========================================================
  Widget _anaPanelEkrani() {
    final GunlukHava bugunHava = haftalikHava.isNotEmpty
        ? haftalikHava[0]
        : GunlukHava(
            tarih: "",
            gunAdi: "Bugün",
            havaKodu: 1,
            maxSicaklik: 19,
            minSicaklik: 6,
            yagisIhtimali: yagisIhtimali,
            yagisMm: beklenenYagisMm,
          );

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _tarlaOzetSeridi(),
          const SizedBox(height: 10),
          _havaDurumuKarti(bugunHava),
          const SizedBox(height: 10),
          _sensorBentoAlani(),
          const SizedBox(height: 10),
          _sulamaKontrolKarti(),
          const SizedBox(height: 72),
        ],
      ),
    );
  }

  Widget _tarlaOzetSeridi() {
    return GestureDetector(
      onTap: () => _tarlaFormuAc(
        duzenlenecekTarla: aktifTarla,
        index: aktifTarlaIndex,
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: AgroDecorations.card(radius: 14, elevated: false),
        child: Row(
          children: [
            const Icon(Icons.location_on_outlined,
                size: 17, color: AgroColors.pine),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                "${aktifTarla.sehir} · ${aktifTarla.ekin} · ${aktifTarla.dekar.toInt()} Dekar",
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: AgroColors.textPrimary,
                ),
              ),
            ),
            Text(
              kartBagli ? "Son $sonGuncelleme" : "Düzenle",
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AgroColors.textMuted,
              ),
            ),
            const SizedBox(width: 2),
            const Icon(Icons.chevron_right_rounded,
                size: 18, color: AgroColors.textMuted),
          ],
        ),
      ),
    );
  }

  Widget _sensorBentoAlani() {
    final bool veriVar = _sonVeriZamani != null;
    final bool nemKritik = toprakNem < 35;
    final bool nemYuksek = toprakNem > 45;
    final Color nemRengi = !veriVar
        ? AgroColors.textMuted
        : (nemKritik
            ? AgroColors.coral
            : (nemYuksek ? AgroColors.water : AgroColors.pine));
    final String nemDurumu = !veriVar
        ? "Bekleniyor"
        : (nemKritik ? "Düşük" : (nemYuksek ? "Yüksek" : "İdeal"));

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
        // TOPRAK NEMİ KARTI
        Expanded(
          flex: 11,
          child: GestureDetector(
            onTap: () => _gecmisGrafikPenceresiAc(
              baslik: "Toprak Nemi",
              birim: "%",
              degerler: haftalikToprakNem,
              renk: AgroColors.pine,
              ikon: Icons.water_drop_rounded,
            ),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: AgroDecorations.card(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        "Toprak Nemi",
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AgroColors.textSecondary,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: nemRengi.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          nemDurumu,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: nemRengi,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        veriVar ? "$toprakNem" : "--",
                        style: TextStyle(
                          fontSize: 34,
                          fontWeight: FontWeight.w800,
                          color: nemRengi,
                          height: 1,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (veriVar) ...[
                        const SizedBox(width: 2),
                        Text(
                          "%",
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: nemRengi.withOpacity(0.8),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: veriVar ? (toprakNem.clamp(0, 100)) / 100.0 : 0.0,
                      minHeight: 6,
                      backgroundColor: AgroColors.surfaceMuted,
                      valueColor: AlwaysStoppedAnimation<Color>(nemRengi),
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        "İdeal %35-45",
                        style: TextStyle(
                          fontSize: 11,
                          color: AgroColors.textMuted,
                        ),
                      ),
                      Icon(Icons.show_chart_rounded,
                          size: 15, color: AgroColors.textMuted),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        // ORTAM SICAKLIĞI VE HAVA NEMİ KARTI
        Expanded(
          flex: 10,
          child: GestureDetector(
            onTap: () => _gecmisGrafikPenceresiAc(
              baslik: "Hava Sıcaklığı",
              birim: "°C",
              degerler: haftalikSicaklik,
              renk: AgroColors.amber,
              ikon: Icons.thermostat_rounded,
            ),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: AgroDecorations.card(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        "Ortam Koşulları",
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AgroColors.textSecondary,
                        ),
                      ),
                      Icon(Icons.thermostat_rounded,
                          size: 18, color: AgroColors.amber),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    !veriVar
                        ? "--"
                        : (dhtHatasi
                            ? "Hata"
                            : "${havaSicaklik.toStringAsFixed(1)}°"),
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w800,
                      color: !veriVar
                          ? AgroColors.textMuted
                          : (dhtHatasi
                              ? AgroColors.coral
                              : AgroColors.textPrimary),
                      height: 1,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: AgroColors.surfaceMuted,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          "Bağıl Nem",
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AgroColors.textSecondary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Text(
                          (!veriVar || dhtHatasi)
                              ? "--"
                              : "%${havaNem.toInt()}",
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AgroColors.textPrimary,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
    );
  }

  Future<void> _ozelSureDialogAc() async {
    double geciciSure = seciliSulamaSuresi.clamp(0.5, 30.0);
    final TextEditingController controller =
        TextEditingController(text: _sureEtiketi(geciciSure));

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: AgroColors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(22),
              ),
              title: const Text(
                "Özel Sulama Süresi",
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: AgroColors.textPrimary,
                ),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    "Pompanın çalışacağı süreyi girin (0.5–30 saniye).",
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AgroColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: controller,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                    ],
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: AgroColors.water,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                    decoration: InputDecoration(
                      suffixText: "sn",
                      filled: true,
                      fillColor: AgroColors.surfaceMuted,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onChanged: (val) {
                      final parsed = double.tryParse(val.replaceAll(',', '.'));
                      if (parsed != null) {
                        setDialogState(() {
                          geciciSure = parsed.clamp(0.5, 30.0);
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  Slider(
                    value: geciciSure,
                    min: 0.5,
                    max: 30.0,
                    divisions: 59,
                    activeColor: AgroColors.water,
                    onChanged: (val) {
                      final yuvarlanmis = (val * 2).round() / 2.0;
                      setDialogState(() {
                        geciciSure = yuvarlanmis.clamp(0.5, 30.0);
                        controller.text = _sureEtiketi(geciciSure);
                        controller.selection = TextSelection.fromPosition(
                          TextPosition(offset: controller.text.length),
                        );
                      });
                    },
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text(
                    "İptal",
                    style: TextStyle(color: AgroColors.textSecondary),
                  ),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AgroColors.water,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: () {
                    final parsed = double.tryParse(
                            controller.text.trim().replaceAll(',', '.')) ??
                        geciciSure;
                    final yuvarlanmis =
                        ((parsed * 2).round() / 2.0).clamp(0.5, 30.0);
                    setState(() {
                      seciliSulamaSuresi = yuvarlanmis;
                    });
                    Navigator.pop(ctx);
                  },
                  child: const Text("Uygula"),
                ),
              ],
            );
          },
        );
      },
    );
    controller.dispose();
  }

  Widget _sulamaKontrolKarti() {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: AgroDecorations.card(
        color: pompaCalisiyor
            ? const Color(0xFFE9F4FB)
            : const Color(0xFFF2F8FC),
        borderColor: pompaCalisiyor
            ? AgroColors.water
            : const Color(0xFFD5E7F3),
        borderWidth: pompaCalisiyor ? 1.6 : 1,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: pompaCalisiyor
                          ? AgroColors.waterSoft
                          : Colors.white.withOpacity(0.85),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.water_rounded,
                      size: 20,
                      color: AgroColors.water,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Sulama Kontrolü",
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          color: AgroColors.textPrimary,
                        ),
                      ),
                      Text(
                        "Röle ve otomasyon yönetimi",
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AgroColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: pompaCalisiyor
                      ? AgroColors.waterSoft
                      : Colors.white.withOpacity(0.85),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  pompaCalisiyor ? "Çalışıyor" : "Hazır",
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: pompaCalisiyor
                        ? AgroColors.water
                        : AgroColors.textSecondary,
                  ),
                ),
              ),
            ]
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.85),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Otomatik Sulama",
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: AgroColors.textPrimary,
                      ),
                    ),
                    Text(
                      "Yağış yoksa nem %35 altında tetiklenir",
                      style: TextStyle(
                        fontSize: 11,
                        color: AgroColors.textMuted,
                      ),
                    ),
                  ],
                ),
                Switch.adaptive(
                  value: otoSulamaAcik,
                  activeColor: AgroColors.pine,
                  onChanged: otoSulamaAyarla,
                ),
              ],
            ),
          ),
          if (otoSulamaAcik && yagisErtelemeAktif) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: AgroColors.waterSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Row(
                children: [
                  Icon(Icons.water_drop_rounded,
                      size: 18, color: AgroColors.water),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      "Yakında yağış beklendiği için otomatik sulama geçici olarak ertelendi.",
                      style: TextStyle(
                        fontSize: 12,
                        color: AgroColors.water,
                        fontWeight: FontWeight.w600,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (!otoSulamaAcik && otoUyari.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: AgroColors.amberSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      size: 18, color: AgroColors.amber),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      otoUyari,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF92400E),
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          // SEGMENTED SÜRE SEÇİCİ + BUTON
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.75),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    ...[2.0, 5.0, 10.0].map((sn) {
                      final bool secili = seciliSulamaSuresi == sn;
                      return GestureDetector(
                        onTap: pompaCalisiyor
                            ? null
                            : () => setState(() => seciliSulamaSuresi = sn),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 9),
                          decoration: BoxDecoration(
                            color:
                                secili ? AgroColors.surface : Colors.transparent,
                            borderRadius: BorderRadius.circular(9),
                            boxShadow: secili
                                ? [
                                    BoxShadow(
                                      color: Colors.black.withOpacity(0.06),
                                      blurRadius: 6,
                                      offset: const Offset(0, 2),
                                    ),
                                  ]
                                : null,
                          ),
                          child: Text(
                            "${_sureEtiketi(sn)}s",
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight:
                                  secili ? FontWeight.w700 : FontWeight.w500,
                              color: secili
                                  ? AgroColors.textPrimary
                                  : AgroColors.textSecondary,
                            ),
                          ),
                        ),
                      );
                    }),
                    Builder(
                      builder: (context) {
                        final bool ozelSecili =
                            ![2.0, 5.0, 10.0].contains(seciliSulamaSuresi);
                        return GestureDetector(
                          onTap: pompaCalisiyor ? null : _ozelSureDialogAc,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 9),
                            decoration: BoxDecoration(
                              color: ozelSecili
                                  ? AgroColors.surface
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(9),
                              boxShadow: ozelSecili
                                  ? [
                                      BoxShadow(
                                        color: Colors.black.withOpacity(0.06),
                                        blurRadius: 6,
                                        offset: const Offset(0, 2),
                                      ),
                                    ]
                                  : null,
                            ),
                            child: ozelSecili
                                ? Text(
                                    "${_sureEtiketi(seciliSulamaSuresi)}s",
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: AgroColors.water,
                                    ),
                                  )
                                : const Icon(
                                    Icons.tune_rounded,
                                    size: 17,
                                    color: AgroColors.textSecondary,
                                  ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 46,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: pompaCalisiyor
                          ? AgroColors.coral
                          : AgroColors.water,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () =>
                        sulamaKomutuGonder(baslat: !pompaCalisiyor),
                    icon: Icon(
                      pompaCalisiyor
                          ? Icons.stop_rounded
                          : Icons.play_arrow_rounded,
                      size: 20,
                    ),
                    label: Text(
                      pompaCalisiyor
                          ? "Durdur"
                          : "Sula (${_sureEtiketi(seciliSulamaSuresi)} sn)",
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _havaDurumuKarti(GunlukHava bugunHava) {
    return GestureDetector(
      onTap: () => _havaDetayEkraniAc(baslangicGunIndex: 0),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [AgroColors.slateDark, AgroColors.slateLight],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(22),
          boxShadow: [
            BoxShadow(
              color: AgroColors.slateDark.withOpacity(0.18),
              blurRadius: 16,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          "${aktifTarla.sehir} Hava Durumu",
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (havaYukleniyor) ...[
                          const SizedBox(width: 8),
                          const SizedBox(
                            width: 11,
                            height: 11,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white60,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          "${bugunHava.maxSicaklik.round()}°",
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 32,
                            fontWeight: FontWeight.w800,
                            height: 1,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          "/ ${bugunHava.minSicaklik.round()}° · ${_havaAciklamasi(bugunHava.havaKodu)}",
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                Icon(
                  _havaIkonu(bugunHava.havaKodu),
                  color: _havaIkonRengi(bugunHava.havaKodu),
                  size: 38,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  "Yağış ihtimali %$yagisIhtimali · $beklenenYagisMm mm",
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                  ),
                ),
                const Text(
                  "7 Günlük Detay ›",
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 74,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: haftalikHava.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, i) {
                  final g = haftalikHava[i];
                  final bool bugunMu = i == 0;
                  return GestureDetector(
                    onTap: () => _havaDetayEkraniAc(baslangicGunIndex: i),
                    child: Container(
                      width: 62,
                      padding: const EdgeInsets.symmetric(
                          vertical: 8, horizontal: 4),
                      decoration: BoxDecoration(
                        color: bugunMu
                            ? Colors.white.withOpacity(0.16)
                            : Colors.white.withOpacity(0.06),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: bugunMu
                              ? Colors.white30
                              : Colors.white.withOpacity(0.08),
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            g.gunAdi,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight:
                                  bugunMu ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                          Icon(
                            _havaIkonu(g.havaKodu),
                            color: _havaIkonRengi(g.havaKodu),
                            size: 20,
                          ),
                          Text(
                            "${g.maxSicaklik.round()}°/${g.minSicaklik.round()}°",
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _yuzenAiButonuVeOneri() {
    final bool oneriVar = _proaktifBaslik != null && _proaktifOneri != null;
    final Color vurguRenk =
        _proaktifKritikMi ? AgroColors.coral : AgroColors.amber;
    final double balonMaxGenislik =
        (MediaQuery.of(context).size.width - 175).clamp(170.0, 260.0);

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 240),
          transitionBuilder: (child, anim) => FadeTransition(
            opacity: anim,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0.12, 0),
                end: Offset.zero,
              ).animate(anim),
              child: child,
            ),
          ),
          child: (_proaktifBalonAcik && oneriVar)
              ? Container(
                  key: ValueKey(_sonProaktifKod),
                  width: balonMaxGenislik,
                  margin: const EdgeInsets.only(right: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AgroColors.surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: vurguRenk.withOpacity(0.55),
                      width: 1.4,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.10),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: vurguRenk.withOpacity(0.14),
                              borderRadius: BorderRadius.circular(7),
                            ),
                            child: Icon(
                              _proaktifKritikMi
                                  ? Icons.priority_high_rounded
                                  : Icons.tips_and_updates_rounded,
                              size: 14,
                              color: vurguRenk,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _proaktifBaslik!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: AgroColors.textPrimary,
                              ),
                            ),
                          ),
                          GestureDetector(
                            onTap: () =>
                                setState(() => _proaktifBalonAcik = false),
                            child: const Padding(
                              padding: EdgeInsets.all(2),
                              child: Icon(
                                Icons.close_rounded,
                                size: 16,
                                color: AgroColors.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _proaktifOneri!,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.35,
                          color: AgroColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: GestureDetector(
                          onTap: () {
                            final String baslik = _proaktifBaslik ?? "";
                            final String oneri = _proaktifOneri ?? "";
                            final bool sulamaKonusu =
                                _sonProaktifKod.contains("nem") ||
                                    _sonProaktifKod == "oto_hata";
                            setState(() => _proaktifBalonAcik = false);
                            if (sulamaKonusu) {
                              _aiTamEkranAc(otomatikAnaliz: true);
                            } else {
                              _aiTamEkranAc(
                                baslangicSoru:
                                    "$baslik ($oneri) Bu durumda tarlam için ne yapmalıyım?",
                              );
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: AgroColors.forest,
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  "Detaylı Analiz",
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white,
                                  ),
                                ),
                                SizedBox(width: 4),
                                Icon(
                                  Icons.arrow_forward_rounded,
                                  size: 12,
                                  color: Colors.white,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : const SizedBox.shrink(),
        ),
        Stack(
          clipBehavior: Clip.none,
          children: [
            FloatingActionButton.extended(
              backgroundColor: AgroColors.forest,
              foregroundColor: Colors.white,
              elevation: 4,
              onPressed: () {
                if (oneriVar && !_proaktifBalonAcik) {
                  setState(() => _proaktifBalonAcik = true);
                } else {
                  _aiTamEkranAc();
                }
              },
              icon: const Icon(Icons.auto_awesome_rounded,
                  color: AgroColors.sage, size: 20),
              label: const Text(
                "Ziraat AI",
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
              ),
            ),
            if (oneriVar && !_proaktifBalonAcik)
              Positioned(
                top: -2,
                right: -2,
                child: Container(
                  width: 13,
                  height: 13,
                  decoration: BoxDecoration(
                    color: vurguRenk,
                    shape: BoxShape.circle,
                    border: Border.all(color: AgroColors.background, width: 2),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  // =========================================================
  // SEKME 2: TARLALARIM
  // =========================================================
  Widget _tarlalarimEkrani() {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 90),
      itemCount: tarlalar.length,
      itemBuilder: (context, index) {
        final tarla = tarlalar[index];
        final bool seciliMi = index == aktifTarlaIndex;

        return GestureDetector(
          onTap: () async {
            setState(() {
              aktifTarlaIndex = index;
              _seciliSekme = 0;
            });
            await _tarlalariKaydet();
            _mqttTopicGuncelle();
            havaDurumuCek();
          },
          child: Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(16),
            decoration: AgroDecorations.card(
              borderColor: seciliMi ? AgroColors.pine : AgroColors.border,
              borderWidth: seciliMi ? 1.6 : 1,
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: seciliMi
                        ? AgroColors.forest
                        : AgroColors.surfaceMuted,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.eco_rounded,
                    color: seciliMi ? AgroColors.sage : AgroColors.textSecondary,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              tarla.ad,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: AgroColors.textPrimary,
                              ),
                            ),
                          ),
                          if (seciliMi) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: AgroColors.sageSoft,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: const Text(
                                "Aktif",
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: AgroColors.pine,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        "${tarla.sehir} · ${tarla.ekin} · ${tarla.dekar.toInt()} Dekar",
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AgroColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        tarla.mqttTopic,
                        style: const TextStyle(
                          fontSize: 11,
                          fontFamily: 'monospace',
                          color: AgroColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(
                    Icons.edit_outlined,
                    color: AgroColors.textSecondary,
                    size: 20,
                  ),
                  onPressed: () =>
                      _tarlaFormuAc(duzenlenecekTarla: tarla, index: index),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
