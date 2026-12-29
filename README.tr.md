# OmaNews - Resmi Omarchy Linux Haber ve Dağıtım Bülten Merkezi

[![Buy Me A Coffee](https://img.shields.io/badge/Buy_Me_A_Coffee-Support_Development-FFDD00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=black)](https://buymeacoffee.com/ozdil)

![OmaNews Preview](preview.png)

Omarchy Linux için resmi haber bültenleri, dağıtım sürüm duyuruları ve masaüstü bildirim merkezi.

Geliştirici: Ozan Özdil (ozdil)  
Lisans: MIT  
Sürüm: 1.5.1  
Eklenti Kimliği: `ozdil.omacom-news`

---

## Özellikler

- Çoklu Akış Toplayıcı: Resmi Omarchy Haberleri (`omarchy.org/news/rss.xml`), GitHub dağıtım sürümleri (`omacom/omarchy/releases.atom`) ve yerel işletim sistemi paket sürüm kontrollerini (`pacman -Q omarchy`) birleştirir.
- Kategori Sınıflandırması: Sürüm (Release), Vakıf (Foundation), Dağıtım (Distro), Topluluk (Community) ve Ekosistem bültenleri için otomatik etiketleme.
- Yerel Rust Motoru: İzole süreç grupları, bellek sınırları, sıkı HTTPS URL doğrulaması ve güvenli RSS/Atom/HTML temizleme uygulayan yerel arka uç.
- Otomatik Doğrulanmış Motor Kurulumu: İlk kullanımda resmi statik Linux `omacomnews-engine` ikilisini (`x86_64` veya `aarch64`) indirir, hem arşiv hem yürütülebilir dosya için sabit SHA-256 özetlerini doğrular ve yönetici yetkisi gerektirmeden kullanıcı dizinine kurulur.
- Masaüstü Bildirimleri: Yeni bültenler veya dağıtım sürümleri yayımlandığında yerel masaüstü uyarıları (`omarchy-notification-send` ve `notify-send` yedeği).
- Wayland ve X11 Pano Entegrasyonu: Makale kartındaki kopyalama düğmesi veya `c` / `C` kısayolu ile doğrulanmış `https://` bağlantılarını panoya (`wl-copy` / `xclip`) kopyalama.
- Yerel Quickshell Arayüzü: Omarchy 4.6 / Qt 6.12 uyumlu üst/yan çubuk eklentisi (`Panel.qml`), bağımsız pencere (`qml/shell.qml`, `--standalone`), kategori sekmeleri ve uygulama içi okuma penceresi (`ReaderModal`).
- Çevrimdışı Dayanıklılık: `$XDG_DATA_HOME/omarchy/omacom-news` altında `0700` dizin / `0600` dosya izinli atomik önbellek ve yedek bülten akışı.

---

## Gereksinimler

- `curl` (HTTPS akış indirme ve ilk kullanım motor kurulumu için)
- `tar`, `gzip`, `sha256sum` (arşiv doğrulama ve açma için standart sistem araçları)
- `libnotify` (`notify-send` üzerinden masaüstü bildirimleri için)
- `pacman` (yerel paket sürüm kontrolü için)
- `wl-clipboard` (`wl-copy`) veya `xclip` (isteğe bağlı, pano kopyalama için)

Son kullanıcılar için Rust derleme zinciri gerekmez.

---

## Kurulum

Eklentiyi tek komutla ekleyin ve etkinleştirin:

```bash
omarchy plugin add https://github.com/ozdil/omarchy-omacom-news.git --enable
```

İsterseniz `~/.config/omarchy/shell.json` dosyasında `bar.layout.right` bölümüne `ozdil.omacom-news` kaydını ekleyip kabuğu yeniden başlatabilirsiniz:

```bash
omarchy-restart-shell
```

### İlk Kullanımda Otomatik Motor Kurulumu

Derlenmiş ikili dosyalar bu Git deposuna eklenmez. İlk açılışta `scripts/install-engine.sh` (180 saniye zaman aşımı ile) otomatik çalışır:

1. Linux mimarisini algılar (`x86_64` veya `aarch64`).
2. `v1.5.1` sürümünü destekleyen değişmez `engine-v1.5.1` sürümünden statik `musl` arşivini yalnızca HTTPS üzerinden indirir (GitHub Actions SLSA üretim kanıtı ile doğrulanabilir).
3. Arşivi açmadan önce sabit SHA-256 özetini (`TAR_SHA`), kurulumdan önce ise çıkarılan `omacomnews-engine` dosyasının özetini (`BIN_SHA`) `sha256sum -c -` ile kontrol eder.
4. Yönetici yetkisi gerektirmeden `${XDG_DATA_HOME:-$HOME/.local/share}/omarchy-omacom-news/omacomnews-engine` kullanıcı dizinine atomik olarak kurulur.

İlk indirme başarısız olursa (örneğin çevrimdışıyken) otomatik sorgulama durdurulur ve arayüzde **Retry** düğmesi gösterilir.

### Kaldırma Sonrası Temizlik

Eklentiyi kaldırdığınızda indirilen motor ve önbellek dizinleri silinmez. Tam temizlik için:

```bash
rm -rf "${XDG_DATA_HOME:-$HOME/.local/share}/omarchy-omacom-news"
rm -rf "${XDG_DATA_HOME:-$HOME/.local/share}/omarchy/omacom-news"
```

---

## Kullanım

```bash
# Çubuk panelini aç/kapat (yoksa bağımsız pencereye düşer)
./omacomnews-dashboard

# Doğrudan bağımsız Quickshell penceresini aç
./omacomnews-dashboard --standalone

# Durum JSON çıktısı (gerekirse doğrulanmış motoru kurar)
./omacomnews-status

# Ek motor bayrağı ile çalıştır
./omacomnews-status --json

# Doğrudan ince yönlendiriciyi çağır (indirme yapmaz; eksikse 127 döner)
./bin/omacomnews-engine --json

# Tüm bültenleri okundu işaretle
./bin/omacomnews-engine --mark-all-read

# Kurulu ikilinin SHA-256 özetini çevrimdışı doğrula
./scripts/install-engine.sh --check
```

---

## Development

Geliştirici ve CI doğrulama komutları (Rust derleme zinciri ve `shellcheck` gerektirir):

```bash
cargo clippy --all-targets -- -D warnings
cargo test --locked
shellcheck omacomnews-dashboard omacomnews-status
shellcheck -s sh bin/omacomnews-engine scripts/install-engine.sh
shellcheck tests/test-installer.sh
bash tests/test-installer.sh
omarchy plugin validate .
```

---

## Lisans

MIT Lisansı. Ayrıntılar için [LICENSE](LICENSE) dosyasına bakın.
