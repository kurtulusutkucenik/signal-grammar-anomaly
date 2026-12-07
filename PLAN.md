# signal-grammar-anomaly — Genişletilmiş Mimari Plan

> Saf GNU Octave (`octave` + `octave-signal`) ile geliştirilen, **sıfır harici
> ML/Python bağımlılığı** olan siber-fiziksel telemetri anomali test yatağı.

## 1. Proje Amacı

`signal-grammar-anomaly`, aşağıdaki üç yeteneği tek ve tekrarlanabilir bir
Octave kod tabanında birleştirir:

1. **Elektronik Karşı Tedbir (ECCM / Adaptive FHSS Anti-Jamming):**
   2.4 GHz ISM bandında çalışan 32 kanallı FHSS telsizinin bozucu (jammer)
   tiplerini sınıflandırması, bozulan kanalları karalisteye alması ve paket
   teslim oranını (PDR) sabit frekanslı çalışmaya göre artırması.
2. **Fiziksel Aktüatör & GNSS Spoofing Tespiti:**
   Elektromekanik motor modelinden (akım, gerilim, açısal hız, itki) türetilen
   fiziksel rezidüeller ile sahte RPM / GNSS konum enjeksiyonunun yakalanması.
3. **Sembolik Sinyal Grameri (SAX + Markov) Anomali Motoru:**
   Sürekli telemetriyi PAA/SAX sembollerine çevirip n-gram Markov geçiş
   olasılıkları ve Shannon sürpriz skoru ile replay/spoofing gibi zamansal
   tutarsızlıkları yerelleştirmesi.

Proje, **gerçek donanıma (ESP32 + NRF24L01 + ACS712 + Hall sensör + GNSS)
geçmeden önce** tüm algoritmaların uçtan uca doğrulanabildiği bir yazılım
ikizini (digital twin) sağlar. Faz 4'teki CLI, aynı JSONL şemasıyla canlı seri
port verisini okuyabildiği için simülasyondan donanıma geçiş diktir.

### Tasarım İlkeleri

- **Saf Octave:** Yalnızca çekirdek Octave + `octave-signal` paketi. Python,
  NumPy, scikit-learn, TensorFlow veya harici ML kütüphanesi yoktur.
- **Deterministik:** Her senaryo `(scenario, seed)` çiftiyle bit düzeyinde
  tekrarlanabilir. Testler ve Monte Carlo koşuları sabit tohum kullanır.
- **Fiziksel tutarlılık:** Sensörler bağımsız gürültü değil, aynı motor
  durumundan türetilir. Spoofing, akım/ivme fiziğiyle çelişecek şekilde
  enjekte edilir; böylece tespit edilebilir bir rezidüel üretir.
- **Ayrık katmanlar:** `config/` (parametre), `lib/` (algoritma), `tests/`
  (doğrulama), `tools/` (CLI), `analysis/` (benchmark). Katmanlar yalnızca
  aşağıya doğru bağımlıdır.
- **Ölçülebilir başarı:** Her fazın çıkışı test, PDR, doğruluk veya FPR gibi
  sayısal kabul kriterleriyle kapanır.

## 2. Sistem Mimarisi

```text
                         +-----------------------------+
                         |  config/default_cfg.m       |
                         |  (tek doğruluk kaynağı)     |
                         +--------------+--------------+
                                        |
          +-----------------------------+-----------------------------+
          |                             |                             |
+---------v----------+       +----------v-----------+       +---------v----------+
| lib/synth_telemetry|       | lib/eccm_fhss.m      |       | lib/grammar_       |
| (Faz 1)            |       | (Faz 2)              |       | detector.m (Faz 3) |
| aktüatör + FHSS    |       | LFSR + blacklist     |       | rezidüel + SAX +   |
| + 5 saldırı        |       | jammer sınıflandırma |       | Markov sürpriz     |
+---------+----------+       +----------+-----------+       +---------+----------+
          |                             |                             |
          +-----------------------------+-----------------------------+
                                        |
                         +--------------v--------------+
                         |  tools/cli_eccm.m (Faz 4)   |
                         |  simulate/detect/verify/    |
                         |  stream + JSONL + PNG       |
                         +--------------+--------------+
                                        |
                         +--------------v--------------+
                         | analysis/run_analysis.m     |
                         | (Faz 5) Monte Carlo + CI    |
                         +-----------------------------+
```

**Veri akışı (hedef son durum):**

```text
saldırı senaryosu -> synth_telemetry -> ham telemetri (N x kanal matrisleri)
                                     -> eccm_fhss      -> kanal seçimi / PDR / jammer tipi
                                     -> grammar_detector -> rezidüel + SAX + surprise_trace
                                     -> cli_eccm        -> JSONL + 4 panelli PNG
                                     -> run_analysis    -> PDR eğrileri + ROC/FPR matrisi
```

## 3. Depo Yerleşimi (hedef)

```text
signal-grammar-anomaly/
├── PLAN.md
├── Makefile
├── README.md                      # Faz 5
├── config/
│   └── default_cfg.m              # Faz 1
├── lib/
│   ├── synth_telemetry.m          # Faz 1
│   ├── eccm_fhss.m                # Faz 2
│   └── grammar_detector.m         # Faz 3
├── tests/
│   └── test_all.m                 # Faz 1+2 (ilerleyen fazlarda genişler)
├── tools/
│   └── cli_eccm.m                 # Faz 4
├── analysis/
│   └── run_analysis.m             # Faz 5
├── docs/images/                   # Faz 4-5 PNG çıktıları
└── results/                       # make clean ile silinir, git'e girmez
```

## 4. Faz 1 — Fiziksel Aktüatör + RF Kanal & Saldırı Simülatörü

**Hedef:** Faz 2-5'in üzerine kuracağı güvenilir, fiziksel olarak tutarlı ve
etiketli (ground truth) telemetri veri setini üretmek.

### 4.1 `config/default_cfg.m`

Tek doğruluk kaynağı. `default_cfg()` doğrulanmış varsayılanları döndürür;
`default_cfg(overrides)` iç içe struct alanlarını özyinelemeli birleştirir
(ör. `default_cfg(struct('sim', struct('seed', 42)))`) ve ardından
doğrular. Zamanlama alanları (`duration_s`, `attack.window_s`, `spoof_start_s`,
`replay_start_s`) birlikte tutarlı olmalıdır; aksi hâlde doğrulama hata verir.
Başlıca alanlar:

| Grup | Alanlar | Varsayılan / Not |
|---|---|---|
| Simülasyon | `sim.fs`, `sim.duration_s`, `sim.seed` | 100 Hz kare/hop hızı, 20 s, tohum 1337 |
| FHSS | `fhss.n_channels`, `base_freq_hz`, `channel_spacing_hz`, `hop_rate_hz` | 32 kanal, 2.400 GHz, 1 MHz aralık, 100 hop/s |
| Telsiz | `radio.baseline_snr_db`, `snr_threshold_db`, `per_slope_db`, `tx_jitter_std_s` | 24 dB, 8 dB, 1.4 dB, 0.25 ms |
| Aktüatör | `actuator.J, b, K_t, K_e, R, L, b_load, T_static` | BLDC + pervane elektromekanik modeli |
| Uçuş | `actuator.mass_kg`, `g`, `K_thrust`, `drag_vertical`, `alt_kp/kd` | İtki = `K_thrust*omega^2`, irtifa tutma |
| Sensör | `sensors.current_*`, `rpm_*`, `gnss_*` | ACS712, Hall, GNSS gürültü/kuantizasyon |
| Saldırı | `attack.*` | 5 saldırı vektörünün tüm parametreleri |
| Gramer | `grammar.sax_alphabet`, `paa_segments`, `ngram_order`, `word_window_s` | 6, 8, 3, 2 s (Faz 3) |
| Eşikler | `thresholds.snr_min_db`, `jsr_warn_db`, `jsr_jam_db`, `surprise_warn`, `fpr_target` | JSR/SNR ve tespit eşikleri |
| ECCM | `eccm.fixed_channel`, `est_window_hops`, `recovery_hops`, `min_active_channels`, `classifier_*`, `barrage_spread_ratio`, `sweep_stability_max`, `sweep_drift_ch_per_s` | Faz 2 karaliste, zarif bozunum ve jammer sınıflandırma parametreleri |

Doğrulama; ISM bandı taşmasını (`2.400–2.4835 GHz`), fiziksel sabitlerin
pozitifliğini, SAX alfabe boyutunu, eşik sıralamasını ve saldırı kanal
indekslerini kontrol eder.

### 4.2 `lib/synth_telemetry.m`

İmza: `[tm, truth] = synth_telemetry(cfg, scenario, seed)`

**Elektromekanik model (sürekli zaman, ayrık çözüm):**

```text
L di/dt = v_cmd - R i - K_e * omega                 (stator)
J domega/dt = K_t * i - b*omega - b_load*omega*|omega| - T_static*tanh(omega/eps)
a_z = K_thrust*omega^2 / m - g - drag_vertical*v_z  (irtifa)
z = integral(v_z),  x/y = yumuşak seyir profili
```

- Akım, elektriksel zaman sabiti nedeniyle **ZOH tam çözümü** ile güncellenir:
  `i[k+1] = a*i[k] + (1-a)*(v - K_e*omega)/R`, `a = exp(-R*dt/L)`.
- Mekanik hız, ortalama elektromanyetik tork ve yük torku ile trapz güncellenir.
- Gerilim komutu; trim + çok tonlu uyarım + manevra darbeleri + irtifa tutma
  PD kontrolüdür. Böylece RPM/akım/konum aynı fizikten türer.

**Sensör modelleri:**

- ACS712: kazanç hatası + ofset + Gauss gürültüsü + 5 mA kuantizasyon.
- Hall RPM: 2.5 rpm Gauss gürültüsü + 1 rpm kuantizasyon.
- GNSS: sabit bias + çok yollu sinüzoidal hata + Gauss gürültüsü + 1 mm
  kuantizasyon; 3B konum ve irtifa.

**RF/FHSS modeli:**

- Kanal dizisi blok bazlı permütasyondur: her 32 hop'luk blokta 32 kanal tam
  bir kez ziyaret edilir (deterministik `randperm`, `seed`'e bağlı).
- Temiz SNR: 24 dB taban + yavaş sönümleme + jitter.
- Ortam JSR: -12 dB taban + gürültü.
- Kanal SNR'ı `SNR = SNR_clean - 10*log10(1 + 10^(JSR/10))` ile hesaplanır.
- Paket hatası: lojistik PER eğrisi
  `PER = 1/(1+exp((SNR-SNR_thr)/slope))`; `packet_ok = rand > PER`.
- Paket zaman damgaları TX jitter'ı içerir; nominalde monoton artandır.

### 4.3 Saldırı Senaryoları (5 saldırı + nominal)

| Senaryo | Uygulama | Beklenen iz |
|---|---|---|
| `nominal` | Temiz FHSS, fiziksel tutarlı sensörler | Yüksek PDR, sıfır spoof/replay etiketi |
| `barrage_jamming` | 4-16 s arası tüm kanallarda 18 dB JSR, 0.6 s rampalı | SNR çöküşü, pencere içinde PDR < %20 |
| `spot_jamming` | Sabit kanallar `[4 5 6 20 21]`, 22 dB JSR | Yalnız o kanallarda kayıp; diğerleri temiz |
| `sweep_jamming` | 3 s periyotlu üçgen tarama, 20 dB JSR, sigma 1.2 kanal | Bant boyunca hareketli bozucu; yakın kanallarda kayıp |
| `telemetry_spoofing` | 8 s sonrası RPM = 1.32*gerçek + 150 + 260*sin(2π1.7t); GNSS irtifa +2.5 m + 0.8 m/s sürüklenme, yatay kayma | Akım gerçek kalır; RPM/konum ile çelişir; paketler sağlam |
| `replay_attack` | 7 s sonrası 1-5 s arası temiz kaydın döngüsel tekrarı; her 0.5 s blok ters çevrilir; kanal +7 faz kaydırılır; zaman damgası geri sıçrar/çiftlenir | Bayat veri, bozuk zaman/kanal sırası; fiziksel faz tutarsızlığı |


### 4.4 Telemetri (`tm`) ve Ground Truth (`truth`) Şeması

`tm` alanları (N örnek, kolon vektörü):

```text
t [s], packet_time [s], frame_id
cmd_voltage_v [V], current_a [A], rpm
position_m [N x 3, m], altitude_m [m]
channel_index (1..32), hopped_freq_hz [Hz]
snr_db, jsr_db, packet_ok (logical)
meta: scenario, attack_type, seed, fs, hop_rate_hz, n_channels, ...
```

`truth` alanları (skorlama ve Faz 3 için):

```text
scenario, attack_type ('none'|'barrage'|'spot'|'sweep'|'spoofing'|'replay')
attacked, spoofed, replayed, jammed (N x 1 logical)
jammed_channels (N x 32 logical), jsr_db (N x 32), snr_db_matrix (N x 32)
jammer_channels (tarama merkezi), spot_channels
channel_true, freq_true, channel_observed, snr_no_jam_db
current_true, rpm_true, omega_true, omega_dot_true
altitude_true, position_true, cmd_voltage_true, packet_time_clean
notes, seed, fs, n_samples, attack_window_s / attack_start_s / attack_end_s
```

### 4.5 `tests/test_all.m` — Faz 1 Test Matrisi

- **Yapılandırma:** kanal sayısı/bandı, fiziksel sabitler, SAX/eşikler,
  override birleştirme, geçersiz yapılandırma reddi.
- **Şema:** tüm alanlar mevcut, boyutlar N, sonlu değerler, kanal aralığı,
  monoton zaman damgaları, nominal PDR > %97, spoof/replay etiketleri yok.
- **Determinizm:** aynı `(scenario, seed)` bit düzeyinde aynı; farklı tohum
  farklı gürültü/kanal dizisi üretir.
- **FHSS:** her 32 hop'luk blok permütasyon; tüm kanallar ziyaret edilir;
  `hopped_freq_hz = base + (ch-1)*spacing`.
- **Elektriksel tutarlılık:** `R*i + K_e*omega` ile komut gerilimi korelasyonu
  > 0.995.
- **Mekanik tutarlılık:** akımdan tork, RPM türevinden ivme; filtrelenmiş
  rezidüel nominalde küçük, spoofing'de belirgin şekilde büyük.
- **İtki/irtifa:** `K_thrust*omega^2/m - g - drag*vz` entegrasyonu ground truth
  irtifayı düşük RMSE ile yeniden üretir.
- **Saldırılar:** barrage/spot/sweep için SNR, PDR, kanal maskesi ve lokalizasyon
  kontrolleri; spoofing'de RPM/GNSS sapması; replay'de bayat yük, geri zaman
  damgası ve kanal faz uyumsuzluğu.
- **Enerji:** elektriksel güç > mekanik güç, verim (0,1) aralığında.
- **Hata yönetimi:** bilinmeyen senaryo `synth_telemetry:unknownScenario`
  kimliğiyle hata verir.

### 4.6 Faz 1 Kabul Kriterleri

1. `make clean && make test` sıfır hata ile tamamlanır.
2. 6 senaryo da sonlu, aynı uzunlukta ve deterministik veri üretir.
3. Nominal veri elektriksel + mekanik + itki tutarlılık testlerini geçer.
4. Her saldırı, `truth` etiketleri ve ölçülebilir bir iz ile doğrulanır.
5. Tüm yapılandırma parametreleri tek dosyadan override edilebilir.


## 5. Faz 2 — Adaptive FHSS Anti-Jamming & Jammer Sınıflandırma

**Dosya:** `lib/eccm_fhss.m`

- **Kanal takibi:** Her hop yalnızca o an gözlenen kanalın SNR/JSR/PER değerini
  `est_window_hops` ziyaretlik **nedensel** hareketli ortalamaya yazar; ilk
  değerler temiz prior'dır, gelecek bilgisi kullanılmaz.
- **Adaptive Blacklisting:** `JSR > jsr_jam_db` veya `SNR < snr_min_db` olan
  kanal `recovery_hops` boyunca karantinaya alınır; son ihlalden sonra geri
  sayım başlar ve iyileşen kanal otomatik döner. `raw_blacklist_mask` ham
  ihlalleri, `blacklist_mask` zarif bozunum uygulanmış nihai karalisteyi taşır.
- **Zarif bozunum:** Aktif kanal sayısı `min_active_channels` altına düşerse
  karantinadaki en iyi SNR/JSR skorlu kanallar geri alınır. Adaptive alıcı her
  karede yalnız aktif kanallar arasından en yüksek tahmini SNR'lı kanalı seçer;
  böylece barrage altında bile teslim edilebilir kanal havuzu korunur.
- **Adil PDR karşılaştırması:** Üç mimari de aynı nedensel `per_est` matrisi
  üzerinden skorlanır. `pdr_fixed` senaryodaki **en kötü sabit kanal**
  (muhafazakâr sabit-frekans baseline; `pdr_fixed_configured` özellikle
  `eccm.fixed_channel`), `pdr_fhss` gözlenen kör FHSS kanalı, `pdr_adaptive`
  seçilen kanal üzerinden hesaplanır. `pdr_observed` gerçek link PDR'sidir.
- **Sınıflandırma:** `raw_blacklist_mask` üzerinden any-hit işareti
  `classifier_window_s` ile düzleştirilir. Öznitelikler: spektral yayılım
  oranı, bant birleşim oranı, zaman-frekans korelasyonu, bozulan kümenin
  kararlılığı ve JSR-ağırlıklı merkezin ortalama mutlak kayması [kanal/s].
  Deterministik kural: yayılım > `barrage_spread_ratio` ise `barrage`; kayma >
  `sweep_drift_ch_per_s` veya kararlılık < `sweep_stability_max` ise `sweep`;
  aksi hâlde `spot`. Yeterli kanıt yoksa `none`.
- **Çıktı:** seçilen kanal dizisi, karaliste/aktif maskeleri, kanal başına
  SNR/JSR/PER tahminleri, üç mimarinin PDR/etkin SNR özetleri, jammer tipi,
  güven skoru, tespit penceresi ve sınıflandırıcı öznitelikleri.

**Kabul:** Spot, sweep ve barrage altında
`pdr_adaptive > pdr_fhss > pdr_fixed`; nominal, spoofing ve replay için
`jammer_detected == false`; aktif kanal sayısı hiçbir zaman
`min_active_channels` altına düşmez; jammer bitince karaliste cooldown sonunda
temizlenir; aynı telemetri/config bit düzeyinde aynı sonucu üretir. Bu
kriterler `tests/test_all.m` içindeki 22 testle doğrulanır.

## 6. Faz 3 — Fiziksel Rezidüel + SAX Sembolik Gramer & Spoofing Dedektörü

**Dosya:** `lib/grammar_detector.m`

1. **Elektromekanik gözlemci:** ölçülen gerilim/akım ve RPM'den beklenen açısal
   ivme; akımdan beklenen RPM ve konum türevi rezidüelleri. Eşik: konfigürasyondaki
   `rpm_residual_warn`, `position_residual_warn`.
2. **SAX kodlayıcı:** her rezidüel/telemetri kanalı için kayan pencere →
   Z-normalizasyon → PAA (`paa_segments`) → SAX (`sax_alphabet` = 6, Gauss
   kesme noktaları) → sembol sözcükleri.
3. **Markov modeli:** nominal veriden n-gram (`ngram_order` = 3) geçiş
   olasılıkları, Laplace düzeltmesi; `surprise = -log2(P(geçiş))`.
4. **Skorlama:** `surprise_trace` zaman serisi; eşik üstü bölgeler
   `telemetry_spoofing` (fiziksel rezidüel + sürpriz) ve `replay_attack`
   (zaman/kanal fazı + sürpriz) olarak yerelleştirilir.
5. **Metrikler:** yakalama oranı, yerelleştirme gecikmesi, FPR.

**Kabul:** spoofing ve replay için > %90 yakalama, nominal FPR < %2, tespit
gecikmesi < 1 s; saf fiziksel rezidüel ile saf gramer skorunun birleşimi her
ikisinden daha iyi.

## 7. Faz 4 — CLI, Canlı Seri Port / JSONL Köprüsü ve PNG Rapor

**Dosyalar:** `tools/cli_eccm.m`, `Makefile`

```bash
octave --no-gui --quiet --eval "cli_eccm('simulate', '--scenario', 'sweep_jamming', '--seed', '7')"
octave --no-gui --quiet --eval "cli_eccm('detect', '--input', 'capture.jsonl')"
octave --no-gui --quiet --eval "cli_eccm('verify')"
octave --no-gui --quiet --eval "cli_eccm('stream', '--port', '/dev/ttyUSB0', '--baud', '921600')"
```

- `simulate`: senaryo üretimi + ECCM + dedektör + rapor.
- `detect`: JSONL dosyasından çevrimdışı tespit.
- `verify`: test/benchmark doğrulaması.
- `stream`: ESP32/NRF24L01 canlı JSONL satırlarını okur.
- Çıktı şeması: `signal-grammar.telemetry/1.0` (satır başına bir JSON nesnesi).
- `docs/images/eccm_report.png`: 4 panel — (1) FHSS kanal/SNR, (2) fiziksel
  rezidüel, (3) SAX sürpriz izi, (4) PDR/karaliste özeti. Headless gnuplot.
- `make test`, `make verify`, `make demo`.

## 8. Faz 5 — Monte Carlo ECCM Benchmark, CI ve Vitrin README

**Dosyalar:** `analysis/run_analysis.m`, `.github/workflows/ci.yml`, `README.md`

- `JSR` = -5…+20 dB, 1 dB adım, 200+ Monte Carlo tohumu.
- Eğriler: Sabit Frekans vs Standart FHSS vs Adaptive Blacklisted FHSS PDR.
- Matris: spoofing/replay yakalama doğruluğu ve FPR (senaryo × SNR/JSR).
- Çıktı: `docs/images/monte-carlo-eccm.png` + `results/*.mat`/CSV.
- CI: Ubuntu + `octave`, `octave-signal`, `gnuplot-nox`, `ghostscript`,
  `fonts-dejavu`; headless `make test`, `make verify`, benchmark smoke.
- README: mimari, hızlı başlangıç, ekran görüntüleri, metrik tabloları,
  donanım bağlantı şeması, tekrarlanabilirlik sözleşmesi.

## 9. Komutlar ve Tekrarlanabilirlik

```bash
make test     # Faz 1 fizik/telemetri + Faz 2 ECCM testleri (octave --no-gui)
make clean    # results/, octave-workspace ve geçici dosyaları siler
```

- Tüm rastgelelik `(scenario, seed)` ile tohumlanır; testler sabit tohum kullanır.
- Simülasyon çıktıları `results/` altına yazılır (git'e girmez).
- Faz 4'te `make demo`, Faz 5'te `make verify` ve CI aynı giriş noktalarını kullanır.

## 10. Riskler ve Önlemler

| Risk | Önlem |
|---|---|
| Fiziksel modelin aşırı basitleşmesi | Gerçek motor parametreleri (`J, b, K_t, K_e, R, L`) + tork/EMK dengesi + itki modeli |
| Testlerin rastgele kırılganlığı | Sabit tohum, geniş ama anlamlı toleranslar, ölçülebilir etiketler |
| Adaptive FHSS'in barrage'da kilitlenmesi | Güvenli geri dönüş + karaliste süresi sınırı |
| SAX/Markov'un aşırı uyumu | Nominal/eğitim ayrımı, Laplace düzeltmesi, FPR hedefi |
| Donanım farklılıkları | Faz 4 JSONL şeması + `--input` ile aynı boru hattı |
| Octave sürüm farkları | Çekirdek işlevler + `octave-signal`; CI'da sabit sürüm |

