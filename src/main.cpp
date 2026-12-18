#include <Arduino.h>
#include <WiFi.h>
#include <HTTPClient.h>
#include <PubSubClient.h>
#include <DHT.h>
#include <ArduinoJson.h>
#include <Preferences.h>
#include "secrets.h"

// =========================================================
// 1. DONANIM PIN TANIMLAMALARI
// =========================================================
#define DHTPIN   4        // DHT11 Data kablosu -> A1 (GPIO 4)
#define DHTTYPE  DHT11
#define SOIL_PIN 34       // Kapasitif Sensör AOUT -> A3 (GPIO 34)
#define ROLE_PIN 26       // 1 Kanal 5V Röle IN -> D2 (GPIO 26)

#define ROLE_ACTIVE_LOW 1

const int KURU_DEGER  = 2530;
const int ISLAK_DEGER = 1025;

// =========================================================
// 2. AĞ VE MQTT AYARLARI (Wi-Fi bilgileri include/secrets.h dosyasindan alinir)
// =========================================================
const char* MQTT_BROKER      = "broker.emqx.io";
const int   MQTT_PORT        = 1883;
const char* MQTT_TOPIC_VERI  = "agrosense/tarla01/veri";
const char* MQTT_TOPIC_KOMUT = "agrosense/tarla01/komut";

// =========================================================
// 3. TARLA VE ÜRÜN KİMLİĞİ
// =========================================================
const char* CIHAZ_ID    = "AgroSense_Node_01";
const char* BOLGE_KODU  = "TR-58";
const char* EKIN_TURU   = "Bugday";
const int   TARLA_DEKAR = 25;

const unsigned long GONDERIM_ARALIGI_MS = 10000; // 10 saniyede bir veri gönder

WiFiClient espClient;
PubSubClient mqttClient(espClient);
DHT dht(DHTPIN, DHTTYPE);

int paketSayaci = 0;
unsigned long sonGonderimMs = 0;
unsigned long sonWifiDenemeMs = 0;
unsigned long sonMqttDenemeMs = 0;

// Pompa kontrol değişkenleri
bool pompaCalisiyor = false;
bool OTO_SULAMA = false;                         // varsayılan kapalı (kayıtlı ayar açılışta okunur)
const char* otoNeden = "";                       // otomatik sulama durumu/nedeni (uygulamaya gider)
Preferences hafiza;
bool durumGonder = true;
unsigned long pompaBaslangicMs = 0;
unsigned long pompaSureMs = 0;

// Hava durumu (yağış erteleme) değişkenleri
float tarlaLat = 39.7477;                        // varsayılan: Sivas
float tarlaLon = 37.0179;
bool yagisBekleniyor = false;
int tahminYagisIhtimali = 0;
float tahminYagisMm = 0.0;
unsigned long sonHavaKontrolMs = 0;
const unsigned long HAVA_KONTROL_ARALIGI_MS = 900000; // 15 dakikada bir kontrol et

// --- POMPA AÇ / KAPAT ---
void pompaAc() {
#if ROLE_ACTIVE_LOW
  pinMode(ROLE_PIN, OUTPUT_OPEN_DRAIN);
  digitalWrite(ROLE_PIN, LOW);
#else
  pinMode(ROLE_PIN, OUTPUT);
  digitalWrite(ROLE_PIN, HIGH);
#endif
  pompaCalisiyor = true;
}

void pompaKapat() {
#if ROLE_ACTIVE_LOW
  pinMode(ROLE_PIN, OUTPUT_OPEN_DRAIN);
  digitalWrite(ROLE_PIN, HIGH);
#else
  pinMode(ROLE_PIN, OUTPUT);
  digitalWrite(ROLE_PIN, LOW);
#endif
  pompaCalisiyor = false;
}

// --- TOPRAK NEMİ OKUMA ---
int toprakNemiOkuYuzde(int &hamDegerCikti) {
  long toplam = 0;
  for (int i = 0; i < 10; i++) {
    toplam += analogRead(SOIL_PIN);
    delay(5);
  }
  hamDegerCikti = toplam / 10;
  int yuzde = map(hamDegerCikti, KURU_DEGER, ISLAK_DEGER, 0, 100);
  return constrain(yuzde, 0, 100);
}

// --- SENSÖR VE POMPA DURUMUNU MQTT'YE GÖNDER ---
void veriGonder() {
  if (!mqttClient.connected()) return;

  paketSayaci++;
  float havaSicaklik = dht.readTemperature();
  float havaNem = dht.readHumidity();
  int toprakHam = 0;
  int toprakNemYuzde = toprakNemiOkuYuzde(toprakHam);

  if (isnan(havaSicaklik) || isnan(havaNem)) {
    havaSicaklik = -999.0;
    havaNem = -999.0;
  }

  JsonDocument doc;
  doc["cihaz_id"]      = CIHAZ_ID;
  doc["paket_no"]      = paketSayaci;
  doc["bolge"]         = BOLGE_KODU;
  doc["ekin"]          = EKIN_TURU;
  doc["dekar"]         = TARLA_DEKAR;
  doc["hava_sicaklik"] = havaSicaklik;
  doc["hava_nem"]      = havaNem;
  doc["toprak_nem"]    = toprakNemYuzde;
  doc["toprak_ham"]    = toprakHam;
  doc["pompa_acik"]    = pompaCalisiyor;
  doc["oto_acik"]      = OTO_SULAMA;
  doc["oto_neden"]     = otoNeden;
  doc["yagis_bekleniyor"] = yagisBekleniyor;
  doc["sinyal_gucu"]   = WiFi.RSSI();

  char jsonTampon[400];
  serializeJson(doc, jsonTampon);
  mqttClient.publish(MQTT_TOPIC_VERI, jsonTampon, false);   // eski veri canlı sanılmasın
  Serial.println(jsonTampon);
}

// --- OTOMATİK SULAMA ---
const int  NEM_ALT = 35;                         // bunun altında sulamaya başla
const int  NEM_UST = 45;                         // buna ulaşınca bırak
const unsigned long OTO_SULAMA_MS = 3000;        // her seferde 3 sn sula
const unsigned long SIZMA_MS      = 60000;       // suyun toprağa işlemesini bekle
const unsigned long DINLENME_MS   = 1800000;     // 30 dk kilit
const int  MAKS_DENEME = 5;
const int  MIN_HAM_DEGISIM = 60;                 // sulamadan sonra ham değer en az bu kadar düşmeli (~%4 nem)
const int  MAKS_BASARISIZ  = 2;                  // üst üste bu kadar sulama etkisiz kalırsa oto sulamayı kapat

bool otoDongu = false;
int  otoDeneme = 0;
int  oncekiHam = -1;                             // son sulamadan hemen önceki ham değer
int  basarisizSayac = 0;                         // üst üste etkisiz kalan sulama sayısı
unsigned long otoSonKontrolMs = 0;
unsigned long beklemeBasMs = 0;
unsigned long beklemeSureMs = 15000;             // açılışta sensör otursun

void otoBekle(unsigned long ms) {
  beklemeBasMs = millis();
  beklemeSureMs = ms;
}

// Sulama nemi yükseltmediyse otomatik sulamayı kapat (ayar hafızaya yazılır, uygulamada tuş da kapanır)
void otoSulamayiKapat() {
  OTO_SULAMA = false;
  hafiza.putBool("oto", false);
  otoDongu = false;
  otoDeneme = 0;
  oncekiHam = -1;
  basarisizSayac = 0;
  otoNeden = "nem_yukselmedi";
  hafiza.putBool("hata", true);              // yeniden başlatsan da uyarı kalsın
  durumGonder = true;
  Serial.println("Sulama nemi yukseltmedi, oto sulama KAPATILDI");
}

void havaDurumuKontrol(bool zorla = false) {
  if (pompaCalisiyor || WiFi.status() != WL_CONNECTED) return;
  if (!zorla && sonHavaKontrolMs != 0 && (millis() - sonHavaKontrolMs < HAVA_KONTROL_ARALIGI_MS)) return;
  sonHavaKontrolMs = millis();

  HTTPClient http;
  String url = "http://api.open-meteo.com/v1/forecast?latitude=" + String(tarlaLat, 4) +
               "&longitude=" + String(tarlaLon, 4) +
               "&hourly=precipitation_probability,precipitation&forecast_hours=6&timezone=auto";

  http.setTimeout(3500);
  if (!http.begin(url)) return;

  int httpCode = http.GET();
  if (httpCode == HTTP_CODE_OK) {
    String payload = http.getString();
    JsonDocument doc;
    if (!deserializeJson(doc, payload)) {
      JsonArray probs = doc["hourly"]["precipitation_probability"];
      JsonArray precs = doc["hourly"]["precipitation"];

      int maksIhtimal = 0;
      float toplamMm = 0.0;
      for (size_t i = 0; i < probs.size() && i < 6; i++) {
        int p = probs[i] | 0;
        float mm = precs[i] | 0.0f;
        if (p > maksIhtimal) maksIhtimal = p;
        toplamMm += mm;
      }

      tahminYagisIhtimali = maksIhtimal;
      tahminYagisMm = toplamMm;
      bool yeniDurum = (maksIhtimal >= 60 && toplamMm >= 1.5);

      if (yeniDurum != yagisBekleniyor) {
        yagisBekleniyor = yeniDurum;
        if (OTO_SULAMA) {
          otoNeden = yagisBekleniyor ? "yagis_bekleniyor" : "";
          durumGonder = true;
        }
      }
      Serial.printf("Hava (6s): maks yagis %%%d, toplam %.1f mm -> erteleme: %s\n",
                    maksIhtimal, toplamMm, yagisBekleniyor ? "EVET" : "HAYIR");
    }
  } else {
    Serial.printf("Hava API hata: %d\n", httpCode);
  }
  http.end();
}

void otoSulamaKontrol() {
  if (!OTO_SULAMA || pompaCalisiyor) return;
  if (millis() - beklemeBasMs < beklemeSureMs) return;
  if (millis() - otoSonKontrolMs < 5000) return;
  otoSonKontrolMs = millis();

  int ham = 0;
  int nem = toprakNemiOkuYuzde(ham);
  Serial.printf("Nem: %%%d  Ham: %d\n", nem, ham);

  if (ham < 500 || ham > 4000) {                 // sensör kopuk / hatalı
    otoDongu = false;
    return;
  }
  if (oncekiHam >= 0) {                          // son sulamanın etkisini kontrol et
    if (oncekiHam - ham < MIN_HAM_DEGISIM) basarisizSayac++;
    else basarisizSayac = 0;
    oncekiHam = -1;
    if (basarisizSayac >= MAKS_BASARISIZ) {
      otoSulamayiKapat();
      return;
    }
  }
  if (nem >= NEM_UST) {
    otoDongu = false;
    otoDeneme = 0;
    basarisizSayac = 0;
    if (strcmp(otoNeden, "yagis_bekleniyor") == 0) {
      otoNeden = "";
      durumGonder = true;
    }
    return;
  }
  if (nem < NEM_ALT) otoDongu = true;
  if (!otoDongu) return;

  // Yağış bekleniyorsa sulama yapmadan önce hava durumunu tazele ve ertele
  havaDurumuKontrol();
  if (yagisBekleniyor) {
    if (strcmp(otoNeden, "yagis_bekleniyor") != 0) {
      otoNeden = "yagis_bekleniyor";
      durumGonder = true;
    }
    Serial.printf("Yagis bekleniyor (%%%d, %.1f mm) -> otomatik sulama ertelendi\n",
                  tahminYagisIhtimali, tahminYagisMm);
    return;
  } else if (strcmp(otoNeden, "yagis_bekleniyor") == 0) {
    otoNeden = "";
    durumGonder = true;
  }

  if (otoDeneme >= MAKS_DENEME) {                // su bitmiş veya sensör toprakta değil
    Serial.println("Nem yukselmiyor, oto sulama 30 dk durdu");
    otoDongu = false;
    otoDeneme = 0;
    otoBekle(DINLENME_MS);
    return;
  }

  otoDeneme++;
  oncekiHam = ham;                               // etkiyi sonra karşılaştırmak için kaydet
  pompaSureMs = OTO_SULAMA_MS;
  pompaBaslangicMs = millis();
  pompaAc();
  otoBekle(OTO_SULAMA_MS + SIZMA_MS);
  veriGonder();                                  // uygulama "Çalışıyor" göstersin
}

// --- UYGULAMADAN GELEN MQTT KOMUTLARI (SIFIR GECİKME) ---
void mqttMesajGeldi(char* topic, byte* payload, unsigned int length) {
  JsonDocument doc;
  if (deserializeJson(doc, payload, length)) return;

  const char* komut = doc["komut"] | "";
  oncekiHam = -1;                                // elle komut gelince etki kontrolünü sıfırla
  basarisizSayac = 0;

  if (strcmp(komut, "SULA") == 0) {
    float sureSn = doc["sure_sn"] | 2.0f;
    sureSn = constrain(sureSn, 0.5f, 30.0f);
    pompaSureMs = (unsigned long)(sureSn * 1000.0f);
    pompaBaslangicMs = millis();
    pompaAc();
    otoBekle(pompaSureMs + SIZMA_MS);
  } else if (strcmp(komut, "OTO") == 0) {
    OTO_SULAMA = doc["acik"] | true;
    otoNeden = "";
    hafiza.putBool("hata", false);
    hafiza.putBool("oto", OTO_SULAMA);
    otoDongu = false;
    otoDeneme = 0;
    if (OTO_SULAMA) otoBekle(3000);
    else pompaKapat();
    durumGonder = true;
  } else if (strcmp(komut, "DUR") == 0) {
    pompaKapat();
    durumGonder = true;
    otoDongu = false;
    otoBekle(DINLENME_MS);
  } else if (strcmp(komut, "KONUM") == 0) {
    tarlaLat = doc["lat"] | tarlaLat;
    tarlaLon = doc["lon"] | tarlaLon;
    havaDurumuKontrol(true);
  }
}

// --- KİLİTLEMEYEN WI-FI VE MQTT BAĞLANTILARI ---
void wifiKontrol() {
  if (WiFi.status() == WL_CONNECTED) return;
  if (millis() - sonWifiDenemeMs < 5000) return;

  sonWifiDenemeMs = millis();
  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASS);
}

void mqttKontrol() {
  if (WiFi.status() != WL_CONNECTED || mqttClient.connected()) return;
  if (millis() - sonMqttDenemeMs < 3000) return;

  sonMqttDenemeMs = millis();
  String clientId = String(CIHAZ_ID) + "_" + String(random(0xffff), HEX);
  if (mqttClient.connect(clientId.c_str())) {
    Serial.println("MQTT baglandi");
    mqttClient.publish(MQTT_TOPIC_VERI, "", true);      // sunucuda kalmış eski veriyi temizle
    mqttClient.subscribe(MQTT_TOPIC_KOMUT);
    durumGonder = true;
  }
}

void setup() {
  pompaKapat();

  Serial.begin(115200);
  dht.begin();
  hafiza.begin("agro", false);
  OTO_SULAMA = hafiza.getBool("oto", false);
  if (!OTO_SULAMA && hafiza.getBool("hata", false)) otoNeden = "nem_yukselmedi";

  mqttClient.setServer(MQTT_BROKER, MQTT_PORT);
  mqttClient.setBufferSize(512);
  mqttClient.setSocketTimeout(2);
  mqttClient.setCallback(mqttMesajGeldi);

  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASS);
}

void loop() {
  // 1. EN ÖNCELİKLİ: Pompa süresi dolduysa ANINDA kapat!
  if (pompaCalisiyor && (millis() - pompaBaslangicMs >= pompaSureMs)) {
    pompaKapat();
    durumGonder = true;
  }

  otoSulamaKontrol();

  if (!pompaCalisiyor && WiFi.status() == WL_CONNECTED) {
    havaDurumuKontrol();
  }

  // 2. Pompa çalışırken sadece MQTT dinle (DURDUR komutunu anında al)
  //    Wi-Fi / MQTT yeniden bağlanmayı sadece pompa kapalıyken yap
  if (WiFi.status() == WL_CONNECTED) {
    if (mqttClient.connected()) {
      mqttClient.loop();
    } else if (!pompaCalisiyor) {
      mqttKontrol();
    }
  } else if (!pompaCalisiyor) {
    wifiKontrol();
  }

  // 3. Sensör verisini sadece pompa kapalıyken gönder (süreyi geciktirmez)
  if (!pompaCalisiyor && WiFi.status() == WL_CONNECTED && mqttClient.connected()) {
    if (durumGonder || (millis() - sonGonderimMs >= GONDERIM_ARALIGI_MS)) {
      durumGonder = false;
      sonGonderimMs = millis();
      veriGonder();
    }
  }
}