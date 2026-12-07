<p align="center">
  <img src="fastlane/metadata/android/en-US/images/icon.png" alt="Envanter simgesi" width="112">
</p>

<h1 align="center">Envanter</h1>

<p align="center">
  Ev, atölye, depo ya da kütüphane için sunucusuz, görsel envanter uygulaması.<br>
  Android ve Linux masaüstünde çalışır · Türkçe ve İngilizce
</p>

<p align="center">
  <strong>Türkçe</strong> · <a href="README.en.md">English</a>
</p>

<p align="center">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/2.png" width="30%"
       alt="Bir klasörün içi: deste görünümünde klasör kartları">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/1.png" width="30%"
       alt="Ana ekran: ızgara görünümünde kütüphane envanteri">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/3.png" width="30%"
       alt="Sol menü: paneller, sayfalar ve toplam kayıt sayısı">
</p>

<p align="center"><sub>Soldan sağa: deste görünümünde bir klasörün içi, ızgara görünümünde bir kütüphane
ve sol menü (birincisi ve sonuncusu İngilizce arayüzle).</sub></p>

## Özellikler

Tüm kayıtlar tek bir ağaçta (klasör veya eşya) tutulur. Sunucu ya da hesap gerekmez;
veriler cihazda saklanır, istenirse yerel ağda paylaşılır.

- **Görünümler ve düzen:** Deste, liste ve ızgara görünümleri; sınırsız klasör derinliği;
  açık/koyu tema ve tablet/yatay düzen; sürükle-bırak taşıma, toplu seçim, sık kullanılanlar,
  **Çekmece** (yeri belirsizler) ve **Kayıp** takibi.
- **Hızlı kayıt ve ekler:** Fotoğraf, simge, renk, not, seri ekleme (kamerayla art arda
  veya galeriden toplu), eşyayı tek dokunuşla **çoğaltma** ve dosya ekleri (PDF, fotoğraf,
  video, bağlantı).
- **Arama, QR ve barkod:** Türkçe harf duyarsız arama, filtreler ve cihaz içi **görüntüyle
  arama**; açık kaynak **zxing-cpp** ile QR ve ürün barkodu okuma, yazdırılabilir A4 QR
  etiketi, koli dökümü (PDF / CSV) ve **sayım / denetim** sihirbazı.
- **Stok, tarih ve takip:** Adet ve ölçü birimi, farklı son kullanma tarihli paketler,
  raf ömrü, garanti ve bildirimler; **alışveriş listesi** (ana ekran widget'ı ile),
  **periyodik bakım** ve servis geçmişi, iade günü bildirimli **emanet** takibi ve **değer**
  dökümü (PDF).
- **Çoklu envanter ve yedekleme:** Ev, Atölye, Kütüphane gibi ayrı envanterler;
  envanterler arası arama ve aktarma; açık `.zip` dışa/içe aktarma, haftalık otomatik
  yedekleme ve 30 günlük çöp kutusu.
- **Yerel ağda ortak kullanım:** Aynı Wi-Fi ağında (Android ve Linux arasında) sunucusuz
  eşitleme; alan bazlı birleştirme, onay akışı, roller, kaydı en son kimin değiştirdiği ve
  **"Yalnızca bende"** özel kayıtları.

## Kurulum

APK ve AppImage dosyaları deponun **Releases** sayfasındadır; `SHA256SUMS.txt` ile doğrulanabilir.

### Android

- Tek dosya (`Envanter-<sürüm>.apk`), her telefon ve tablette çalışır.
- Android 7.0 ve üstü (`minSdk 24`).
- Google Play Hizmetleri veya kapalı kaynak kütüphane gerektirmez.

### Linux (AppImage)

x86_64 Linux dağıtımlarında (glibc 2.34 ve üstü: Ubuntu 22.04, Debian 12, Fedora 35 ve sonrası)
tek dosyalık AppImage olarak doğrudan çalışır:

```bash
chmod +x Envanter-*-x86_64.AppImage
./Envanter-*-x86_64.AppImage
```

Uygulama menüsüne simgesiyle kurmak için (yönetici yetkisi gerekmez):

- Uygulamanın içinden: **Ayarlar → Bana ait → Masaüstü → Uygulama menüsüne kur**
- Uçbirimden: `./Envanter-*-x86_64.AppImage --install` (`--uninstall` ile kaldırılır)
- Ya da **Gear Lever** / **AppImageLauncher** ile

Veriler `~/.local/share/com.envanter.envanter/` altında saklanır (kaldırıldığında
dokunulmaz). Canlı kamera taraması ve GPS konumu yalnızca Android'dedir; yerel ağ
eşitlemesi Android ve Linux cihazlar arasında doğrudan çalışır.

Telefonla eşitlemek için bilgisayardan telefonun envanterine katıl (**Ortak kullanım → Ağı
tara**). Bağlantıyı hep bilgisayar kurar; güvenlik duvarında ayar gerekmez. Masaüstü uygulaması
açıkken eşitlenir (pencere küçültülmüş olsa da); telefondaki gibi arka planda eşitleme yoktur.
İsteğe bağlı: 47810 kapısına izin verirsen (ör. `sudo ufw allow 47810`) telefondaki değişiklikler
bilgisayara beklemeden gelir.

## Kaynaktan derleme

Flutter SDK kuruluysa:

```bash
flutter pub get
flutter test
flutter build apk --release          # Android APK (android/key.properties yoksa imzasız)
flutter build linux --release        # Linux masaüstü
./tool/build_appimage.sh             # Linux AppImage
./tool/build_release.sh              # yayın dosyaları (dist/release-<sürüm>/)
```

## Lisans

Telif hakkı © 2026 Murat Boy

Envanter özgür yazılımdır: Özgür Yazılım Vakfı'nın yayımladığı GNU Genel Kamu Lisansı'nın
3. sürümünün (GPL-3.0) koşullarıyla yeniden dağıtılabilir ve değiştirilebilir. Yararlı
olması umuduyla dağıtılır, ama hiçbir garantisi yoktur; satılabilirlik ya da belirli bir
amaca uygunluk garantisi de yoktur. Lisansın tam metni [LICENSE](LICENSE) dosyasında.

Uygulamayla gelen Manrope ve Fraunces yazı tipleri kendi lisanslarıyla, SIL Open Font
License 1.1 ile dağıtılır (`assets/fonts/*-OFL.txt`).

## Geliştirme notu

Envanter, yapay zekâ kodlama araçlarının yardımıyla geliştirildi. Kodun, testlerin, belgelerin ve
paketleme betiklerinin büyük bölümü bu araçlarla yazıldı; tasarım kararları, inceleme ve cihaz
testleri bana ait.
