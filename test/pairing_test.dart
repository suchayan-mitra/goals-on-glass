import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:goals_on_glass/data/auto_sync.dart';
import 'package:goals_on_glass/data/board.dart';
import 'package:goals_on_glass/data/pairing.dart';
import 'package:goals_on_glass/data/store.dart';

import 'fixtures/identities.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late BoardStore store;
  File file(String name) => File('${store.dir.path}/$name.json');
  final code = 'ab' * 16, fingerprint = 'c0' * 32;
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('gog-pair-');
    store = BoardStore(dir);
    addTearDown(() => dir.delete(recursive: true));
  });

  test(
    'discovery validates native addresses and tolerates a missing plugin',
    () async {
      const channel = MethodChannel('goals_on_glass/find');
      const finder = ChannelTvFinder();
      const limit = Duration(seconds: 8);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      expect(await finder.find(code, limit), isNull);
      for (final (host, port, valid) in [
        ('10.0.0.1', 8080, true),
        ('10.00.0.1', 8080, false),
        ('127.0.0.1', 8080, false),
        ('10.0.0.1', 80, false),
        ('9.0.0.2', 8080, false),
      ]) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'find');
          expect(call.arguments, {'name': code, 'seconds': 8});
          return {'host': host, 'port': port};
        });
        expect(await finder.find(code, limit), valid ? (host, port) : null);
      }
    },
  );

  test('only canonical, private IPv4 pairing codes round trip', () {
    String qr(String address) => 'gog-pair:1:$address:$code:$fingerprint';
    for (final address in [
      '10.0.0.1:1024',
      '172.16.1.2:65535',
      '172.31.0.1:4040',
      '192.168.0.1:5000',
    ]) {
      expect(PairCode.parse(qr(address))!.text, qr(address));
    }
    final valid = qr('10.0.0.1:1111');
    for (final bad in [
      '',
      ' $valid',
      '$valid\n',
      '$valid:',
      'https://$valid',
      valid.replaceFirst(':1:', ':2:'),
      valid.toUpperCase(),
      valid.replaceFirst(code, code.substring(1)),
      valid.replaceFirst(code, '0$code'),
      valid.replaceFirst(code, 'z' * 32),
      valid.replaceFirst(code, code.toUpperCase()),
      valid.substring(0, valid.length - 1),
      '${valid}1',
      valid.replaceFirst(fingerprint, 'X' * 64),
      for (final address in [
        '10.0.0.1:1023',
        '10.0.0.1:65536',
        '10.0.0.1:01024',
        '10.0.0.1:+1024',
        '010.0.0.1:2048',
        '10.0.00.1:2048',
        '10.1:2048',
        '10.0.0.256:2048',
        'localhost:2048',
        '127.0.0.1:2048',
        '[::1]:2048',
        '192.169.1.1:2048',
        '172.32.0.0:2048',
        '172.15.0.1:2048',
        '8.8.8.8:2048',
        '169.254.1.1:2048',
      ])
        qr(address),
    ]) {
      expect(PairCode.parse(bad), isNull, reason: bad);
    }
    expect(
      PairCode.parse(qr('127.0.0.1:2048'), allowLoopbackForTest: true)!.port,
      2048,
    );
  });

  test(
    'identity and port persist, replacing damage revokes all phones',
    () async {
      var made = 0;
      Future<TvIdentity> load() => TvIdentity.load(
        store,
        () async => ++made == 1
            ? (certificate: tvCertificate, key: tvKey)
            : (certificate: otherCertificate, key: otherKey),
      );
      final identity = await load();
      expect(identity.port, 0);
      expect(
        identity.fingerprint,
        digest(
          base64Decode(
            tvCertificate
                .split('\n')
                .skip(1)
                .takeWhile((s) => !s.startsWith('-'))
                .join(),
          ),
        ),
      );
      await identity.savePort(4100);
      final phones = PairedPhones(store);
      await phones.add('One');
      expect((await load()).port, 4100);
      expect(made, 1);
      expect(await phones.read(), hasLength(1));
      await file('identity').writeAsString(
        jsonEncode({'certificate': 'bad', 'key': 'bad', 'port': 4100}),
      );
      expect((await load()).fingerprint, isNot(identity.fingerprint));
      expect(await file('phones').exists(), isFalse);
      expect(made, 2);
    },
  );

  test(
    'only hashes and cleaned names are kept, including under concurrent adds',
    () async {
      final phones = PairedPhones(store);
      final (id, key) = await phones.add(' \nPa\u0000t\u007f ');
      expect(id, matches(r'^[0-9a-f]{32}$'));
      expect(base64Url.decode(base64Url.normalize(key)), hasLength(32));
      expect(await phones.verify(id, key), isTrue);
      expect(await phones.verify(id, '${key}x'), isFalse);
      expect(await phones.verify(newId(), key), isFalse);
      expect(await file('phones').readAsString(), isNot(contains(key)));
      await Future.wait([
        for (final name in ['\t  ', '🙂' * 45, 'X', 'Y'])
          PairedPhones(store).add(name),
      ]);
      final entries = await phones.read();
      expect(entries.first.name, 'Pat');
      expect(entries.first.hash, digest(utf8.encode(key)));
      expect(entries.first.added, dayKey(DateTime.now()));
      expect(entries.map((e) => e.name), containsAll(['Phone', '🙂' * 40]));
      await expectLater(phones.add('Six'), throwsStateError);
      await phones.remove(id);
      expect(await phones.verify(id, key), isFalse);
      await phones.add('New');
      await file('phones').writeAsString('[{}]');
      expect(await phones.read(), isEmpty);
    },
  );

  test('duplicate phone names are numbered within the name limit', () async {
    final phones = PairedPhones(store);
    for (final name in ['iPhone', ' iPhone ', 'iPhone', '🙂' * 40, '🙂' * 40]) {
      await phones.add(name);
    }
    expect((await phones.read()).map((p) => p.name), [
      'iPhone',
      'iPhone 2',
      'iPhone 3',
      '🙂' * 40,
      '${'🙂' * 38} 2',
    ]);
  });

  test(
    'names used by a current board or being saved survive a prune',
    () async {
      final names = PhotoNames(store);
      final a = digest([1]), b = digest([2]), c = digest([3]);
      final board = Board([Slide(id: 'a', image: a), Slide(id: 'b', image: b)]);
      await store.addPhoto(utf8.encode('\u0001'));
      await store.save(board.withCards([board.cards.first]));
      await names.add({a: c, b: a});
      expect(await names.read(board), {a: c, b: a});
      expect(await names.read((await store.load())!), {a: c});
      await names.add({c: b});
      expect(await names.read(board), {a: c});
      await file('photo-names').writeAsBytes([255]);
      expect(await names.read(board), isEmpty);
    },
  );

  test(
    'updates are serialized by path and immutable, damage reads unpaired',
    () async {
      final record = PairedTvFile(store);
      expect(await record.read(), isNull);
      final initial = await record.update(
        (_) => PairedTv(
          display: code,
          phone: code,
          host: '10.0.0.2',
          port: 1200,
          fingerprint: fingerprint,
          paired: '2026-01-01',
          agreed: {'a': (phone: null, tv: fingerprint)},
          pending: {'b': null, 'c': (phone: fingerprint, tv: fingerprint)},
        ),
      );
      expect(() => initial!.shown.add('oops'), throwsUnsupportedError);
      await Future.wait([
        for (var i = 0; i < 16; i++)
          PairedTvFile(
            BoardStore(store.dir),
          ).update((v) => v!.copyWith(shown: {...v.shown, '$i'})),
      ]);
      final read = (await record.read())!;
      expect(read.shown, hasLength(16));
      expect(read.pending, initial!.pending);
      expect(read.agreed, initial.agreed);
      await expectLater(
        record.update((_) => throw StateError('cut')),
        throwsStateError,
      );
      expect((await record.read())!.shown, read.shown);
      final raw = jsonDecode(await file('paired-tv').readAsString());
      for (final broken in [
        '{',
        '{}',
        jsonEncode({...raw as Map, 'port': -1}),
        jsonEncode({
          ...raw,
          'agreed': {'bad': {}},
        }),
      ]) {
        await file('paired-tv').writeAsString(broken);
        expect(await record.read(), isNull);
      }
      await record.update((_) => initial);
      await record.update((_) => null);
      expect(await file('paired-tv').exists(), isFalse);
    },
  );
}
