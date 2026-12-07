import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Ortak kullanım açık bir cihazın yerel ağa duyurusu.
class Announcement {
  const Announcement({
    required this.deviceId,
    required this.deviceName,
    required this.inventoryId,
    required this.inventoryName,
    required this.joinable,
    required this.httpPort,
    this.stamp = '',
    this.dataVersion = 0,
  });

  final String deviceId;
  final String deviceName;

  /// Ortak envanterin kimliği; üyeler aynı kimliği duyurur.
  final String inventoryId;
  final String inventoryName;

  /// Envanterin sahibi mi, yani katılma isteği kabul ediyor mu.
  final bool joinable;
  final int httpPort;

  /// Cihazın envanter durumunun özeti (bkz. SyncTarget.stateStamp). Boşsa
  /// bilinmiyor demektir ve eşitleme atlanmaz.
  final String stamp;

  /// Cihazın eşitlediği verinin biçimi (wire.dart'taki kDataVersion); eski
  /// uygulama göndermez, 0 sayılır. Farklıysa eşitlenmez.
  final int dataVersion;

  Map<String, Object?> toJson() => {
        'app': 'envanter',
        'v': 1,
        'deviceId': deviceId,
        'deviceName': deviceName,
        'inventoryId': inventoryId,
        'inventoryName': inventoryName,
        'joinable': joinable,
        'port': httpPort,
        'stamp': stamp,
        'd': dataVersion,
      };

  static Announcement? fromJson(Object? json) {
    if (json is! Map || json['app'] != 'envanter') return null;
    final deviceId = json['deviceId'];
    final inventoryId = json['inventoryId'];
    final port = json['port'];
    if (deviceId is! String || deviceId.isEmpty) return null;
    if (inventoryId is! String || inventoryId.isEmpty) return null;
    if (port is! int || port <= 0 || port > 65535) return null;
    String text(Object? v) => v is String ? v : '';
    return Announcement(
      deviceId: deviceId,
      deviceName: text(json['deviceName']),
      inventoryId: inventoryId,
      inventoryName: text(json['inventoryName']),
      joinable: json['joinable'] == true,
      httpPort: port,
      stamp: text(json['stamp']),
      dataVersion: json['d'] is int ? json['d'] as int : 0,
    );
  }
}

/// Ağda görülen bir cihaz. Adresi duyurunun içinden değil, paketin geldiği
/// yerden alınır.
class DiscoveredPeer {
  const DiscoveredPeer({
    required this.info,
    required this.address,
    required this.lastSeen,
    this.port = LanDiscovery.defaultPort,
  });

  final Announcement info;
  final InternetAddress address;

  /// Duyurunun geldiği UDP kapısı: doğrudan soru buraya gider (uygulamada hep [LanDiscovery.defaultPort],
  /// testlerde her cihaz ayrı kapıda).
  final int port;
  final DateTime lastSeen;

  Uri get baseUri => Uri(scheme: 'http', host: address.address, port: info.httpPort);
}

/// UDP yayınıyla bulma. Sunucu yok: her cihaz kendini duyurur, herkes dinler.
///
/// Ağ sürekli taranmaz: cihaz kendini seyrek duyurur (üyeler birbirini
/// bulsun diye). Kullanıcı "ağı tara" deyince ya da uygulama açılınca bir
/// soru ([probe]) yayınlanır; onu duyan her cihaz hemen kendini duyurur.
///
/// Varsayılan hedefler 255.255.255.255 ve her IPv4 arayüzünün /24 yayın
/// adresi (x.y.z.255): Dart ağ maskesini vermiyor, evlerde neredeyse hep /24.
/// Konuk ağları gibi istemcileri birbirinden yalıtan ağlarda çalışmaz.
///
/// **Doğrudan soru** (`direct`): tek bir adrese gönderilir, cevabı da soranın adresine ve kapısına
/// doğrudan gelir, yayınla değil. Masaüstünde güvenlik duvarı dışarıdan gelen paketi çoğu kez keser:
/// telefonun yayınlarını hiç duymaz, ama kendi sorusunun cevabını alır (duvar, bilgisayarın başlattığı
/// alışverişin cevabını geçirir). Cihazları böyle kendisi yoklayan taraf [active].
class LanDiscovery {
  LanDiscovery({
    this.port = defaultPort,
    List<(InternetAddress, int)>? targets,
    this.interval = const Duration(seconds: 30),
    this.expiry = const Duration(seconds: 95),
    bool? active,
  })  : _fixedTargets = targets,
        active = active ?? (targets == null && (Platform.isLinux || Platform.isMacOS || Platform.isWindows));

  static const defaultPort = 47810;

  final int port;
  final List<(InternetAddress, int)>? _fixedTargets;
  final Duration interval;
  final Duration expiry;

  /// Cihazları kendisi yoklar (masaüstünde varsayılan): üyelerin hatırlanan adreslerine ([remembered])
  /// açılışta ve her turda doğrudan sorar, kullanıcı ağı tarayınca ([probe] `sweep`) ev ağındaki her
  /// adrese bir kez. Telefonda kapalı: yayınları duyar, ağı boşuna yoklamaz (ağ yalnızca istenince
  /// taranır).
  final bool active;

  /// Üyelerin, onlarla en son eşitlenilen adresleri ve UDP kapıları (bkz. `SharingConfig.addresses`).
  /// Her turdaki doğrudan soru yalnızca bunlara gider: taramada görülüp ortak kullanılmayan cihazlar
  /// (komşunun telefonu) yoklanmayı sürdürmesin, süresi dolunca düşsün.
  Set<(InternetAddress, int)> remembered = {};

  /// Doğrudan sorunun imzası (zaman, imza): ortak envanterin anahtarıyla. Bulma imzasız (duyuruyu herkes
  /// okur); ama "bu üye bize ulaşıyor" sonucu ([onDirectProbe]) yalnızca imzası tutan soruya dayanmalı,
  /// yoksa ağdaki biri bir üyenin kimliğini yazarak telefonun o üyeye istek atmasını durdurabilirdi.
  ({int time, String sig})? Function()? probeProof;

  /// Bir cihaz bize doğrudan sordu: kimliği, sorudaki zaman ve imza (doğrulamak çağıranın işi).
  void Function(String deviceId, Object? time, Object? sig)? onDirectProbe;

  /// Doğrudan soruya kaynak başına en sık bu arayla cevap verilir: küçük, sahte kaynaklı paketlerle başka
  /// bir cihaza duyuru yağdırılmasın.
  static const _directGap = Duration(milliseconds: 500);
  final Map<String, DateTime> _lastDirect = {};

  RawDatagramSocket? _socket;
  Timer? _timer;
  Announcement Function()? _current;
  final Map<String, DiscoveredPeer> _peers = {};
  final _controller = StreamController<List<DiscoveredPeer>>.broadcast();

  /// Görülen cihazlar her değiştiğinde (biri gelince ya da düşünce).
  Stream<List<DiscoveredPeer>> get changes => _controller.stream;
  List<DiscoveredPeer> get peers => List.unmodifiable(_peers.values);
  bool get running => _socket != null;

  Future<void> start(Announcement Function() current) async {
    if (_socket != null) return;
    _current = current;
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, port, reuseAddress: true);
    socket.broadcastEnabled = true;
    socket.listen((event) {
      if (event == RawSocketEvent.read) _receive(socket);
    });
    _socket = socket;
    _timer = Timer.periodic(interval, (_) => _tick());
    unawaited(_announce());
    if (active) unawaited(_askKnown());
  }

  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    _socket?.close();
    _socket = null;
    if (_peers.isNotEmpty) {
      _peers.clear();
      _controller.add(peers);
    }
  }

  Future<void> dispose() async {
    await stop();
    await _controller.close();
  }

  /// Duyuruyu hemen gönder (ör. ad değişince beklemeden).
  Future<void> announceNow() => _announce();

  /// "Ağda kim var?" sorusu: duyan cihazlar hemen kendini duyurur. Cihazları kendisi yoklayan taraf
  /// ([active]) bildiklerine doğrudan da sorar; [sweep] ile (kullanıcı ağı tarayınca) ev ağındaki her
  /// adrese.
  Future<void> probe({bool sweep = false}) async {
    final mine = _current?.call();
    if (_socket == null || mine == null) return;
    await _send(utf8.encode(jsonEncode({'app': 'envanter', 'v': 1, 'probe': true, 'deviceId': mine.deviceId})));
    await _announce();
    if (active) await _ask([...remembered, if (sweep) ...await _neighbours()]);
  }

  DateTime _lastProbeAnswer = DateTime.fromMillisecondsSinceEpoch(0);

  void _receive(RawDatagramSocket socket) {
    Datagram? d;
    while ((d = socket.receive()) != null) {
      final datagram = d!;
      final Object? json;
      try {
        json = jsonDecode(utf8.decode(datagram.data));
      } on Object {
        continue; // başka bir uygulamanın paketi
      }
      final mine = _current?.call();
      if (json is Map && json['app'] == 'envanter' && json['probe'] == true) {
        if (json['deviceId'] == mine?.deviceId) continue;
        if (json['direct'] == true) {
          // Doğrudan soruya soranın adresine ve kapısına cevap: güvenlik duvarlı masaüstü yayını duymaz,
          // kendi sorusunun cevabını alır. Yayın yapılmaz: soran her turda sorar, herkes duymasın.
          final now = DateTime.now();
          final from = '${datagram.address.address}:${datagram.port}';
          final last = _lastDirect[from];
          if (last != null && now.difference(last) < _directGap) continue;
          if (_lastDirect.length > 256) _lastDirect.clear();
          _lastDirect[from] = now;
          if (mine != null) _reply(socket, mine, datagram);
          if (json['deviceId'] case final String id when id.isNotEmpty) {
            onDirectProbe?.call(id, json['t'], json['s']);
          }
          continue;
        }
        // Birisi ağı tarıyor: hemen duyur (sık sorulara saniyede bir yanıt).
        final now = DateTime.now();
        if (now.difference(_lastProbeAnswer).inMilliseconds > 800) {
          _lastProbeAnswer = now;
          unawaited(_announce());
        }
        continue;
      }
      final info = Announcement.fromJson(json);
      if (info == null || info.deviceId == mine?.deviceId) continue;
      final isNew = !_peers.containsKey(info.deviceId);
      final previous = _peers[info.deviceId];
      _peers[info.deviceId] = DiscoveredPeer(
        info: info,
        address: datagram.address,
        port: datagram.port,
        lastSeen: DateTime.now(),
      );
      final changed = isNew ||
          previous!.info.inventoryName != info.inventoryName ||
          previous.info.inventoryId != info.inventoryId ||
          previous.info.joinable != info.joinable ||
          previous.info.deviceName != info.deviceName ||
          previous.info.httpPort != info.httpPort ||
          previous.address != datagram.address ||
          previous.port != datagram.port;
      if (changed) _controller.add(peers);
    }
  }

  void _tick() {
    final cutoff = DateTime.now().subtract(expiry);
    final before = _peers.length;
    _peers.removeWhere((_, p) => p.lastSeen.isBefore(cutoff));
    if (_peers.length != before) _controller.add(peers);
    unawaited(_announce());
    // Yayını duymayan taraf bildiklerini her turda yoklar: yoksa görünüp düşerler.
    if (active) unawaited(_askKnown());
  }

  Future<void> _announce() async {
    final current = _current;
    if (_socket == null || current == null) return;
    await _send(utf8.encode(jsonEncode(current().toJson())));
  }

  Future<void> _send(List<int> data) async {
    final socket = _socket;
    if (socket == null) return;
    for (final (address, port) in await _targets()) {
      try {
        socket.send(data, address, port);
      } on SocketException {
        // Arayüz o an kullanılamıyor (ör. Wi-Fi yeni koptu): sonraki turda.
      }
    }
  }

  void _reply(RawDatagramSocket socket, Announcement mine, Datagram to) {
    try {
      socket.send(utf8.encode(jsonEncode(mine.toJson())), to.address, to.port);
    } on SocketException {
      // Soran o an ulaşılamıyor: bir sonraki sorusunda.
    }
  }

  /// Doğrudan soru: yalnızca verilen adreslere, yayınla değil.
  Future<void> _ask(Iterable<(InternetAddress, int)> targets) async {
    final socket = _socket;
    final mine = _current?.call();
    if (socket == null || mine == null) return;
    final proof = probeProof?.call();
    final data = utf8.encode(jsonEncode({
      'app': 'envanter',
      'v': 1,
      'probe': true,
      'direct': true,
      'deviceId': mine.deviceId,
      if (proof != null) 't': proof.time,
      if (proof != null) 's': proof.sig,
    }));
    final sent = <String>{};
    for (final (address, port) in targets) {
      if (!sent.add('${address.address}:$port')) continue;
      try {
        socket.send(data, address, port);
      } on SocketException {
        // Bu adrese o an gönderilemiyor: sonraki turda.
      }
      // Ev ağını tararken 254 paket peş peşe gitmesin: adres çözme kuyruğu taşmasın.
      if (sent.length % 32 == 0) await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Future<void> _askKnown() => _ask(remembered);

  /// Ev ağındaki adresler (kullanıcı ağı tarayınca): her özel IPv4 arayüzünün /24'ünde kendisi
  /// dışındaki 254 adres. Sanal arayüzler (Docker, sanal makine, VPN) atlanır: VPN'le bağlı bir iş
  /// ağını yoklamak hem gereksiz hem şüpheli görünür. Testlerde sabit hedefler.
  Future<List<(InternetAddress, int)>> _neighbours() async {
    final fixed = _fixedTargets;
    if (fixed != null) return fixed;
    final out = <(InternetAddress, int)>[];
    try {
      for (final iface in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        if (_virtualPrefixes.any(iface.name.startsWith)) continue;
        for (final addr in iface.addresses) {
          final parts = [for (final s in addr.address.split('.')) int.tryParse(s)];
          if (parts.length != 4 || parts.contains(null)) continue;
          final p = parts.cast<int>();
          final private =
              p[0] == 10 || (p[0] == 172 && p[1] >= 16 && p[1] < 32) || (p[0] == 192 && p[1] == 168);
          if (!private) continue;
          for (var host = 1; host < 255; host++) {
            if (host != p[3]) out.add((InternetAddress('${p[0]}.${p[1]}.${p[2]}.$host'), port));
          }
        }
      }
    } on SocketException {
      // Arayüzler okunamadı: yalnızca bilinenlere sorulur.
    }
    return out;
  }

  static const _virtualPrefixes = [
    'docker', 'br-', 'veth', 'virbr', 'vmnet', 'vboxnet', 'tun', 'tap', 'wg', 'tailscale', 'zt',
    'lxc', 'lxd', 'incus', 'cni', 'flannel', 'podman', 'waydroid', 'utun', 'ppp', 'ipsec', 'nordlynx',
    'mullvad', 'proton',
  ];

  Future<List<(InternetAddress, int)>> _targets() async {
    final fixed = _fixedTargets;
    if (fixed != null) return fixed;
    final targets = <(InternetAddress, int)>[(InternetAddress('255.255.255.255'), port)];
    try {
      final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (addr.isLoopback) continue;
          final parts = addr.address.split('.');
          if (parts.length != 4) continue;
          targets.add((InternetAddress('${parts[0]}.${parts[1]}.${parts[2]}.255'), port));
        }
      }
    } on SocketException {
      // Arayüz listesi alınamazsa genel yayın adresi yeter.
    }
    return targets;
  }
}
