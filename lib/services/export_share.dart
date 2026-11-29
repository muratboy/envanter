import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../core/platform_info.dart';
import '../core/strings.dart';
import 'platform_bridge.dart';

/// Dosya ve metin paylaşımı: Android'de sistemin paylaşım penceresi (`share_plus`),
/// Linux masaüstünde dosya için yerel "Farklı kaydet" penceresi, metin için pano.
/// (`share_plus` Linux'ta dosya paylaşımını desteklemez, metinde ise yalnızca `mailto:` açar.)
class ExportShare {
  /// Dosyayı paylaşır (Android) ya da kullanıcının seçtiği yere kaydeder (Linux).
  /// Kullanıcı paylaşımı / kaydetmeyi tamamladıysa true, vazgeçtiyse ya da yazma
  /// başarısız olduysa false. [deleteTemp]: Linux'ta kopyalama bitince (veya
  /// vazgeçilince) `/tmp` altındaki geçici dışa aktarma dosyasını temizler.
  static Future<bool> file(
    BuildContext? context, {
    required File file,
    required String mimeType,
    String? suggestedName,
    String? text,
    bool deleteTemp = false,
  }) async {
    if (!isLinuxDesktop) {
      final result = await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: mimeType, name: suggestedName)],
          text: text,
        ),
      );
      return result.status != ShareResultStatus.dismissed;
    }
    final name = suggestedName ?? p.basename(file.path);
    String? saved;
    try {
      saved = await PlatformBridge.saveFile(sourcePath: file.path, suggestedName: name, mimeType: mimeType);
    } on FileSystemException {
      if (context != null && context.mounted) {
        final s = AppStrings.of(context);
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(s.saveFileFailed)));
      }
      return false;
    } finally {
      if (deleteTemp) {
        try {
          if (await file.exists()) await file.delete();
        } on Object {
          // Geçici dosya zaten silinmişse ya da silinemezse sistem temizler.
        }
      }
    }
    if (saved == null) return false;
    if (context != null && context.mounted) {
      final s = AppStrings.of(context);
      final messenger = ScaffoldMessenger.maybeOf(context);
      final savedPath = saved;
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(s.savedToFile(p.basename(savedPath))),
          persist: false,
          action: SnackBarAction(
            label: s.open,
            onPressed: () => PlatformBridge.openFile(savedPath, mimeType, name: p.basename(savedPath)),
          ),
        ));
    }
    return true;
  }

  /// Metni paylaşır (Android) ya da panoya kopyalar (Linux).
  static Future<void> text(BuildContext? context, {required String text, String? subject}) async {
    if (!isLinuxDesktop) {
      await SharePlus.instance.share(ShareParams(text: text, subject: subject));
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (context != null && context.mounted) {
      final s = AppStrings.of(context);
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(s.copiedToClipboard)));
    }
  }
}
