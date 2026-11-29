import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

import 'package:envanter/app.dart';
import 'package:envanter/core/app_paths.dart';
import 'package:envanter/core/platform_info.dart';
import 'package:envanter/core/theme.dart';
import 'package:envanter/data/database.dart';
import 'package:envanter/data/node.dart';
import 'package:envanter/services/attachment_service.dart';
import 'package:envanter/services/export_share.dart';
import 'package:envanter/services/linux_desktop.dart';
import 'package:envanter/services/platform_bridge.dart';
import 'package:envanter/state/inventory_store.dart';
import 'package:envanter/sync/sharing_config.dart';
import 'package:envanter/sync/sharing_service.dart';
import 'package:envanter/ui/editor_page.dart';
import 'package:envanter/ui/search_page.dart';
import 'package:envanter/ui/settings_page.dart';
import 'package:envanter/ui/sharing/sharing_scope.dart';
import 'package:envanter/ui/visual_search_page.dart';
import 'package:envanter/ui/widgets/location_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('LinuxDesktop dosya ve yedek işleri', () {
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('envanter_linux_test_');
    });

    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('importImage büyük ve saydam PNG fotoğrafı küçültüp beyaz zeminli JPEG yazar', () async {
      // 2400x1200 saydam PNG oluştur.
      final srcImg = img.Image(width: 2400, height: 1200, numChannels: 4);
      img.fill(srcImg, color: img.ColorRgba8(0, 0, 0, 0));
      img.fillRect(srcImg, x1: 100, y1: 100, x2: 400, y2: 400, color: img.ColorRgba8(200, 80, 40, 255));
      final srcFile = File(p.join(tmp.path, 'buyuk.png'))..writeAsBytesSync(img.encodePng(srcImg));
      final outPath = p.join(tmp.path, 'out', 'kucuk.jpg');

      final ok = await LinuxDesktop.importImage(srcFile.path, outPath, max: 1200, quality: 85);
      expect(ok, isTrue);
      expect(File(outPath).existsSync(), isTrue);
      expect(File('$outPath.part').existsSync(), isFalse);

      final decoded = img.decodeImage(File(outPath).readAsBytesSync())!;
      expect(decoded.width, 1200);
      expect(decoded.height, 600);
      // Saydam köşe siyah değil beyaz düzleştirilmiş olmalı.
      final corner = decoded.getPixel(0, 0);
      expect(corner.r.toInt(), greaterThan(240));
      expect(corner.g.toInt(), greaterThan(240));
      expect(corner.b.toInt(), greaterThan(240));
    });

    test('importImage bozuk dosyada false döner ve .part bırakmaz', () async {
      final bad = File(p.join(tmp.path, 'bozuk.jpg'))..writeAsStringSync('not an image');
      final outPath = p.join(tmp.path, 'out.jpg');

      expect(await LinuxDesktop.importImage(bad.path, outPath), isFalse);
      expect(File(outPath).existsSync(), isFalse);
      expect(File('$outPath.part').existsSync(), isFalse);
    });

    test('writeBackup aynı envanterin en yeni N yedeğini tutar, öteki envantere dokunmaz', () async {
      final backupDir = Directory(p.join(tmp.path, 'yedekler'))..createSync();
      final src = File(p.join(tmp.path, 'kaynak.zip'))..writeAsStringSync('zip-data');

      // Başka bir envanterin eski yedekleri (dokunulmamalı).
      File(p.join(backupDir.path, 'envanter-atolye-abcdef-2026-01-01-1000.zip')).writeAsStringSync('a');
      File(p.join(backupDir.path, 'not-a-backup.zip')).writeAsStringSync('b');

      for (final stamp in [
        '2026-11-01-1000',
        '2026-11-02-1000',
        '2026-11-03-1000',
        '2026-11-04-1000',
        '2026-11-05-1000',
      ]) {
        final ok = await LinuxDesktop.writeBackup(backupDir.path, src.path, 'envanter-$stamp.zip', 3);
        expect(ok, isTrue);
      }

      final names = backupDir.listSync().map((e) => p.basename(e.path)).toSet();
      expect(names, {
        'envanter-atolye-abcdef-2026-01-01-1000.zip',
        'not-a-backup.zip',
        'envanter-2026-11-03-1000.zip',
        'envanter-2026-11-04-1000.zip',
        'envanter-2026-11-05-1000.zip',
      });
    });

    test('copyDocuments boyut sınırını denetler ve dosyaları kopyalar', () async {
      final filesDir = p.join(tmp.path, 'files');
      final small = File(p.join(tmp.path, 'fatura.pdf'))..writeAsBytesSync(List.filled(64, 1));
      final big = File(p.join(tmp.path, 'video.mp4'))..writeAsBytesSync(List.filled(500, 2));

      final picked = await LinuxDesktop.copyDocuments([small.path, big.path], filesDir, max: 200);
      expect(picked.length, 2);

      expect(picked[0].name, 'fatura.pdf');
      expect(picked[0].tooLarge, isFalse);
      expect(picked[0].file, isNotNull);
      expect(picked[0].file!.endsWith('.pdf'), isTrue);
      expect(picked[0].mime, 'application/pdf');
      expect(picked[0].size, 64);
      expect(File(p.join(filesDir, picked[0].file!)).existsSync(), isTrue);

      expect(picked[1].name, 'video.mp4');
      expect(picked[1].tooLarge, isTrue);
      expect(picked[1].file, isNull);
    });

    test('DesktopInstaller kurulum ve kaldırma yapar, kullanıcı verisine dokunmaz', () async {
      final home = Directory(p.join(tmp.path, 'home'))..createSync();
      final dataHome = p.join(home.path, '.local', 'share');
      final env = {'HOME': home.path, 'XDG_DATA_HOME': dataHome};

      // Kullanıcının mevcut envanter verisi.
      final userDb = File(p.join(dataHome, DesktopInstaller.appId, 'inventories.json'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('{"entries":[]}');

      // Sahte AppImage ve AppDir simgesi.
      final fakeAppImage = File(p.join(tmp.path, 'Envanter-1.3.2-x86_64.AppImage'))
        ..writeAsStringSync('#!/bin/sh\necho ok\n');
      final fakeAppDir = Directory(p.join(tmp.path, 'AppDir'))..createSync();
      File(p.join(fakeAppDir.path, '${DesktopInstaller.appId}.png')).writeAsBytesSync([1, 2, 3, 4]);

      expect(DesktopInstaller.isInstalled(env: env), isFalse);

      final installed = await DesktopInstaller.install(
        sourceAppImage: fakeAppImage.path,
        sourceAppDir: fakeAppDir.path,
        env: env,
        refreshDesktopCache: false,
      );
      expect(installed, isTrue);
      expect(DesktopInstaller.isInstalled(env: env), isTrue);

      final desktopContent = File(DesktopInstaller.desktopFilePath(env: env)).readAsStringSync();
      expect(desktopContent, contains('Name=Envanter'));
      expect(desktopContent, contains('GenericName[tr]=Görsel Envanter'));
      expect(desktopContent, contains('StartupWMClass=com.envanter.envanter'));
      expect(desktopContent, contains(DesktopInstaller.installedBinaryPath(env: env)));
      expect(File(DesktopInstaller.iconPath(512, env: env)).existsSync(), isTrue);

      final removed = await DesktopInstaller.uninstall(env: env, refreshDesktopCache: false);
      expect(removed, isTrue);
      expect(DesktopInstaller.isInstalled(env: env), isFalse);
      expect(File(DesktopInstaller.desktopFilePath(env: env)).existsSync(), isFalse);
      expect(File(DesktopInstaller.iconPath(512, env: env)).existsSync(), isFalse);
      // Kaldırma kullanıcının envanter verilerine dokunmamalı.
      expect(userDb.existsSync(), isTrue);
    });

    test('DesktopInstaller.desktopEntry özel karakterleri ve boşlukları kaçışlar', () {
      const special = r'/opt/my apps/100% $app`test"/Envanter.AppImage';
      final entry = DesktopInstaller.desktopEntry(special);
      expect(entry, contains(r'Exec="/opt/my apps/100%% \$app\`test\"/Envanter.AppImage" %U'));
      expect(entry, contains(r'TryExec=/opt/my\ apps/100%\ $app`test"/Envanter.AppImage'));
    });
  });

  group('Linux masaüstü arayüz ve paylaşım uyarlamaları', () {
    late Directory docs;
    late InventoryStore store;
    late SharingService sharing;
    final linux = TargetPlatformVariant.only(TargetPlatform.linux);

    setUp(() async {
      docs = Directory.systemTemp.createTempSync('envanter_linux_ui_');
      AppPaths.useDirectory(docs.path);
      await AppDatabase.instance.openForTest(inMemory: true);
      store = InventoryStore();
      await store.init();
      sharing = SharingService(
        target: store,
        configStore: MemorySharingConfigStore(),
        displayName: () => 'Test',
      );
      await sharing.load();
    });

    tearDown(() async {
      await sharing.shutdown();
      sharing.dispose();
      store.dispose();
      await AppDatabase.instance.close();
      if (docs.existsSync()) docs.deleteSync(recursive: true);
    });

    Widget themed(Widget home) => InventoryScope(
          store: store,
          child: SharingScope(
            service: sharing,
            child: MaterialApp(theme: buildTheme(Brightness.light), home: home),
          ),
        );

    testWidgets('ana ekranda canlı QR tarayıcı düğmesi gizlenir, arama ve yeni kayıt durur', variant: linux,
        (tester) async {
      tester.view.physicalSize = const Size(1160, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      expect(isLinuxDesktop, isTrue);
      expect(hasCameraScanner, isFalse);
      expect(hasGpsLocation, isFalse);

      await tester.pumpWidget(EnvanterApp(store: store, sharing: sharing));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.qr_code_scanner_rounded), findsNothing);
      expect(find.byIcon(Icons.search_rounded), findsOneWidget);
      expect(find.byTooltip(store.strings.newRecord), findsOneWidget);
    });

    testWidgets('ayarlarda ekran döndürme, otomatik konum ve tarih bildirimleri gizlenir', variant: linux,
        (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(themed(const SettingsPage()));
      await tester.pumpAndSettle();

      expect(find.text(store.strings.rotateTitle), findsNothing);

      await tester.tap(find.text(store.strings.settingsInventory));
      await tester.pumpAndSettle();
      expect(find.text(store.strings.autoLocationTitle), findsNothing);
      expect(find.text(store.strings.expiryWarnSetting), findsOneWidget);
      expect(find.text(store.strings.notifySetting), findsNothing);
    });

    testWidgets('düzenleyicide GPS ve barkod kamera düğmeleri gizlenir, elle giriş kalır', variant: linux,
        (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final folder = store.draft(parentId: Roots.home, kind: NodeKind.container);
      await tester.pumpWidget(themed(NodeEditorPage(node: folder, isNew: true)));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.my_location_rounded), findsNothing);
      expect(find.byIcon(Icons.photo_camera_outlined), findsNothing);
    });

    testWidgets('konum penceresinde GPS düğmesi gizlenir, elle koordinat alanları kalır', variant: linux,
        (tester) async {
      final folder = store.draft(parentId: Roots.home, kind: NodeKind.container);
      await tester.pumpWidget(themed(Scaffold(body: LocationSheet(node: folder))));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.my_location_rounded), findsNothing);
      expect(find.text(store.strings.latitude), findsOneWidget);
      expect(find.text(store.strings.longitude), findsOneWidget);
    });

    testWidgets('görüntüyle aramada yalnızca galeriden/dosyadan seç düğmesi gösterilir', variant: linux,
        (tester) async {
      final item = store.draft(parentId: Roots.home, kind: NodeKind.item).copyWith(
            name: 'Deneme',
            imagePath: 'images/a.jpg',
          );
      File(p.join(docs.path, 'images', 'a.jpg'))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3]);
      await tester.runAsync(() => store.commit(item));

      await tester.pumpWidget(themed(const VisualSearchPage()));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.photo_camera_rounded), findsNothing);
      expect(find.text(store.strings.visualSearchFromGallery), findsOneWidget);
    });

    testWidgets('arama sayfasında QR kısayolu gizlenir, görüntüyle arama kalır', variant: linux, (tester) async {
      await tester.pumpWidget(themed(const SearchPage()));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.qr_code_scanner_rounded), findsNothing);
      expect(find.byIcon(Icons.image_search_rounded), findsOneWidget);
    });

    testWidgets('ExportShare.file Linuxta yerel saveFile kanalını kullanıp geçici dosyayı temizler', variant: linux,
        (tester) async {
      final src = File(p.join(docs.path, 'rapor.pdf'))..writeAsStringSync('pdf-bytes');
      final dst = p.join(docs.path, 'kaydedilen.pdf');
      final keepSrc = File(p.join(docs.path, 'kalici.pdf'))..writeAsStringSync('keep-bytes');
      final keepDst = p.join(docs.path, 'kalici_out.pdf');
      final badSrc = File(p.join(docs.path, 'hatali.pdf'))..writeAsStringSync('err-bytes');
      final dirAsTarget = Directory(p.join(docs.path, 'hedef_klasor'))..createSync();

      String? nextDest;
      const channel = MethodChannel('envanter/platform');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'saveFile' ? nextDest : null,
      );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null),
      );

      // Başarılı kaydetme + deleteTemp: geçici dosya silinir.
      nextDest = dst;
      final saved = await tester.runAsync(
        () => ExportShare.file(null, file: src, mimeType: 'application/pdf', suggestedName: 'rapor.pdf', deleteTemp: true),
      );
      expect(saved, isTrue);
      expect(File(dst).readAsStringSync(), 'pdf-bytes');
      expect(src.existsSync(), isFalse);

      // deleteTemp: false iken özgün ek dosyası silinmez.
      nextDest = keepDst;
      final kept = await tester.runAsync(
        () => ExportShare.file(null, file: keepSrc, mimeType: 'application/pdf', suggestedName: 'kalici.pdf'),
      );
      expect(kept, isTrue);
      expect(keepSrc.existsSync(), isTrue);

      // Yazma hatası (klasör üstüne yazma): yakalanır, false döner, geçici dosya temizlenir.
      nextDest = dirAsTarget.path;
      final failed = await tester.runAsync(
        () => ExportShare.file(null, file: badSrc, mimeType: 'application/pdf', deleteTemp: true),
      );
      expect(failed, isFalse);
      expect(badSrc.existsSync(), isFalse);
      expect(PlatformBridge.saveFile, isNotNull);
    });

    testWidgets('AttachmentService Linuxta özgün fotoğraf ve videoları taşımaz ve silmez', variant: linux,
        (tester) async {
      final userDir = Directory(p.join(docs.path, 'kullanici'))..createSync();
      // 1. Özgün PNG fotoğraf
      final pngImg = img.Image(width: 600, height: 400);
      img.fill(pngImg, color: img.ColorRgb8(180, 90, 40));
      final origPhoto = File(p.join(userDir.path, 'tatil.png'))..writeAsBytesSync(img.encodePng(pngImg));
      // 2. Özgün video
      final origVideo = File(p.join(userDir.path, 'klip.mp4'))..writeAsBytesSync([0, 1, 2, 3, 4, 5]);
      // 3. Sınırı aşan (500 MB + 1 B) seyrek dosya — asla silinmemeli
      final hugeVideo = File(p.join(userDir.path, 'buyuk.mp4'));
      final raf = hugeVideo.openSync(mode: FileMode.write);
      try {
        raf.truncateSync(Attachment.maxBytes + 1);
      } finally {
        raf.closeSync();
      }

      final pick = await tester.runAsync(
        () => AttachmentService.adoptPicked(
          [XFile(origPhoto.path), XFile(origVideo.path), XFile(hugeVideo.path)],
          photo: 'Fotoğraf',
          video: 'Video',
        ),
      );

      expect(pick!.added.length, 2);
      expect(pick.tooLarge, ['Video']);
      expect(pick.failed, 0);
      // Üç özgün kullanıcı dosyası da yerinde ve sağlam olmalı.
      expect(origPhoto.existsSync(), isTrue);
      expect(origVideo.existsSync(), isTrue);
      expect(hugeVideo.existsSync(), isTrue);
      // Envanterin files/ klasöründe kopyalar oluşmuş olmalı.
      expect(AppPaths.imageFile(pick.added[0].file), isNotNull);
      expect(pick.added[0].mime, 'image/jpeg');
      expect(AppPaths.imageFile(pick.added[1].file), isNotNull);
      expect(AppPaths.imageFile(pick.added[1].file)!.readAsBytesSync(), [0, 1, 2, 3, 4, 5]);
    });
  });
}
