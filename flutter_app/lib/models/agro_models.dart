class TarlaModel {
  String id;
  String ad;
  String sehir;
  String ekin;
  double dekar;
  String mqttTopic;

  TarlaModel({
    required this.id,
    required this.ad,
    required this.sehir,
    required this.ekin,
    required this.dekar,
    this.mqttTopic = "agrosense/tarla01/veri",
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'ad': ad,
        'sehir': sehir,
        'ekin': ekin,
        'dekar': dekar,
        'mqttTopic': mqttTopic,
      };

  factory TarlaModel.fromJson(Map<String, dynamic> json) => TarlaModel(
        id: json['id'],
        ad: json['ad'],
        sehir: json['sehir'],
        ekin: json['ekin'],
        dekar: (json['dekar'] as num).toDouble(),
        mqttTopic: json['mqttTopic'] ?? "agrosense/tarla01/veri",
      );
}

class GunlukHava {
  final String tarih;
  final String gunAdi;
  final int havaKodu;
  final double maxSicaklik;
  final double minSicaklik;
  final int yagisIhtimali;
  final double yagisMm;
  final double ruzgarHizi;

  GunlukHava({
    required this.tarih,
    required this.gunAdi,
    required this.havaKodu,
    required this.maxSicaklik,
    required this.minSicaklik,
    required this.yagisIhtimali,
    required this.yagisMm,
    this.ruzgarHizi = 12.0,
  });
}
