import 'dart:io';

import 'package:flutter/foundation.dart';

/// Arayüz uyarlamaları için platform ayrımı.
///
/// Widget testleri Linux makinede çalışsa da `defaultTargetPlatform` varsayılan
/// olarak Android'dir; bu yüzden arayüzde `Platform.isLinux` yerine
/// [isLinuxDesktop] kullanılır (Android testleri bozulmaz, Linux düzeni ayrıca
/// `debugDefaultTargetPlatformOverride = TargetPlatform.linux` ile sınanır).
bool get isLinuxDesktop => !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

/// Çalışma anı altyapısı (veritabanı sürücüsü, veri klasörü, ekran yönü) için
/// gerçek işletim sistemi.
bool get isDesktopOS => !kIsWeb && (Platform.isLinux || Platform.isMacOS || Platform.isWindows);

/// Canlı kamera akışı (QR / barkod tarama, kamerayla çekim) var mı.
bool get hasCameraScanner => !isLinuxDesktop;

/// Cihazda GPS konum hizmeti var mı.
bool get hasGpsLocation => !isLinuxDesktop;
