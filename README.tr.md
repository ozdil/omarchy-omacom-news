# OmaNews - Resmi Omarchy Linux Haber ve Dağıtım Bülten Merkezi

[![Buy Me A Coffee](https://img.shields.io/badge/Buy_Me_A_Coffee-Support_Development-FFDD00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=black)](https://buymeacoffee.com/ozdil)

![OmaNews Preview](preview.png)

Omarchy Linux için resmi haber bültenleri, dağıtım sürüm duyuruları ve masaüstü bildirim merkezi.

Geliştirici: Ozan Özdil (ozdil)  
Lisans: MIT  
Sürüm: 1.5.0  
Eklenti Kimliği: `ozdil.omacom-news`

---

## Özellikler

- Çoklu Akış Toplayıcı: Resmi Omarchy Haberleri (`omarchy.org/news/rss.xml`), GitHub dağıtım sürümleri (`omacom/omarchy/releases.atom`) ve yerel işletim sistemi paket sürüm kontrollerini (`pacman -Q omarchy`) birleştirir.
- Kategori Sınıflandırması: Sürüm (Release), Vakıf (Foundation), Dağıtım (Distro), Topluluk (Community) ve Ekosistem bültenleri için otomatik etiketleme.
- Yerel Rust Motoru: İzole süreç grupları, bellek sınırları, sıkı HTTPS URL doğrulaması ve güvenli RSS/Atom/HTML temizleme uygulayan yerel arka uç.
- Masaüstü Bildirimleri: Yeni bültenler veya dağıtım sürümleri yayımlandığında yerel masaüstü uyarıları (`omarchy-notification-send` ve `notify-send` yedeği).
- Wayland ve X11 Pano Entegrasyonu: Makale kartındaki kopyalama düğmesi veya `c` / `C` kısayolu ile doğrulanmış `https://` bağlantılarını panoya (`wl-copy` / `xclip`) kopyalama.
- Yerel Quickshell Arayüzü: Omarchy 4.6 / Qt 6.12 uyumlu üst/yan çubuk eklentisi (`Panel.qml`), bağımsız pencere (`qml/shell.qml`, `--standalone`), kategori sekmeleri ve uygulama içi okuma penceresi (`ReaderModal`).
- Çevrimdışı Dayanıklılık: `$XDG_DATA_HOME/omarchy/omacom-news` altında `0700` dizin / `0600` dosya izinli atomik önbellek ve yedek bülten akışı.

---

## Gereksinimler

- `cargo` ve `rustc` (Rust derleme zinciri)
- `curl` (HTTPS akış indirme için)
- `libnotify` (`notify-send` üzerinden masaüstü bildirimleri için)
- `pacman` (yerel paket sürüm kontrolü için)
- `wl-clipboard` (`wl-copy`) veya `xclip` (isteğe bağlı, pano kopyalama için)

---

## Kurulum ve Derleme

```bash
# Eklenti dizinine gidin
cd ~/.config/omarchy/plugins/ozdil.omacom-news

# Motoru kilitli bağımlılıklarla derleyin
cargo build --release --locked

# İkiliyi eklenti dizinine kurun
install -m 755 target/release/omacomnews-engine ./omacomnews-engine
```

---

## Kullanım

```bash
# Çubuk panelini aç/kapat (yoksa bağımsız pencereye düşer)
./omacomnews-dashboard

# Doğrudan bağımsız Quickshell penceresini aç
./omacomnews-dashboard --standalone

# Durum JSON çıktısı
./omacomnews-status

# Makine okunabilir JSON çıktı
./omacomnews-engine --json

# Tüm bültenleri okundu işaretle
./omacomnews-engine --mark-all-read
```

---

## Doğrulama ve Testler

```bash
cargo clippy --all-targets -- -D warnings
cargo test --locked
shellcheck omacomnews-dashboard omacomnews-status
omarchy plugin validate .
```

---

## Lisans

MIT Lisansı. Ayrıntılar için [LICENSE](LICENSE) dosyasına bakın.
