import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

import 'app.dart';
import 'core/app_paths.dart';
import 'core/platform_info.dart';
import 'core/theme.dart';
import 'data/library.dart';
import 'services/background.dart';
import 'services/platform_bridge.dart';
import 'state/inventory_host.dart';
import 'sync/clock.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isLinux) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  // Uygulama kapalıyken arka planda açılmış bir iş varsa veritabanını bıraksın.
  await PlatformBridge.waitBackgroundIdle();
  if (!isDesktopOS) SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  await AppPaths.init();
  // Linux'ta veritabanları da XDG veri dizininde (sqflite_common_ffi'ın çalışma dizinine
  // bağlı `.dart_tool/` varsayılanı salt okunur AppImage'da yazamazdı).
  final String dbDir;
  if (Platform.isLinux) {
    dbDir = p.join(AppPaths.rootDir, 'db');
    Directory(dbDir).createSync(recursive: true);
  } else {
    dbDir = await getDatabasesPath();
  }
  // Bu cihazdaki envanterler ve hangisinin açık olduğu; kişisel ayarlar da orada.
  final library = await InventoryLibrary.load(rootDir: AppPaths.rootDir, dbDir: dbDir);
  InventoryLibrary.current = library;
  // Dikey ve yatay (yatayda ayrı düzen); kişi "Ekranı döndür"ü kapattıysa telefonda hep dikey.
  await applyOrientation(rotate: library.global['rotate_screen'] != '0');
  // Eşitleme damgalarının saati: otomatik değilse öğrenilmiş düzeltmesiyle.
  SyncClock.restore(auto: await PlatformBridge.autoTime());
  final host = InventoryHost(library);
  // Açılışı bekletmeden ekranı gösterip veriyi arkadan yüklüyoruz (bkz. InventoryHost).
  await host.start();
  // Uygulama yaşarken (arka planda da olsa) Android'in arka plan işi burada çalışır.
  PlatformBridge.onBackgroundTask = (task) => BackgroundWork.run(host, task);
  PlatformBridge.listen();
  runApp(EnvanterRoot(host: host));
}

/// Uygulama kapalıyken Android'in ayrı motorda çalıştırdığı iş (`BackgroundJob.kt`).
@pragma('vm:entry-point')
Future<void> backgroundMain(List<String> args) => BackgroundWork.headless(args.isEmpty ? 'sync' : args.first);
