#!/usr/bin/env bash
# Linux için tek dosyalık, kurulabilir AppImage paketi üretir.
#
# Kullanım:
#   ./tool/build_appimage.sh
#   ./tool/build_appimage.sh --skip-build   # zaten derlenmiş Linux paketini paketler
#
# Çıktı: dist/Envanter-<sürüm>-x86_64.AppImage
# Paketlenen AppImage hem doğrudan çalıştırılır hem de:
#   ./Envanter-<sürüm>-x86_64.AppImage --install     (uygulama menüsüne kurar)
#   ./Envanter-<sürüm>-x86_64.AppImage --uninstall   (menüden kaldırır, veriler kalır)
# ya da Ayarlar → Masaüstü üzerinden tek tıkla kurulur.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_ID="com.envanter.envanter"
SKIP_BUILD=0

for arg in "$@"; do
  case "$arg" in
    --skip-build) SKIP_BUILD=1 ;;
    -h|--help)
      echo "Kullanım: $0 [--skip-build]"
      exit 0
      ;;
    *)
      echo "Bilinmeyen seçenek: $arg" >&2
      exit 1
      ;;
  esac
done

# CMake sistem PATH'inde yoksa Android SDK altındaki CMake'i bul.
if ! command -v cmake >/dev/null 2>&1; then
  for sdk_root in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}" "$HOME/Android/Sdk"; do
    [ -n "$sdk_root" ] || continue
    found="$(find "$sdk_root/cmake" -maxdepth 3 -type f -path '*/bin/cmake' 2>/dev/null | sort -V | tail -n 1 || true)"
    if [ -n "$found" ]; then
      export PATH="$(dirname "$found"):$PATH"
      break
    fi
  done
fi

# Flutter sistem PATH'inde yoksa yaygın kurulum yerlerine bak.
if ! command -v flutter >/dev/null 2>&1; then
  for dir in "$HOME/development/flutter/bin" "$HOME/flutter/bin" "/opt/flutter/bin"; do
    if [ -x "$dir/flutter" ]; then
      export PATH="$dir:$PATH"
      break
    fi
  done
fi

# appimagetool'u bul: APPIMAGETOOL ortam değişkeni, PATH ya da yaygın yerel yollar.
find_appimagetool() {
  if [ -n "${APPIMAGETOOL:-}" ] && [ -x "$APPIMAGETOOL" ]; then
    echo "$APPIMAGETOOL"
    return 0
  fi
  if command -v appimagetool >/dev/null 2>&1; then
    command -v appimagetool
    return 0
  fi
  for candidate in \
    "$HOME/development/appimagetool/appimagetool-x86_64.AppImage" \
    "$HOME/.local/bin/appimagetool" \
    "$HOME/.local/bin/appimagetool-x86_64.AppImage" \
    "/usr/local/bin/appimagetool"; do
    if [ -x "$candidate" ]; then
      echo "$candidate"
      return 0
    fi
  done
  return 1
}

APPIMAGETOOL_BIN="$(find_appimagetool || true)"
if [ -z "$APPIMAGETOOL_BIN" ]; then
  echo "Hata: appimagetool bulunamadı. PATH'e ekleyin ya da APPIMAGETOOL=/yol/appimagetool verin." >&2
  exit 1
fi

ARCH="$(uname -m)"
if [ "$ARCH" = "x86_64" ]; then
  FLUTTER_ARCH="x64"
elif [ "$ARCH" = "aarch64" ]; then
  FLUTTER_ARCH="arm64"
else
  echo "Desteklenmeyen mimari: $ARCH" >&2
  exit 1
fi

VERSION="$(awk -F'[ :+]+' '/^version:/ {print $2; exit}' "$ROOT/pubspec.yaml")"
[ -n "$VERSION" ] || { echo "pubspec.yaml sürümü okunamadı" >&2; exit 1; }

cd "$ROOT"

if [ "$SKIP_BUILD" -eq 0 ]; then
  command -v flutter >/dev/null 2>&1 || { echo "Hata: flutter bulunamadı." >&2; exit 1; }
  command -v cmake >/dev/null 2>&1 || { echo "Hata: cmake bulunamadı." >&2; exit 1; }
  echo "==> Flutter Linux release derleniyor ($VERSION)..."
  flutter build linux --release
fi

BUNDLE="$ROOT/build/linux/$FLUTTER_ARCH/release/bundle"
if [ ! -x "$BUNDLE/envanter" ]; then
  echo "Hata: Linux derleme çıktısı yok: $BUNDLE/envanter" >&2
  exit 1
fi

APPDIR="$ROOT/build/appimage/Envanter.AppDir"
rm -rf "$APPDIR"
mkdir -p \
  "$APPDIR/usr/bin" \
  "$APPDIR/usr/share/applications" \
  "$APPDIR/usr/share/metainfo" \
  "$APPDIR/usr/share/icons/hicolor/512x512/apps" \
  "$APPDIR/usr/share/icons/hicolor/256x256/apps" \
  "$APPDIR/usr/share/icons/hicolor/128x128/apps"

echo "==> AppDir kuruluyor..."
# Flutter Linux çıktısı `envanter` yürütülebilirinin yanında `lib/` ve `data/` bekler.
cp -a "$BUNDLE/." "$APPDIR/usr/bin/"

# Uygulama simgesi (tek kaynak: tool/simge.py → fastlane/.../icon.png).
ICON_SRC="$ROOT/fastlane/metadata/android/en-US/images/icon.png"
if [ ! -f "$ICON_SRC" ]; then
  echo "Hata: uygulama simgesi yok ($ICON_SRC). Önce python3 tool/simge.py çalıştırın." >&2
  exit 1
fi
cp "$ICON_SRC" "$APPDIR/$APP_ID.png"
cp "$ICON_SRC" "$APPDIR/.DirIcon"
cp "$ICON_SRC" "$APPDIR/usr/share/icons/hicolor/512x512/apps/$APP_ID.png"
cp "$ICON_SRC" "$APPDIR/usr/bin/data/icon.png"

# 256 ve 128 px simgeleri Python Pillow varsa üret, yoksa 512'yi kopyala.
python3 - "$ICON_SRC" \
  "$APPDIR/usr/share/icons/hicolor/256x256/apps/$APP_ID.png" \
  "$APPDIR/usr/share/icons/hicolor/128x128/apps/$APP_ID.png" <<'PY'
import shutil, sys
src, out256, out128 = sys.argv[1:4]
try:
    from PIL import Image
    im = Image.open(src)
    im.resize((256, 256), Image.LANCZOS).save(out256, optimize=True)
    im.resize((128, 128), Image.LANCZOS).save(out128, optimize=True)
except Exception:
    shutil.copyfile(src, out256)
    shutil.copyfile(src, out128)
PY

# Masaüstü başlatıcı (.desktop) ve AppStream metaverisi.
cp "$ROOT/linux/packaging/$APP_ID.desktop" "$APPDIR/$APP_ID.desktop"
cp "$ROOT/linux/packaging/$APP_ID.desktop" "$APPDIR/usr/share/applications/$APP_ID.desktop"
cp "$ROOT/linux/packaging/$APP_ID.metainfo.xml" "$APPDIR/usr/share/metainfo/$APP_ID.metainfo.xml"

if command -v desktop-file-validate >/dev/null 2>&1; then
  desktop-file-validate "$APPDIR/$APP_ID.desktop"
fi
if command -v appstreamcli >/dev/null 2>&1; then
  appstreamcli validate --no-net "$APPDIR/usr/share/metainfo/$APP_ID.metainfo.xml"
fi

# AppRun: kütüphane yolunu ayarlar; --install / --uninstall ile uçbirimden kurulum sunar.
cat > "$APPDIR/AppRun" <<'APPRUN'
#!/usr/bin/env bash
set -euo pipefail

HERE="$(dirname "$(readlink -f "$0")")"
APP_ID="com.envanter.envanter"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
INSTALL_DIR="$DATA_HOME/envanter"
INSTALLED_BIN="$INSTALL_DIR/Envanter.AppImage"
DESKTOP_DST="$DATA_HOME/applications/$APP_ID.desktop"

refresh_caches() {
  if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$DATA_HOME/applications" >/dev/null 2>&1 || true
  fi
  if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -f -t "$DATA_HOME/icons/hicolor" >/dev/null 2>&1 || true
  fi
}

case "${1:-}" in
  --install)
    if [ -z "${APPIMAGE:-}" ] || [ ! -f "$APPIMAGE" ]; then
      echo "Hata: --install yalnızca AppImage dosyası üzerinden çalıştırılabilir." >&2
      exit 1
    fi
    mkdir -p "$INSTALL_DIR" "$DATA_HOME/applications"
    SRC_REAL="$(readlink -f "$APPIMAGE")"
    DST_REAL="$(readlink -f "$INSTALLED_BIN" 2>/dev/null || echo "$INSTALLED_BIN")"
    if [ "$SRC_REAL" != "$DST_REAL" ]; then
      cp -f "$APPIMAGE" "$INSTALLED_BIN.tmp"
      chmod 755 "$INSTALLED_BIN.tmp"
      mv -f "$INSTALLED_BIN.tmp" "$INSTALLED_BIN"
    else
      chmod 755 "$INSTALLED_BIN"
    fi
    for sz in 128 256 512; do
      src_icon="$HERE/usr/share/icons/hicolor/${sz}x${sz}/apps/$APP_ID.png"
      if [ -f "$src_icon" ]; then
        mkdir -p "$DATA_HOME/icons/hicolor/${sz}x${sz}/apps"
        cp -f "$src_icon" "$DATA_HOME/icons/hicolor/${sz}x${sz}/apps/$APP_ID.png"
      fi
    done
    ESC_BIN="${INSTALLED_BIN//\\/\\\\}"
    ESC_BIN="${ESC_BIN//\"/\\\"}"
    ESC_BIN="${ESC_BIN//\$/\\\$}"
    ESC_BIN="${ESC_BIN//\`/\\\`}"
    ESC_BIN="${ESC_BIN//%/%%}"
    TRY_BIN="${INSTALLED_BIN//\\/\\\\}"
    TRY_BIN="${TRY_BIN// /\\ }"
    cat > "$DESKTOP_DST" <<EOF
[Desktop Entry]
Type=Application
Name=Envanter
GenericName=Visual Inventory
GenericName[tr]=Görsel Envanter
Comment=Visual inventory for home, workshop, or library — offline with optional local-network sync
Comment[tr]=Ev, atölye ve kütüphane için görsel envanter — sunucusuz, isteğe bağlı yerel ağ eşitlemeli
Exec="$ESC_BIN" %U
TryExec=$TRY_BIN
Icon=$APP_ID
Terminal=false
Categories=Utility;
Keywords=inventory;home;items;storage;qr;barcode;
Keywords[tr]=envanter;ev;eşya;depo;kütüphane;koli;qr;barkod;
StartupNotify=true
StartupWMClass=$APP_ID
EOF
    refresh_caches
    echo "Envanter kuruldu: $INSTALLED_BIN"
    echo "Başlatıcı: $DESKTOP_DST"
    exit 0
    ;;
  --uninstall)
    rm -f "$DESKTOP_DST" "$INSTALLED_BIN"
    for sz in 128 256 512; do
      rm -f "$DATA_HOME/icons/hicolor/${sz}x${sz}/apps/$APP_ID.png"
    done
    rmdir "$INSTALL_DIR" 2>/dev/null || true
    refresh_caches
    echo "Envanter uygulama menüsünden kaldırıldı (envanter verileri korundu: $DATA_HOME/$APP_ID)."
    exit 0
    ;;
  --help|-h)
    echo "Envanter (Linux AppImage)"
    echo "  --install     Uygulamayı kullanıcı menüsüne kurar (~/.local/share/)"
    echo "  --uninstall   Uygulama menüsünden kaldırır (verilere dokunmaz)"
    exit 0
    ;;
esac

# sqflite_common_ffi/sqlite3 çalışma anında `libsqlite3.so` adını arar. Geliştirme
# paketi (libsqlite3-dev) kurulu olmayan dağıtımlarda yalnızca `libsqlite3.so.0`
# vardır; sistemin kendi `libsqlite3.so.0`'ına geçici bir sembolik bağ açılır
# (böylece her dağıtımda kendi glibc ve GTK3 sürümüyle uyumlu SQLite kullanılır).
SHIM_DIR=""
if ! LC_ALL=C ldconfig -p 2>/dev/null | grep -q 'libsqlite3\.so '; then
  LD_ARCH="x86-64"
  [ "$(uname -m)" = "aarch64" ] && LD_ARCH="AArch64"
  HOST_SQLITE="$(LC_ALL=C ldconfig -p 2>/dev/null | awk -v a="$LD_ARCH" '$0 ~ "libsqlite3\\.so\\.0 \\(.*" a {print $NF; exit}' || true)"
  if [ -z "$HOST_SQLITE" ]; then
    for candidate in \
      /usr/lib/x86_64-linux-gnu/libsqlite3.so.0 \
      /usr/lib/aarch64-linux-gnu/libsqlite3.so.0 \
      /usr/lib64/libsqlite3.so.0 \
      /usr/lib/libsqlite3.so.0 \
      /lib/x86_64-linux-gnu/libsqlite3.so.0; do
      [ -e "$candidate" ] && HOST_SQLITE="$candidate" && break
    done
  fi
  if [ -n "$HOST_SQLITE" ]; then
    if [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -d "$XDG_RUNTIME_DIR" ] && [ -O "$XDG_RUNTIME_DIR" ]; then
      SHIM_DIR="$XDG_RUNTIME_DIR/envanter-shlib"
      mkdir -p -m 700 "$SHIM_DIR"
    else
      SHIM_DIR="$(mktemp -d "${TMPDIR:-/tmp}/envanter-shlib.XXXXXX")"
    fi
    ln -sf "$HOST_SQLITE" "$SHIM_DIR/libsqlite3.so"
  fi
fi

export LD_LIBRARY_PATH="$HERE/usr/bin/lib${SHIM_DIR:+:$SHIM_DIR}${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export XDG_DATA_DIRS="${XDG_DATA_DIRS:-/usr/local/share:/usr/share}:$HERE/usr/share"
exec "$HERE/usr/bin/envanter" "$@"
APPRUN
chmod 755 "$APPDIR/AppRun"

mkdir -p "$ROOT/dist"
OUT="$ROOT/dist/Envanter-$VERSION-$ARCH.AppImage"
rm -f "$OUT"

echo "==> AppImage paketleniyor: $OUT"
# FUSE olmayan ortamlarda (kapsayıcı, CI) appimagetool'un kendisi de çıkarsın diye
# gerekirse APPIMAGE_EXTRACT_AND_RUN=1 kullanılabilir.
if ARCH="$ARCH" "$APPIMAGETOOL_BIN" --no-appstream "$APPDIR" "$OUT" 2>/dev/null; then
  :
else
  ARCH="$ARCH" APPIMAGE_EXTRACT_AND_RUN=1 "$APPIMAGETOOL_BIN" --no-appstream "$APPDIR" "$OUT"
fi
chmod 755 "$OUT"

echo "==> Hazır: $OUT ($(du -h "$OUT" | cut -f1))"
