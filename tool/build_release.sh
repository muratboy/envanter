#!/usr/bin/env bash
# Yayın dosyalarını üretir: evrensel APK ve Linux AppImage.
#
# Git'in izlediği dosyaların (çalışma ağacındaki halleriyle) temiz bir kopyası F-Droid'in derleme
# sunucusundaki yollarla derlenir: proje /home/vagrant/build/com.envanter.envanter, paket önbelleği
# onun içinde (.pub-cache, F-Droid tariflerindeki gibi), Android SDK /opt/android-sdk, Flutter SDK
# /home/vagrant/build/srclib/flutter. Neden:
#   - Dart derleyicisi, Flutter'ın ürettiği eklenti kayıt dosyasının tam yolunu libapp.so'ya yazıyor:
#     ev dizininde derlenen APK'da ve AppImage'da bilgisayarın kullanıcı adı görünür.
#   - jni paketinin C kütüphanesi (libdartjni.so) NDK ile derlenir; kırpılınca yollar gider ama ELF
#     yapı kimliği kaynağın, paket önbelleğinin ve NDK'nın yollarından hesaplanmış olarak kalır.
#   - F-Droid geliştiricinin imzaladığı APK'yı ancak kendi derlemesi onunla birebir aynı çıkarsa
#     dağıtır (GitHub'dan ve F-Droid'den kurulan sürümler birbirinin üstüne kurulabilsin).
# Yollar `bwrap` (bubblewrap) ile yalnızca derleme süresince kurulur: root gerekmez, sisteme
# dokunulmaz, hiçbir şey kopyalanmaz (SDK'lar ve önbellek yerlerinden bağlanır).
#
# Kullanım:
#   ./tool/build_release.sh           # APK + AppImage
#   ./tool/build_release.sh --apk     # yalnızca APK
#   ./tool/build_release.sh --keep    # derleme klasörünü silmez (iki derlemeyi karşılaştırmak için)
#
# Çıktı: dist/release-<sürüm>/ → Envanter-<sürüm>.apk, Envanter-<sürüm>-x86_64.AppImage, SHA256SUMS.txt
# APK, android/key.properties ve android/keystore/ (git dışı) varsa yayın anahtarıyla imzalanır; yoksa imzasız
# çıkar (yayınlanamaz; yalnızca yayınlanmış APK ile içeriği karşılaştırmak için). Hata ayıklama anahtarıyla
# imzalanmış APK reddedilir.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_ID="com.envanter.envanter"
BUILD_PATH="/home/vagrant/build/$APP_ID"
WITH_APPIMAGE=1
KEEP=0

for arg in "$@"; do
  case "$arg" in
    --apk) WITH_APPIMAGE=0 ;;
    --keep) KEEP=1 ;;
    -h|--help)
      echo "Kullanım: $0 [--apk] [--keep]"
      exit 0
      ;;
    *)
      echo "Bilinmeyen seçenek: $arg" >&2
      exit 1
      ;;
  esac
done

command -v bwrap >/dev/null 2>&1 || { echo "Hata: bwrap (bubblewrap) bulunamadı." >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "Hata: python3 bulunamadı." >&2; exit 1; }

# Flutter ve JDK sistem PATH'inde yoksa yaygın kurulum yerlerine bak (build_appimage.sh gibi).
if ! command -v flutter >/dev/null 2>&1; then
  for dir in "$HOME/development/flutter/bin" "$HOME/flutter/bin" "/opt/flutter/bin"; do
    if [ -x "$dir/flutter" ]; then
      export PATH="$dir:$PATH"
      break
    fi
  done
fi
command -v flutter >/dev/null 2>&1 || { echo "Hata: flutter bulunamadı." >&2; exit 1; }
if [ -z "${JAVA_HOME:-}" ] && [ -x "$HOME/development/jdk-21/bin/java" ]; then
  export JAVA_HOME="$HOME/development/jdk-21"
fi
FLUTTER_ROOT="$(cd "$(dirname "$(readlink -f "$(command -v flutter)")")/.." && pwd)"
SDK="$(readlink -f "${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}")"
[ -d "$SDK/platforms" ] || { echo "Hata: Android SDK bulunamadı ($SDK); ANDROID_HOME verin." >&2; exit 1; }
PUB="${PUB_CACHE:-$HOME/.pub-cache}"
mkdir -p "$PUB"

VERSION="$(awk -F'[ :+]+' '/^version:/ {print $2; exit}' "$ROOT/pubspec.yaml")"
CODE="$(awk -F'+' '/^version:/ {print $2; exit}' "$ROOT/pubspec.yaml" | tr -d '[:space:]')"
[ -n "$VERSION" ] && [ -n "$CODE" ] || { echo "pubspec.yaml sürümü okunamadı" >&2; exit 1; }

COMMIT="$(git -C "$ROOT" rev-parse --short HEAD)"
if [ -n "$(git -C "$ROOT" status --porcelain --untracked-files=no)" ]; then
  echo "Uyarı: commit edilmemiş değişiklikler de derlemeye giriyor; yayın $COMMIT'e birebir karşılık gelmiyor." >&2
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/envanter-release.XXXXXX")"
SRC="$WORK/src"
mkdir -p "$SRC"
if [ "$KEEP" -eq 0 ]; then
  trap 'rm -rf "$WORK"' EXIT
fi

echo "==> Kaynak kopyalanıyor (git'in izlediği dosyalar, $COMMIT)..."
git -C "$ROOT" ls-files -z | (cd "$ROOT" && tar --null --ignore-failed-read -T - -cf -) | tar -xf - -C "$SRC"

# Yayın anahtarı kopyalanmaz: yerinden, salt okunur bağlanır.
KEY_BINDS=()
SIGNED=0
if [ -f "$ROOT/android/key.properties" ] && [ -d "$ROOT/android/keystore" ]; then
  KEY_BINDS=(--ro-bind "$ROOT/android/key.properties" "$BUILD_PATH/android/key.properties"
             --ro-bind "$ROOT/android/keystore" "$BUILD_PATH/android/keystore")
  SIGNED=1
else
  echo "Uyarı: android/key.properties yok; APK imzasız çıkacak (yayınlanamaz)." >&2
fi

# /home ve /opt yalnızca bu süreç için boş birer tmpfs olur; ev dizini (JDK, Gradle önbelleği) geri
# bağlanır, kopya ve SDK'lar F-Droid'in yollarına. --unshare-pid: derleme bitince Gradle sunucusu gibi
# arta kalan süreçler de kapanır.
FLUTTER_PATH="/home/vagrant/build/srclib/flutter"
echo "==> Derleniyor: $VERSION ($CODE), $BUILD_PATH"
bwrap --dev-bind / / --tmpfs /home --bind "$HOME" "$HOME" --tmpfs /opt --bind "$SDK" /opt/android-sdk \
  --bind "$SRC" "$BUILD_PATH" --bind "$PUB" "$BUILD_PATH/.pub-cache" --bind "$FLUTTER_ROOT" "$FLUTTER_PATH" \
  ${KEY_BINDS[@]+"${KEY_BINDS[@]}"} \
  --unshare-pid --die-with-parent --chdir "$BUILD_PATH" \
  --setenv PATH "$FLUTTER_PATH/bin:$PATH" --setenv PUB_CACHE "$BUILD_PATH/.pub-cache" \
  --setenv ANDROID_HOME /opt/android-sdk --setenv ANDROID_SDK_ROOT /opt/android-sdk \
  --setenv WITH_APPIMAGE "$WITH_APPIMAGE" \
  -- bash -euo pipefail -c '
    flutter --version
    flutter pub get --offline >/dev/null 2>&1 || flutter pub get
    flutter build apk --release
    if [ "$WITH_APPIMAGE" = 1 ]; then ./tool/build_appimage.sh; fi
  '

OUT="$ROOT/dist/release-$VERSION"
mkdir -p "$OUT"
APK="$OUT/Envanter-$VERSION.apk"
cp "$SRC/build/app/outputs/flutter-apk/app-release.apk" "$APK"

echo "==> Denetleniyor..."
# Google'ın bağımlılık bloğu (0x504b4453) olmamalı; libapp.so'da derleyen bilgisayarın ev dizini geçmemeli.
python3 - "$APK" "$HOME/" <<'PY'
import struct, sys, zipfile
path, home = sys.argv[1], sys.argv[2].encode()
data = open(path, 'rb').read()
eocd = data.rfind(b'PK\x05\x06')
cd = struct.unpack('<I', data[eocd + 16:eocd + 20])[0]
ids = []
if data[cd - 16:cd] == b'APK Sig Block 42':
    size = struct.unpack('<Q', data[cd - 24:cd - 16])[0]
    pos = cd - size - 8 + 8
    while pos < cd - 24:
        n = struct.unpack('<Q', data[pos:pos + 8])[0]
        ids.append(struct.unpack('<I', data[pos + 8:pos + 12])[0])
        pos += 8 + n
problems = []
if 0x504B4453 in ids:
    problems.append('imza bloğunda Google bağımlılık bilgisi var')
with zipfile.ZipFile(path) as z:
    for name in z.namelist():
        if name.endswith('libapp.so') and home in z.read(name):
            problems.append(f'{name} içinde ev dizini geçiyor')
print('  imza bloğu:', ', '.join(f'0x{i:08x}' for i in ids) or 'yok')
if problems:
    sys.exit('Hata: ' + '; '.join(problems))
PY

APKSIGNER="$(ls -d "$SDK"/build-tools/*/apksigner 2>/dev/null | sort -V | tail -n 1 || true)"
if [ "$SIGNED" -eq 1 ] && [ -n "$APKSIGNER" ]; then
  CERT="$("$APKSIGNER" verify --print-certs "$APK")"
  grep -E 'certificate (DN|SHA-256 digest)' <<<"$CERT" | sed 's/^/  /' || true
  # Yayın hata ayıklama anahtarıyla imzalanmaz (eski yayın anahtarı da öyleydi; 2026-12-07'de bırakıldı).
  if grep -q 'CN=Android Debug' <<<"$CERT"; then
    echo "Hata: APK hata ayıklama anahtarıyla imzalanmış; android/key.properties yayın anahtarını göstermeli." >&2
    exit 1
  fi
elif [ "$SIGNED" -eq 0 ]; then
  echo "  imzasız"
fi

FILES=("Envanter-$VERSION.apk")
if [ "$WITH_APPIMAGE" -eq 1 ]; then
  ARCH="$(uname -m)"
  FLUTTER_ARCH="x64"
  [ "$ARCH" = "aarch64" ] && FLUTTER_ARCH="arm64"
  if LC_ALL=C grep -a -q -F "$HOME/" "$SRC/build/linux/$FLUTTER_ARCH/release/bundle/lib/libapp.so"; then
    echo "Hata: AppImage'ın libapp.so'sunda ev dizini geçiyor." >&2
    exit 1
  fi
  cp "$SRC/dist/Envanter-$VERSION-$ARCH.AppImage" "$OUT/"
  FILES+=("Envanter-$VERSION-$ARCH.AppImage")
fi

(cd "$OUT" && sha256sum "${FILES[@]}" > SHA256SUMS.txt)
echo "==> Hazır: $OUT"
(cd "$OUT" && ls -l "${FILES[@]}" && cat SHA256SUMS.txt)
if [ "$KEEP" -eq 1 ]; then
  echo "Derleme klasörü: $SRC"
fi
