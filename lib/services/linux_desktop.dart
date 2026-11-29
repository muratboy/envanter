import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'attachment_service.dart';
import 'platform_bridge.dart';

/// Linux masaüstünde yerel Android çağrılarının karşılıkları.
///
/// Dosya/klasör seçici ve uygulama açma GTK3 üzerinden (`linux/runner/platform_channel.cc`);
/// dosya işleme (fotoğraf küçültme, otomatik yedek budama, belge kopyalama, küçük resim ve
/// AppImage masaüstü kurulumu) burada saf Dart ile yapılır ki birim testleriyle sınanabilsin.
class LinuxDesktop {
  static const _uuid = Uuid();

  /// Fotoğrafı ayrı yalıtımda açıp en uzun kenarı [max] olacak şekilde JPEG olarak [out]'a yazar.
  /// EXIF yönü uygulanır, saydam zemin (PNG) kâğıt beyazına düzleştirilir; yarım dosya kalmasın
  /// diye önce `.part`'a yazılır.
  static Future<bool> importImage(String sourcePath, String outPath, {int max = 1800, int quality = 88}) =>
      Isolate.run(() => _resizeToJpeg(sourcePath, outPath, max, quality));

  static bool _resizeToJpeg(String sourcePath, String outPath, int maxEdge, int quality) {
    final part = File('$outPath.part');
    try {
      final bytes = File(sourcePath).readAsBytesSync();
      var decoded = img.decodeImage(bytes);
      if (decoded == null) return false;
      decoded = img.bakeOrientation(decoded);
      final longest = math.max(decoded.width, decoded.height);
      if (longest > maxEdge) {
        final k = maxEdge / longest;
        decoded = img.copyResize(
          decoded,
          width: math.max(1, (decoded.width * k).round()),
          height: math.max(1, (decoded.height * k).round()),
          interpolation: img.Interpolation.linear,
        );
      }
      if (decoded.hasAlpha) {
        // Saydam PNG'ler JPEG'de siyah çıkmasın diye beyaz zemin üstüne çizilir.
        final flat = img.Image(width: decoded.width, height: decoded.height);
        img.fill(flat, color: img.ColorRgb8(255, 255, 255));
        img.compositeImage(flat, decoded);
        decoded = flat;
      }
      final out = File(outPath);
      out.parent.createSync(recursive: true);
      part.writeAsBytesSync(img.encodeJpg(decoded, quality: quality), flush: true);
      part.renameSync(out.path);
      return true;
    } on Object {
      try {
        if (part.existsSync()) part.deleteSync();
      } on Object {
        // Temizlik hatası önemsiz.
      }
      return false;
    }
  }

  /// Otomatik yedek dosyasını [folderPath] klasörüne [name] adıyla kopyalar ve aynı envanterin
  /// (ilk rakama kadar aynı önek) en yeni [keep] yedeğini tutar.
  static Future<bool> writeBackup(String folderPath, String sourcePath, String name, int keep) async {
    final dir = Directory(folderPath);
    if (!await dir.exists()) return false;
    final target = File(p.join(dir.path, name));
    final part = File('${target.path}.part');
    try {
      await File(sourcePath).copy(part.path);
      await part.rename(target.path);
      await _pruneBackups(dir, keep, _backupPrefix(name));
      return true;
    } on Object {
      try {
        if (await part.exists()) await part.delete();
      } on Object {
        // Temizlik hatası önemsiz.
      }
      return false;
    }
  }

  static String _backupPrefix(String name) {
    final i = name.indexOf(RegExp('[0-9]'));
    return i < 0 ? name : name.substring(0, i);
  }

  static Future<void> _pruneBackups(Directory dir, int keep, String prefix) async {
    final matches = <File>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final base = p.basename(entity.path);
      if (!base.startsWith(prefix) || !base.endsWith('.zip')) continue;
      if (base.length <= prefix.length) continue;
      final next = base.codeUnitAt(prefix.length);
      if (next < 0x30 || next > 0x39) continue;
      matches.add(entity);
    }
    matches.sort((a, b) => p.basename(b.path).compareTo(p.basename(a.path)));
    for (final old in matches.skip(keep)) {
      try {
        await old.delete();
      } on Object {
        // Silinemeyen eski yedek kalır; yeni yedek yine yazıldı.
      }
    }
  }

  /// GTK seçicisinden gelen dosya yollarını [dir] altına kopyalar; Android'in `pickDocuments`
  /// sonucuyla aynı biçimde döner.
  static Future<List<PickedDocument>> copyDocuments(List<String> paths, String dir, {required int max}) async {
    await Directory(dir).create(recursive: true);
    final out = <PickedDocument>[];
    for (final path in paths) {
      final src = File(path);
      final name = p.basename(path);
      try {
        final size = await src.length();
        if (size > max) {
          out.add(PickedDocument(name: name, size: size, tooLarge: true));
          continue;
        }
        final ext = p.extension(name).toLowerCase().replaceAll(RegExp('[^a-z0-9.]'), '');
        final safeExt = ext.length >= 2 && ext.length <= 10 ? ext : '';
        final fileName = '${_uuid.v4()}$safeExt';
        final target = File(p.join(dir, fileName));
        final part = File('${target.path}.part');
        await src.copy(part.path);
        await part.rename(target.path);
        out.add(PickedDocument(
          name: name,
          file: fileName,
          mime: AttachmentService.mimeOf(name),
          size: size,
        ));
      } on Object {
        out.add(PickedDocument(name: name));
      }
    }
    return out;
  }

  /// Sistemde varsa `pdftoppm` (PDF) ya da `ffmpeg` (video) ile küçük resim üretir.
  /// Araçlar kurulu değilse sessizce false döner.
  static Future<bool> thumbnail(String path, String mime, String out, {int size = 320}) async {
    try {
      await File(out).parent.create(recursive: true);
      if (mime == 'application/pdf') {
        final stem = out.endsWith('.jpg') ? out.substring(0, out.length - 4) : out;
        final r = await Process.run('pdftoppm', [
          '-jpeg',
          '-f',
          '1',
          '-l',
          '1',
          '-singlefile',
          '-scale-to',
          '$size',
          path,
          stem,
        ]);
        return r.exitCode == 0 && await File('$stem.jpg').exists();
      }
      if (mime.startsWith('video/')) {
        final r = await Process.run('ffmpeg', [
          '-y',
          '-ss',
          '00:00:01',
          '-i',
          path,
          '-frames:v',
          '1',
          '-vf',
          'scale=$size:$size:force_original_aspect_ratio=decrease',
          out,
        ]);
        if (r.exitCode == 0 && await File(out).exists()) return true;
        // 1 saniyeden kısa videolarda baştan kare al.
        final fallback = await Process.run('ffmpeg', [
          '-y',
          '-i',
          path,
          '-frames:v',
          '1',
          '-vf',
          'scale=$size:$size:force_original_aspect_ratio=decrease',
          out,
        ]);
        return fallback.exitCode == 0 && await File(out).exists();
      }
      return false;
    } on Object {
      return false;
    }
  }
}

/// AppImage masaüstü kurulumu: indirilen `.AppImage` dosyasını kullanıcı dizinine kopyalar,
/// simgesini ve `.desktop` başlatıcısını ekler (kök yetkisi gerekmez). Kullanıcı verilerine
/// (`~/.local/share/com.envanter.envanter/`) kurulumda ya da kaldırmada dokunmaz.
class DesktopInstaller {
  static const appId = 'com.envanter.envanter';

  /// Çalışan süreç bir AppImage içinden mi başlatıldı.
  static bool get isAppImage => appImagePath != null;

  static String? get appImagePath {
    final path = Platform.environment['APPIMAGE'];
    if (path == null || path.isEmpty) return null;
    return File(path).existsSync() ? path : null;
  }

  static String? get appDir => Platform.environment['APPDIR'];

  static String dataHome([Map<String, String>? env]) {
    final e = env ?? Platform.environment;
    final xdg = e['XDG_DATA_HOME'];
    if (xdg != null && xdg.isNotEmpty) return xdg;
    final home = e['HOME'] ?? '';
    return p.join(home, '.local', 'share');
  }

  static String installedBinaryPath({Map<String, String>? env}) =>
      p.join(dataHome(env), 'envanter', 'Envanter.AppImage');

  static String desktopFilePath({Map<String, String>? env}) =>
      p.join(dataHome(env), 'applications', '$appId.desktop');

  static String iconPath(int size, {Map<String, String>? env}) =>
      p.join(dataHome(env), 'icons', 'hicolor', '${size}x$size', 'apps', '$appId.png');

  /// Uygulama menüsünde kurulu mu.
  static bool isInstalled({Map<String, String>? env}) =>
      File(desktopFilePath(env: env)).existsSync() && File(installedBinaryPath(env: env)).existsSync();

  /// AppImage'i `~/.local/share/envanter/Envanter.AppImage` yoluna kurar, simge ve `.desktop`
  /// dosyasını yazar. Başarılıysa true.
  static Future<bool> install({
    String? sourceAppImage,
    String? sourceAppDir,
    Map<String, String>? env,
    bool refreshDesktopCache = true,
  }) async {
    final srcPath = sourceAppImage ?? appImagePath;
    if (srcPath == null) return false;
    final src = File(srcPath);
    if (!await src.exists()) return false;

    final dest = File(installedBinaryPath(env: env));
    try {
      await dest.parent.create(recursive: true);
      final sameFile = await _sameResolvedPath(src.path, dest.path);
      if (!sameFile) {
        final tmp = File('${dest.path}.tmp');
        await src.copy(tmp.path);
        final ch = await Process.run('chmod', ['755', tmp.path]);
        if (ch.exitCode != 0) {
          try {
            if (await tmp.exists()) await tmp.delete();
          } on Object {
            // Temizlik hatası önemsiz.
          }
          return false;
        }
        await tmp.rename(dest.path);
      } else {
        final ch = await Process.run('chmod', ['755', dest.path]);
        if (ch.exitCode != 0) return false;
      }

      final dir = sourceAppDir ?? appDir;
      if (dir != null) {
        for (final size in const [128, 256, 512]) {
          final srcIcon = File(p.join(dir, 'usr', 'share', 'icons', 'hicolor', '${size}x$size', 'apps', '$appId.png'));
          final fallback = size == 512 ? File(p.join(dir, '$appId.png')) : null;
          final pick = await srcIcon.exists()
              ? srcIcon
              : (fallback != null && await fallback.exists() ? fallback : null);
          if (pick != null) {
            final dstIcon = File(iconPath(size, env: env));
            await dstIcon.parent.create(recursive: true);
            await pick.copy(dstIcon.path);
          }
        }
      }

      final desktopFile = File(desktopFilePath(env: env));
      await desktopFile.parent.create(recursive: true);
      await desktopFile.writeAsString(desktopEntry(dest.path), flush: true);

      if (refreshDesktopCache) await _refreshCaches(dataHome(env));
      return true;
    } on Object {
      return false;
    }
  }

  /// Uygulama menüsündeki başlatıcıyı, simgeleri ve kopyalanan AppImage'i kaldırır.
  /// Envanter verilerine (`com.envanter.envanter/`) dokunulmaz.
  static Future<bool> uninstall({Map<String, String>? env, bool refreshDesktopCache = true}) async {
    try {
      for (final path in [
        desktopFilePath(env: env),
        installedBinaryPath(env: env),
        for (final size in const [128, 256, 512]) iconPath(size, env: env),
      ]) {
        final f = File(path);
        if (await f.exists()) await f.delete();
      }
      final binDir = Directory(p.dirname(installedBinaryPath(env: env)));
      if (await binDir.exists() && await binDir.list().isEmpty) await binDir.delete();
      if (refreshDesktopCache) await _refreshCaches(dataHome(env));
      return true;
    } on Object {
      return false;
    }
  }

  /// Freedesktop `.desktop` içeriği (TR + EN).
  static String desktopEntry(String execPath) {
    // Exec: çift tırnak içinde \, ", $, ` ve alan kodu karakteri % kaçışlanır.
    final execQuoted = '"${execPath
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll(r'$', r'\$')
        .replaceAll('`', r'\`')
        .replaceAll('%', '%%')}"';
    // TryExec: tırnak almaz, yalnızca ters eğik çizgi ve boşluk kaçışlanır.
    final tryExec = execPath.replaceAll(r'\', r'\\').replaceAll(' ', r'\ ');
    return '''[Desktop Entry]
Type=Application
Name=Envanter
GenericName=Visual Inventory
GenericName[tr]=Görsel Envanter
Comment=Visual inventory for home, workshop, or library — offline with optional local-network sync
Comment[tr]=Ev, atölye ve kütüphane için görsel envanter — sunucusuz, isteğe bağlı yerel ağ eşitlemeli
Exec=$execQuoted %U
TryExec=$tryExec
Icon=$appId
Terminal=false
Categories=Utility;
Keywords=inventory;home;items;storage;qr;barcode;
Keywords[tr]=envanter;ev;eşya;depo;kütüphane;koli;qr;barkod;
StartupNotify=true
StartupWMClass=$appId
''';
  }

  static Future<bool> _sameResolvedPath(String a, String b) async {
    try {
      return await File(a).resolveSymbolicLinks() == await File(b).resolveSymbolicLinks();
    } on Object {
      return p.canonicalize(a) == p.canonicalize(b);
    }
  }

  static Future<void> _refreshCaches(String dataDir) async {
    try {
      await Process.run('update-desktop-database', [p.join(dataDir, 'applications')]);
    } on Object {
      // Kurulu değilse masaüstü ortamı kendisi de tarar.
    }
    try {
      await Process.run('gtk-update-icon-cache', ['-f', '-t', p.join(dataDir, 'icons', 'hicolor')]);
    } on Object {
      // Kurulu değilse sorun değil.
    }
  }
}
