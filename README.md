[![Octave CI](https://github.com/kurtulusutkucenik/signal-grammar-anomaly/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/kurtulusutkucenik/signal-grammar-anomaly/actions/workflows/ci.yml)

# signal-grammar-anomaly

Saf **GNU Octave** (`octave` + `octave-signal`) ile geliştirilen, harici
ML/Python bağımlılığı olmayan siber-fiziksel telemetri anomali test yatağı.
Proje; adaptif FHSS anti-jamming, elektromekanik fiziksel gözlemci, SAX +
Markov sembolik dil modeli ve gerçek donanıma geçiş için JSONL köprüsünü tek
ve deterministik bir kod tabanında birleştirir.

## Kapsam

- **Adaptive FHSS Anti-Jamming:** 32 kanallı 2.4 GHz ISM bandında çalışan
  alıcı, nedensel SNR/JSR tahminleriyle bozulan kanalları karalisteye alır;
  `recovery_hops` sonunda iyileşen kanalları geri döndürür. Sabit frekans,
  standart FHSS ve adaptif karalisteli FHSS aynı tahmin matrisi üzerinden
  adil biçimde karşılaştırılır.
- **Fiziksel Elektromekanik Gözlemci:** BLDC motor + pervane modelinden
  türetilen gerilim/akım/açısal hız/irtifa rezidüelleri, sahte RPM ve GNSS
  enjeksiyonlarını fiziksel tutarsızlık olarak yakalar.
- **SAX + Markov Sembolik Gramer:** Sürekli rezidüeller PAA/SAX sembollerine
  çevrilir; Laplace düzeltmeli n-gram Markov modeli Shannon sürprizi üretir.
  Fiziksel rezidüel ile sembolik sürpriz birleştirilerek spoofing ve replay
  saldırıları yerelleştirilir.
- **ESP32 / NRF24L01 / ACS712 / Hall Effect JSONL Donanım Köprüsü:**
  `signal-grammar.telemetry/1.0` şeması, düz alanların yanında
  `sensors.acs712_current_a`, `sensors.hall_rpm`, `sensors.gnss_position_m`
  ve `rf.channel_index` gibi donanım alias'larını kabul eder. Seri port boot
  mesajları veya boş satırlar atlanır; aynı `detect --input` boru hattı hem
  simülatör hem gerçek donanım kaydıyla çalışır.

## Mimari

```text
                       +-----------------------------+
                       |  config/default_cfg.m       |
                       |  tek doğruluk kaynağı       |
                       +--------------+--------------+
                                      |
             +------------------------+------------------------+
             |                        |                        |
    +--------v---------+     +--------v---------+     +--------v---------+
    | synth_telemetry  |     | eccm_fhss        |     | grammar_detector |
    | fizik + 5 saldırı|     | karaliste + PDR  |     | rezidüel + SAX   |
    | FHSS + sensörler |     | jammer sınıfı    |     | Markov sürpriz   |
    +--------+---------+     +--------+---------+     +--------+---------+
             |                        |                        |
             +------------------------+------------------------+
                                      |
                       +--------------v--------------+
                       |  tools/cli_eccm.m (Faz 4)   |
                       |  simulate / detect / verify |
                       |  stream / demo + JSONL/PNG   |
                       +--------------+--------------+
                                      |
                       +--------------v--------------+
                       | analysis/run_analysis.m     |
                       | Monte Carlo + CI + README    |
                       +-----------------------------+
```

Veri akışı:

```text
senaryo -> synth_telemetry -> ham telemetri (N x kanal)
        -> eccm_fhss      -> kanal seçimi / PDR / jammer tipi
        -> grammar_detector -> fiziksel rezidüel + SAX + surprise_trace
        -> cli_eccm       -> signal-grammar.telemetry/1.0 JSONL + 4 panelli PNG
        -> run_analysis   -> PDR/JSR eğrileri + FPR/TPR/MAE tabloları
```

## Hızlı Başlangıç

Gereksinimler: GNU Octave, `octave-signal` paketi ve headless PNG için
`gnuplot-nox`, `ghostscript` ve DejaVu fontları.

```bash
# Fizik, ECCM, gramer ve CLI regresyon testleri (32 test)
make test

# Altı senaryoyu JSONL köprüsünden geçirerek doğrula
make verify

# Örnek JSONL'ler + docs/images/eccm_report.png
make demo

# Monte Carlo tabloları + docs/images/monte-carlo-eccm.png
make analysis

# results/, workspace ve geçici dosyaları temizle
make clean
```

`make analysis` yerel referans makinede yaklaşık **50 saniye** sürer. Tüm
rastgelelik sabit tohumlarla üretilir; aynı komut aynı tablo ve görselleri
verir.

## Görseller

### ECCM + fiziksel/SAX telemetri raporu

![ECCM report](docs/images/eccm_report.png)

### Monte Carlo ECCM ve spoofing/replay dayanıklılığı

![Monte Carlo ECCM](docs/images/monte-carlo-eccm.png)

## Monte Carlo Sonuçları

`analysis/run_analysis.m` tarafından üretilen aşağıdaki tablolar
`make analysis` çıktısıyla birebir aynıdır. Deney A'da her hücre 4 tohum,
Deney B'de her stress seviyesi 3 tohum kullanır. Tüm senaryolar varsayılan
20 saniyelik fiziksel modeldir. Deney A'da JSR değerleri negatif de olabildiği
için üretim doğrulayıcısından sonra istenen grid değeri fiziksel modele
uygulanır; Deney B'de sensör/GNSS gürültüsü ve spoof/replay enjeksiyon
şiddeti birlikte ölçeklenir.

### Experiment A - ECCM anti-jamming PDR (mean of 4 seeds per cell)

| Scenario | JSR [dB] | Fixed PDR | FHSS PDR | Adaptive PDR |
|---|---:|---:|---:|---:|
| spot_jamming | -5 | 1.000 | 1.000 | 1.000 |
| sweep_jamming | -5 | 1.000 | 1.000 | 1.000 |
| spot_jamming | 0 | 0.996 | 1.000 | 1.000 |
| sweep_jamming | 0 | 1.000 | 1.000 | 1.000 |
| spot_jamming | 5 | 0.999 | 1.000 | 1.000 |
| sweep_jamming | 5 | 0.995 | 1.000 | 1.000 |
| spot_jamming | 10 | 0.953 | 0.995 | 1.000 |
| sweep_jamming | 10 | 0.993 | 1.000 | 1.000 |
| spot_jamming | 15 | 0.694 | 0.958 | 1.000 |
| sweep_jamming | 15 | 0.962 | 0.990 | 1.000 |
| spot_jamming | 20 | 0.401 | 0.909 | 1.000 |
| sweep_jamming | 20 | 0.901 | 0.952 | 1.000 |

### Experiment B - Spoofing/replay detection (3 seeds per level)

| Level | Sensor/GNSS noise | Spoof injection | Replay injection | Nominal FPR | Spoof TPR | Replay TPR | Spoof MAE [s] | Replay MAE [s] |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| low | 0.50x | 0.20x | 0.20x | 0.000 | 0.000 | 1.000 | n/a | 0.090 |
| medium | 1.00x | 0.60x | 0.60x | 0.000 | 1.000 | 1.000 | 0.090 | 0.090 |
| high | 2.00x | 1.00x | 1.60x | 0.000 | 1.000 | 1.000 | 0.090 | 0.090 |

**Metrik tanımları**

- **PDR:** `pdr_fixed` muhafazakâr sabit kanal baseline'ıdır; `pdr_fhss`
  gözlenen kör FHSS kanalı; `pdr_adaptive` aktif karaliste havuzundan seçilen
  kanaldır.
- **Nominal FPR:** nominal koşuda grammar spoof/replay alarmı **veya** ECCM
  jammer alarmı üreten koşuların oranı.
- **TPR:** doğru saldırı sınıfı (`telemetry_spoofing` veya `replay_attack`)
  ile tespit edilen koşuların oranı.
- **MAE [s]:** yalnızca doğru pozitiflerde, tespit edilen ilk anomali zamanı
  ile gerçek saldırı başlangıcı arasındaki mutlak hatanın ortalaması. Düşük
  enjeksiyon seviyesinde hiç doğru pozitif yoksa `n/a` gösterilir.

## JSONL Donanım Sözleşmesi

Her satır bağımsız bir JSON nesnesidir ve `schema` alanı
`signal-grammar.telemetry/1.0` değerini taşır. Simülatörün ürettiği gerçek
bir telemetri satırı:

```json
{"schema":"signal-grammar.telemetry/1.0","record_type":"telemetry","source":"esp32-nrf24l01-acs712-hall","scenario":"sweep_jamming","seed":1337,"frame_id":1,"t_s":0,"packet_time_s":-0.0003816317489314347,"timestamp_us":0,"cmd_voltage_v":5.017343219348501,"current_a":19.035,"rpm":6277,"position_m":[0.28800000000000006,7.067,30.072],"altitude_m":30.072,"channel_index":20,"hopped_freq_hz":2419000000.0,"snr_db":21.627542356721855,"jsr_db":-11.76122195745203,"packet_ok":true,"sensors":{"acs712_current_a":19.035,"hall_rpm":6277,"gnss_position_m":[0.28800000000000006,7.067,30.072],"altitude_m":30.072},"rf":{"channel_index":20,"hopped_freq_hz":2419000000.0,"snr_db":21.627542356721855,"jsr_db":-11.76122195745203,"packet_ok":true,"payload_bytes":32},"meta":{"fs_hz":100,"hop_rate_hz":100,"n_channels":32,"config_version":"1.2.0-phase3","generator":"synth_telemetry"}}
```

`detect` okuyucusu düz `current_a`, `rpm`, `position_m`, `channel_index`
alanlarını ve iç içe `sensors.*` / `rf.*` alias'larını birlikte kabul eder;
`record_type` telemetry/frame/sample olmayan satırları atlar. Böylece ESP32
açılış logları aynı akışta güvenle yok sayılır.

## CLI ve Donanım Köprüsü

```bash
# Tek senaryo üret, ECCM + gramer çalıştır ve JSONL yaz
octave -qf tools/cli_eccm.m simulate \
  --scenario sweep_jamming --seed 7 --out results/sweep.jsonl

# Simülatör veya seri porttan alınmış JSONL'yi çevrimdışı tespit et
octave -qf tools/cli_eccm.m detect \
  --input results/sweep.jsonl --out results/sweep_report.jsonl \
  --plot results/sweep.png

# Altı senaryonun tamamını JSONL round-trip ile doğrula
octave -qf tools/cli_eccm.m verify --seed 1337 \
  --out results/verify_summary.jsonl

# Otomasyon ajanları için tek satırlık telemetri özeti
octave -qf tools/cli_eccm.m stream --scenario nominal --seed 1337

# Demo JSONL'leri ve dört panelli ECCM raporu
octave -qf tools/cli_eccm.m demo --seed 1337 \
  --out-dir results --plot docs/images/eccm_report.png
```

Gerçek donanımda ESP32/NRF24L01 + ACS712 + Hall + GNSS firmware'i aynı
şemada satır üretir; seri port logu bir dosyaya alındıktan sonra
`detect --input capture.jsonl` ile aynı ECCM ve gramer motorları çalışır.
`stream` komutu canlı bağlantı kurmak yerine ajan tüketimi için
`signal-grammar.telemetry/1.0` biçiminde tam bir özet satırı basar.

## Tekrarlanabilirlik ve CI

- Varsayılan simülasyon tohumu `1337`; Monte Carlo taban tohumu `9100`.
- `make test` 32 testi, `make verify` altı senaryonun tamamını çalıştırır.
- `make demo` ve `make analysis` çıktıları deterministiktir.
- `results/`, `*.mat` ve workspace dosyaları `.gitignore` ile dışlanır;
  vitrin görselleri `docs/images/` altında izlenir.
- GitHub Actions iş akışı `ubuntu-latest` üzerinde Octave, `octave-signal`,
  `gnuplot-nox`, `ghostscript`, FreeFont ve DejaVu fontlarını kurar;
  sırasıyla `make test`, `make verify`, `make demo`, `make analysis`
  çalıştırır ve üretilen iki PNG'nin varlığını, PNG türünü ve boyutunu
  doğrular.
