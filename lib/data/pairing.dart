import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'board.dart';
import 'receiver.dart';
import 'store.dart';

final _id = RegExp(r'^[a-f0-9]{32}$');
final _card = RegExp(r'^[a-zA-Z0-9_-]{1,64}$');

void _check(bool valid) {
  if (!valid) throw const FormatException('Invalid pairing data.');
}

String _date(String value) {
  _check(dayKey(DateTime.parse(value)) == value);
  return value;
}

/// A camera app should never open a pairing code in a browser.
class PairCode {
  const PairCode(this.host, this.port, this.code, this.fingerprint);
  final String host, code, fingerprint;
  final int port;
  String get text => 'gog-pair:1:$host:$port:$code:$fingerprint';

  static bool validAddress(
    String host,
    int port, {
    bool allowLoopbackForTest = false,
  }) {
    final ip = InternetAddress.tryParse(host);
    return port >= 1024 &&
        port <= 65535 &&
        ip != null &&
        ip.type == InternetAddressType.IPv4 &&
        ip.rawAddress.join('.') == host &&
        (Receiver.privateAddress(ip) || allowLoopbackForTest && ip.isLoopback);
  }

  static PairCode? parse(String text, {bool allowLoopbackForTest = false}) {
    final parts = text.split(':');
    if (parts.length != 6) return null;
    final port = int.tryParse(parts[3]);
    if (port == null ||
        !validAddress(
          parts[2],
          port,
          allowLoopbackForTest: allowLoopbackForTest,
        ) ||
        !_id.hasMatch(parts[4]) ||
        !hashPattern.hasMatch(parts[5])) {
      return null;
    }
    final code = PairCode(parts[2], port, parts[4], parts[5]);
    return code.text == text ? code : null;
  }
}

class _JsonFile {
  _JsonFile(BoardStore store, String name)
    : file = File('${store.dir.path}/$name.json');
  final File file;
  static final _tails = <String, Future<void>>{};

  Future<T> serial<T>(Future<T> Function() work) async {
    final path = file.absolute.uri.normalizePath().toFilePath();
    final before = _tails[path];
    final done = Completer<void>();
    _tails[path] = done.future;
    try {
      await before;
      return await work();
    } finally {
      done.complete();
      if (identical(_tails[path], done.future)) _tails.remove(path);
    }
  }

  Future<T?> read<T>(T Function(dynamic) parse) async {
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    try {
      return parse(jsonDecode(utf8.decode(bytes)));
    } catch (_) {
      return null;
    }
  }

  Future<void> write(Object? value) async {
    if (value == null) {
      if (await file.exists()) await file.delete();
      return;
    }
    await file.parent.create(recursive: true);
    final part = File('${file.path}.part');
    try {
      await part.writeAsString(jsonEncode(value), flush: true);
      await part.rename(file.path);
    } on FileSystemException {
      if (await part.exists()) await part.delete();
      rethrow;
    }
  }
}

class TvIdentity {
  TvIdentity._(this._file, this.certificate, this.key, this._port) {
    _check(_port == 0 || _port >= 1024 && _port <= 65535);
    context();
    final body = certificate
        .split('-----BEGIN CERTIFICATE-----')[1]
        .split('-----END CERTIFICATE-----')
        .first;
    fingerprint = digest(base64Decode(body.replaceAll(RegExp(r'\s'), '')));
  }

  final _JsonFile _file;
  final String certificate, key;
  late final String fingerprint;
  int _port;
  int get port => _port;
  SecurityContext context() => SecurityContext()
    ..minimumTlsProtocolVersion = TlsProtocolVersion.tls1_3
    ..useCertificateChainBytes(utf8.encode(certificate))
    ..usePrivateKeyBytes(utf8.encode(key));

  static Future<TvIdentity> load(
    BoardStore store,
    Future<({String certificate, String key})> Function() make,
  ) {
    final file = _JsonFile(store, 'identity');
    return file.serial(() async {
      final old = await file.read(
        (v) => TvIdentity._(file, v['certificate'], v['key'], v['port']),
      );
      if (old != null) return old;
      final pem = await make();
      final identity = TvIdentity._(file, pem.certificate, pem.key, 0);
      // Revoke old keys before publishing a replacement certificate.
      await _JsonFile(store, 'phones').write(null);
      await identity._save(0);
      return identity;
    });
  }

  Future<void> _save(int port) async {
    await _file.write({'certificate': certificate, 'key': key, 'port': port});
    _port = port;
  }

  Future<void> savePort(int port) {
    _check(port >= 1024 && port <= 65535);
    return _file.serial(() => _save(port));
  }
}

String _name(String name) {
  final cleaned = name.replaceAll(RegExp(r'[\x00-\x1f\x7f-\x9f]'), '').trim();
  return cleaned.isEmpty
      ? 'Phone'
      : String.fromCharCodes(cleaned.runes.take(40)).trimRight();
}

class PairedPhone {
  const PairedPhone(this.id, this.hash, this.name, this.added);
  final String id, hash, name, added;
  Map<String, String> toJson() => {
    'id': id,
    'hash': hash,
    'name': name,
    'added': added,
  };
}

class PairedPhones {
  PairedPhones(BoardStore store) : _file = _JsonFile(store, 'phones');
  final _JsonFile _file;

  Future<List<PairedPhone>> _read() async =>
      await _file.read((v) {
        final list = (v as List).map((entry) {
          final p = PairedPhone(
            entry['id'],
            entry['hash'],
            entry['name'],
            _date(entry['added']),
          );
          _check(
            _id.hasMatch(p.id) &&
                hashPattern.hasMatch(p.hash) &&
                _name(p.name) == p.name,
          );
          return p;
        }).toList();
        _check(
          list.length <= 5 &&
              list.map((p) => p.id).toSet().length == list.length,
        );
        return list;
      }) ??
      [];
  Future<List<PairedPhone>> read() => _file.serial(_read);

  Future<(String, String)> add(String name) => _file.serial(() async {
    final phones = await _read();
    if (phones.length >= 5) throw StateError('Five phones already paired.');
    final random = Random.secure();
    final key = base64Url
        .encode(List.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
    final id = newId();
    final base = _name(name);
    var unique = base;
    for (var n = 2; phones.any((p) => p.name == unique); n++) {
      final suffix = ' $n';
      final prefix = String.fromCharCodes(base.runes.take(40 - suffix.length));
      unique = '${prefix.trimRight()}$suffix';
    }
    phones.add(
      PairedPhone(id, digest(utf8.encode(key)), unique, dayKey(DateTime.now())),
    );
    await _file.write(phones);
    return (id, key);
  });

  Future<bool> verify(String id, String key) async {
    final actual = digest(utf8.encode(key));
    var match = false;
    for (final phone in await read()) {
      var diff = 0;
      for (var i = 0; i < 64; i++) {
        diff |= actual.codeUnitAt(i) ^ phone.hash.codeUnitAt(i);
      }
      if (phone.id == id && diff == 0) match = true;
    }
    return match;
  }

  Future<void> remove(String id) => _file.serial(() async {
    final phones = await _read();
    phones.removeWhere((p) => p.id == id);
    await _file.write(phones);
  });
}

class PhotoNames {
  PhotoNames(this.store) : _file = _JsonFile(store, 'photo-names');
  final BoardStore store;
  final _JsonFile _file;
  Future<Map<String, String>> _read(Board board) async {
    final keep = board.uploads;
    return await _file.read((v) {
          final names = Map<String, String>.from(v);
          _check(
            names.keys.every(hashPattern.hasMatch) &&
                names.values.every(hashPattern.hasMatch),
          );
          return names..removeWhere((k, _) => !keep.contains(k));
        }) ??
        {};
  }

  Future<Map<String, String>> read(Board board) =>
      _file.serial(() => _read(board));
  Future<void> add(Map<String, String> savedToOriginal) =>
      _file.serial(() async {
        final names = await _read(await store.load() ?? const Board([]));
        await _file.write({...names, ...savedToOriginal});
      });
}

typedef Agreement = ({String? phone, String tv});

Map<String, String?> _json(Agreement a) => {'phone': a.phone, 'tv': a.tv};
Agreement _agreement(dynamic value) {
  final String? phone = value['phone'];
  final String tv = value['tv'];
  _check(
    value.containsKey('phone') &&
        (phone == null || hashPattern.hasMatch(phone)) &&
        hashPattern.hasMatch(tv),
  );
  return (phone: phone, tv: tv);
}

/// A phone save and its agreements live in two files. Keep the intended
/// agreements until we can tell which board made it to disk.
class PhoneSave {
  PhoneSave(Map<String, String> changed, this.next)
    : changed = Map.unmodifiable(changed);

  final Map<String, String> changed;
  final PairedTv next;

  Map<String, dynamic> toJson() => {'changed': changed, 'next': next};

  factory PhoneSave._parse(dynamic value) {
    final changed = Map<String, String>.from(value['changed']);
    _check(
      changed.isNotEmpty &&
          changed.keys.every(_card.hasMatch) &&
          changed.values.every(hashPattern.hasMatch),
    );
    return PhoneSave(changed, PairedTv._parse(value['next'], nested: true));
  }
}

class PairedTv {
  PairedTv({
    required this.display,
    required this.host,
    required this.port,
    required this.fingerprint,
    required this.phone,
    required this.paired,
    this.ready = false,
    Set<String> shown = const {},
    List<String> order = const [],
    Map<String, Agreement> agreed = const {},
    Map<String, Agreement?> pending = const {},
    Set<String> kept = const {},
    this.saving,
  }) : shown = Set.unmodifiable(shown),
       order = List.unmodifiable(order),
       agreed = Map.unmodifiable(agreed),
       pending = Map.unmodifiable(pending),
       kept = Set.unmodifiable(kept);
  final String display, host, fingerprint, phone, paired;
  final int port;
  final bool ready;
  final Set<String> shown, kept;
  final List<String> order;
  final Map<String, Agreement> agreed;
  final Map<String, Agreement?> pending;
  final PhoneSave? saving;

  PairedTv copyWith({
    String? display,
    String? host,
    int? port,
    String? fingerprint,
    String? phone,
    String? paired,
    bool? ready,
    Set<String>? shown,
    List<String>? order,
    Map<String, Agreement>? agreed,
    Map<String, Agreement?>? pending,
    Set<String>? kept,
    PhoneSave? saving,
    bool clearSaving = false,
  }) => PairedTv(
    display: display ?? this.display,
    host: host ?? this.host,
    port: port ?? this.port,
    fingerprint: fingerprint ?? this.fingerprint,
    phone: phone ?? this.phone,
    paired: paired ?? this.paired,
    ready: ready ?? this.ready,
    shown: shown ?? this.shown,
    order: order ?? this.order,
    agreed: agreed ?? this.agreed,
    pending: pending ?? this.pending,
    kept: kept ?? this.kept,
    saving: clearSaving ? null : saving ?? this.saving,
  );

  Map<String, dynamic> toJson() => {
    'version': 1,
    'display': display,
    'host': host,
    'port': port,
    'fingerprint': fingerprint,
    'phone': phone,
    'paired': paired,
    'ready': ready,
    'shown': shown.toList(),
    'order': order,
    'agreed': agreed.map((k, v) => MapEntry(k, _json(v))),
    'pending': pending.map((k, v) => MapEntry(k, v == null ? null : _json(v))),
    'kept': kept.toList(),
    if (saving != null) 'saving': saving,
  };

  factory PairedTv._parse(dynamic v, {bool nested = false}) {
    final save = v['saving'];
    _check(
      v['version'] == 1 &&
          _id.hasMatch(v['display']) &&
          _id.hasMatch(v['phone']) &&
          hashPattern.hasMatch(v['fingerprint']) &&
          PairCode.validAddress(
            v['host'],
            v['port'],
            allowLoopbackForTest: true,
          ) &&
          (save == null || !nested),
    );
    List<String> ids(String field) {
      final list = List<String>.from(v[field]);
      _check(list.every(_card.hasMatch) && list.toSet().length == list.length);
      return list;
    }

    final agreed = Map<String, dynamic>.from(v['agreed']);
    final pending = Map<String, dynamic>.from(v['pending']);
    _check(
      agreed.keys.every(_card.hasMatch) && pending.keys.every(_card.hasMatch),
    );
    final saving = save == null ? null : PhoneSave._parse(save);
    _check(
      saving == null ||
          saving.next.phone == v['phone'] &&
              saving.next.display == v['display'] &&
              saving.next.fingerprint == v['fingerprint'],
    );
    return PairedTv(
      display: v['display'],
      host: v['host'],
      port: v['port'],
      fingerprint: v['fingerprint'],
      phone: v['phone'],
      paired: _date(v['paired']),
      ready: v['ready'],
      shown: ids('shown').toSet(),
      order: ids('order'),
      agreed: agreed.map((k, a) => MapEntry(k, _agreement(a))),
      pending: pending.map(
        (k, a) => MapEntry(k, a == null ? null : _agreement(a)),
      ),
      kept: ids('kept').toSet(),
      saving: saving,
    );
  }
}

class PairedTvFile {
  PairedTvFile(BoardStore store) : _file = _JsonFile(store, 'paired-tv');
  final _JsonFile _file;
  Future<PairedTv?> _read() => _file.read(PairedTv._parse);
  Future<PairedTv?> read() => _file.serial(_read);
  Future<PairedTv?> update(PairedTv? Function(PairedTv?) change) =>
      _file.serial(() async {
        final old = await _read();
        final next = change(old);
        if (!identical(old, next) || next == null) await _file.write(next);
        return next;
      });
}

abstract interface class PairKeys {
  Future<String?> read(String display);
  Future<void> write(String display, String key);
  Future<void> delete(String display);
}

class SecurePairKeys implements PairKeys {
  const SecurePairKeys();
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );
  String _key(String display) => 'goals_on_glass_pair_$display';
  @override
  Future<String?> read(String display) => _storage.read(key: _key(display));
  @override
  Future<void> write(String display, String key) =>
      _storage.write(key: _key(display), value: key);
  @override
  Future<void> delete(String display) => _storage.delete(key: _key(display));
}
