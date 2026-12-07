import 'dart:io';

import 'package:envanter/core/app_paths.dart';
import 'package:envanter/core/strings.dart';
import 'package:envanter/core/theme.dart';
import 'package:envanter/core/time_span.dart';
import 'package:envanter/data/database.dart';
import 'package:envanter/data/node.dart';
import 'package:envanter/services/date_alerts.dart';
import 'package:envanter/services/date_notifier.dart';
import 'package:envanter/state/inventory_store.dart';
import 'package:envanter/sync/wire.dart';
import 'package:envanter/ui/dates_page.dart';
import 'package:envanter/ui/lending_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    AppPaths.useDirectory(Directory.systemTemp.createTempSync('envanter_lending_test').path);
  });

  tearDown(() async {
    await AppDatabase.instance.close();
  });

  group('Emanet & Ödünç Veri Modeli', () {
    test('Node emanet alanları ve gecikme kontrolü', () {
      final now = DateTime.now();
      final item = Node(
        id: 'matkap',
        parentId: null,
        kind: NodeKind.item,
        name: 'Darbeli Matkap',
        color: 0,
        sortIndex: 0,
        createdAt: now,
        updatedAt: now,
        borrowedTo: 'Ahmet Yılmaz',
        borrowedAt: now.subtract(const Duration(days: 10)),
        returnDueAt: now.subtract(const Duration(days: 2)), // Gecikmiş
      );

      expect(item.isBorrowed, isTrue);
      expect(item.isBorrowOverdue, isTrue);
      expect(item.borrowedTo, 'Ahmet Yılmaz');

      // Vadesi gelmemiş
      final futureItem = item.copyWith(
        returnDueAt: now.add(const Duration(days: 5)),
      );
      expect(futureItem.isBorrowed, isTrue);
      expect(futureItem.isBorrowOverdue, isFalse);

      // İade edildiğinde alanların temizlenmesi
      final returnedItem = futureItem.copyWith(clearBorrow: true);
      expect(returnedItem.isBorrowed, isFalse);
      expect(returnedItem.borrowedTo, isNull);
      expect(returnedItem.borrowedAt, isNull);
      expect(returnedItem.returnDueAt, isNull);
    });

    test('Node cleanBorrower boşlukları ve gereksiz karakterleri temizler', () {
      expect(Node.cleanBorrower('  Mehmet Demir  '), 'Mehmet Demir');
      expect(Node.cleanBorrower('   '), isNull);
      expect(Node.cleanBorrower(null), isNull);
    });

    test('Veritabanı saklama ve okuma (şema 21)', () async {
      await AppDatabase.instance.openForTest(inMemory: true);
      final db = AppDatabase.instance.db;

      final now = DateTime(2026, 10, 15, 10, 0);
      final returnDate = DateTime(2026, 10, 25);
      final node = Node(
        id: 'testere',
        parentId: null,
        kind: NodeKind.item,
        name: 'Daire Testere',
        color: 0,
        sortIndex: 0,
        createdAt: now,
        updatedAt: now,
        borrowedTo: 'Canan',
        borrowedAt: now,
        returnDueAt: returnDate,
      );

      await db.insert('nodes', node.toMap());

      final rows = await db.query('nodes', where: 'id = ?', whereArgs: ['testere']);
      expect(rows, hasLength(1));
      final loaded = Node.fromMap(rows.first);

      expect(loaded.id, 'testere');
      expect(loaded.borrowedTo, 'Canan');
      expect(loaded.borrowedAt, now);
      expect(loaded.returnDueAt, returnDate);
      expect(loaded.isBorrowed, isTrue);
    });

    test('Eşitleme alanı ve wire sanitization (v23)', () {
      final now = DateTime(2026, 10, 17, 12, 0);
      final node = Node(
        id: 'lazer',
        parentId: null,
        kind: NodeKind.item,
        name: 'Lazer Metre',
        color: 0,
        sortIndex: 0,
        createdAt: now,
        updatedAt: now,
        borrowedTo: '  Ali Veli  ',
        borrowedAt: now,
        returnDueAt: now.add(const Duration(days: 7)),
      );
      final raw = node.toMap();

      final clean = sanitizeNode(raw);
      expect(clean, isNotNull);
      expect(clean?.borrowedTo, 'Ali Veli');
      expect(clean?.borrowedAt, isNotNull);
      expect(clean?.returnDueAt, isNotNull);
      // Emanet alanları 23'ten beri var; sonraki sürümler (24: fiyat, seri no) de taşır.
      expect(kDataVersion, greaterThanOrEqualTo(23));
    });

    test('iade günü bildirimi: o gün bir kez; geçmiş an ve geri alınan planlanmaz', () {
      final lent = Node(
        id: 'matkap',
        parentId: null,
        kind: NodeKind.item,
        name: 'Matkap',
        color: 0,
        sortIndex: 0,
        createdAt: DateTime(2026, 12, 1),
        updatedAt: DateTime(2026, 12, 1),
        borrowedTo: 'Ahmet',
        borrowedAt: DateTime(2026, 12, 1),
        returnDueAt: DateTime(2026, 12, 10),
      );
      TimeSpan warnOf(Node _) => const TimeSpan(7, SpanUnit.day);
      final plan = planDateAlerts(const [], loans: [lent], warnOf: warnOf, now: DateTime(2026, 12, 4));
      expect(plan.map((a) => a.day), [DateTime(2026, 12, 10)], reason: 'önceden uyarı yok, yalnızca iade günü');
      expect(plan.single.items.single.$2, DateAlertKind.returnDue);
      expect(planDateAlerts(const [], loans: [lent], warnOf: warnOf, now: DateTime(2026, 12, 10, 10)), isEmpty,
          reason: 'saat dokuzu geçti; gecikince her gün yinelenmez');
      expect(planDateAlerts(const [], loans: [lent.copyWith(clearBorrow: true)], warnOf: warnOf, now: DateTime(2026, 12, 4)),
          isEmpty);
    });

    test('mağazanın planı: iade günü olan emanetler, kimde olduğuyla', () async {
      await AppDatabase.instance.openForTest(inMemory: true);
      final store = InventoryStore();
      await store.init();
      await store.updateSettings(store.settings.copyWith(language: AppLanguage.turkish));
      final now = DateTime.now();
      DateTime inDays(int n) => DateTime(now.year, now.month, now.day + n);
      Node lent(String name, String to, DateTime? due) =>
          store.draft(parentId: Roots.home, kind: NodeKind.item).copyWith(
                name: name,
                borrowedTo: to,
                borrowedAt: now,
                returnDueAt: due,
              );
      final later = lent('Matkap', 'Ahmet', inDays(5));
      final sooner = lent('Merdiven', 'Ayşe', inDays(3));
      await store.commit(later);
      await store.commit(sooner);
      await store.commit(lent('Testere', 'Can', null));

      expect(store.returnDueItems.map((n) => n.name), ['Merdiven', 'Matkap'], reason: 'tarihsiz emanet yok, yakın önce');
      expect([for (final r in DateNotifier.snapshot(store, now: now)) (r.name, r.line)], [
        ('Merdiven', "Bugün iade günü · Ayşe'de"),
        ('Matkap', "Bugün iade günü · Ahmet'te"),
      ]);

      // Geri alınan emanet plandan düşer.
      await store.commit(store.byId(sooner.id)!.copyWith(clearBorrow: true));
      expect([for (final r in DateNotifier.snapshot(store, now: now)) r.name], ['Matkap']);
    });
  });

  group('LendingPage ve UI Entegrasyonu', () {
    testWidgets('LendingPage aktif ve gecikmiş ödünçleri gösterir, iade alınabilir', (tester) async {
      late InventoryStore store;
      await tester.runAsync(() async {
        await AppDatabase.instance.openForTest(inMemory: true);
        store = InventoryStore();
        await store.init();
        await store.updateSettings(store.settings.copyWith(language: AppLanguage.turkish));

        final now = DateTime.now();
        final overdueItem = Node(
          id: 'item-1',
          parentId: null,
          kind: NodeKind.item,
          name: 'Hilti Kırıcı',
          color: 0,
          sortIndex: 0,
          createdAt: now,
          updatedAt: now,
          borrowedTo: 'Murat',
          borrowedAt: now.subtract(const Duration(days: 15)),
          returnDueAt: now.subtract(const Duration(days: 3)),
        );
        final activeItem = Node(
          id: 'item-2',
          parentId: null,
          kind: NodeKind.item,
          name: 'Kaynak Makinesi',
          color: 0,
          sortIndex: 1,
          createdAt: now,
          updatedAt: now,
          borrowedTo: 'Hasan',
          borrowedAt: now.subtract(const Duration(days: 2)),
          returnDueAt: now.add(const Duration(days: 5)),
        );

        await store.commit(overdueItem);
        await store.commit(activeItem);
      });

      expect(store.borrowedItems, hasLength(2));
      expect(store.overdueBorrowedItems, hasLength(1));
      expect(store.hasOverdueBorrow, isTrue);
      expect(store.knownBorrowers, containsAll(['Murat', 'Hasan']));

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.light),
          home: InventoryScope(
            store: store,
            child: const LendingPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Başlık ve öğelerin listede olduğunu doğrula
      expect(find.text(store.strings.borrowedPageTitle), findsOneWidget);
      expect(find.text('Hilti Kırıcı'), findsOneWidget);
      expect(find.text('Kaynak Makinesi'), findsOneWidget);
      expect(find.textContaining('Murat'), findsWidgets);
      expect(find.textContaining('Hasan'), findsWidgets);

      // İade et butonu ile birini iade al
      final returnButtons = find.byTooltip(store.strings.markReturned);
      expect(returnButtons, findsNWidgets(2));
      await tester.runAsync(() async {
        await tester.tap(returnButtons.first);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();

      expect(store.borrowedItems, hasLength(1));
    });

    testWidgets('Tarihi yaklaşanlar: iade günü olan emanet gecikmesiyle görünür, oradan geri alınır', (tester) async {
      late InventoryStore store;
      await tester.runAsync(() async {
        await AppDatabase.instance.openForTest(inMemory: true);
        store = InventoryStore();
        await store.init();
        await store.updateSettings(store.settings.copyWith(language: AppLanguage.turkish));
        final now = DateTime.now();
        await store.commit(store.draft(parentId: Roots.home, kind: NodeKind.item).copyWith(
              name: 'Hilti Kırıcı',
              borrowedTo: 'Murat',
              borrowedAt: now.subtract(const Duration(days: 15)),
              returnDueAt: DateTime(now.year, now.month, now.day - 3),
            ));
        await store.commit(store.draft(parentId: Roots.home, kind: NodeKind.item).copyWith(
              name: 'Kaynak Makinesi',
              borrowedTo: 'Hasan',
              borrowedAt: now,
            ));
      });

      // Bildirime dokununca bu sayfa açılır: emanetten başka tarihli bir şey olmasa da boş görünmemeli.
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.light),
          home: InventoryScope(store: store, child: const DatesPage()),
        ),
      );
      await tester.pumpAndSettle();
      final s = store.strings;
      expect(find.text(s.noDatesSoonHint), findsNothing);
      expect(find.text(s.upper(s.returnDueSection)), findsOneWidget);
      expect(find.text('Hilti Kırıcı'), findsOneWidget);
      expect(find.text("Murat'ta · iade 3 gün gecikti"), findsOneWidget);
      expect(find.text('Kaynak Makinesi'), findsNothing, reason: 'iade tarihi verilmemiş');

      await tester.runAsync(() async {
        await tester.tap(find.byTooltip(s.markReturned));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(store.borrowedItems.map((n) => n.name), ['Kaynak Makinesi']);
      expect(find.text(s.upper(s.returnDueSection)), findsNothing);
    });

    test('iade günü metinleri', () {
      const tr = TrStrings();
      const en = EnStrings();
      expect(tr.returnLate(2), 'iade 2 gün gecikti');
      expect(tr.notifyReturnDue('Murat'), "Bugün iade günü · Murat'ta");
      expect(en.returnLate(1), '1 day overdue');
      expect(en.notifyReturnDue('Murat'), 'Due back today · with Murat');
    });
  });
}
