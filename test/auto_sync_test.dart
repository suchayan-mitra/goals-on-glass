import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:goals_on_glass/data/auto_rules.dart';
import 'package:goals_on_glass/data/auto_sync.dart';
import 'package:goals_on_glass/data/board.dart';
import 'package:goals_on_glass/data/local_share.dart';
import 'package:goals_on_glass/data/pairing.dart';
import 'package:goals_on_glass/data/receiver.dart';
import 'package:goals_on_glass/data/store.dart';
import 'package:goals_on_glass/data/tv_channel.dart';
import 'package:goals_on_glass/data/tv_host.dart';
import 'package:goals_on_glass/data/tv_sync.dart';

import 'fixtures/identities.dart';

class _Keys implements PairKeys {
  final saved = <String, String>{};
  @override
  Future<void> delete(String display) async {
    saved.remove(display);
  }

  @override
  Future<String?> read(String display) async => saved[display];
  @override
  Future<void> write(String display, String key) async {
    saved[display] = key;
  }
}

class _Finder implements TvFinder {
  int calls = 0;
  (String, int)? address;
  @override
  Future<(String, int)?> find(String display, Duration limit) async {
    calls++;
    return address;
  }
}

class _Holder implements BoardHolder {
  _Holder(this.store);
  final BoardStore store;
  @override
  Board board = const Board([]);
  Future<void> Function()? before, after;
  @override
  bool busy = false;
  int attempts = 0;
  Future<void> save(Board next) async {
    await store.save(next);
    board = next;
  }

  @override
  Future<bool> replace(Board from, Board to) async {
    attempts++;
    await before?.call();
    if (busy || from.encode() != board.encode()) return false;
    await save(to);
    await after?.call();
    return true;
  }
}

class _LockedKeys extends _Keys {
  bool locked = true;
  @override
  Future<void> write(String display, String key) async {
    if (locked) throw PlatformException(code: 'locked');
    await super.write(display, key);
  }
}

class _FullRecord extends PairedTvFile {
  _FullRecord(super.store);
  bool full = false;
  @override
  Future<PairedTv?> update(PairedTv? Function(PairedTv?) change) {
    if (full) throw const FileSystemException('w', 'x', OSError('', 28));
    return super.update(change);
  }
}

class _FullPhones extends PairedPhones {
  _FullPhones(super.store, this.code);
  final int code;
  @override
  Future<(String, String)> add(String name) =>
      throw FileSystemException('w', 'x', OSError('', code));
}

final _loop = InternetAddress.loopbackIPv4;
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
);

Future<HttpServer> _server({bool imposter = false}) async {
  final context = SecurityContext()
    ..useCertificateChainBytes(
      utf8.encode(imposter ? otherCertificate : tvCertificate),
    )
    ..usePrivateKeyBytes(utf8.encode(imposter ? otherKey : tvKey));
  final server = await HttpServer.bindSecure(_loop, 0, context);
  addTearDown(() => server.close(force: true));
  return server;
}

void main() {
  late _Holder tv, phone;
  late _Keys keys;
  late _Finder finder;
  late AutoSync sync;
  late TvHost host;
  late TvIdentity identity;
  late PairedPhones phones;
  late PairedTvFile record;
  late Duration now;
  late Future<String> Function(Uint8List) normalize;
  PairCode offer() => host.offer(_loop);
  Future<void> start() async {
    identity = await TvIdentity.load(
      tv.store,
      () async => (certificate: tvCertificate, key: tvKey),
    );
    host = await TvHost.open(
      identity: identity,
      phones: phones,
      store: tv.store,
      holder: tv,
      normalize: (data) => normalize(data),
      allowLoopbackForTest: true,
      elapsed: () => now,
    );
  }

  Future<PairedTv> paired() async => (await record.read())!;
  Future<TvChannel> channel() async {
    final r = await paired();
    final c = TvChannel(r, keys.saved[r.display]!);
    addTearDown(c.close);
    return c;
  }

  Future<void> pair([Set<String> shown = const {}]) async {
    await sync.pair(offer(), name: 'My phone');
    await sync.choose(shown);
  }

  Future<void> run() async {
    await sync.run();
    expect(sync.status.value.mood, TvMood.upToDate);
  }

  const a = Slide(id: 'a', text: 'first');
  const b = Slide(id: 'b', text: 'second');
  const changed = Slide(id: 'a', text: 'edited');
  const one = Board([a]),
      two = Board([a, b]),
      edit = Board([changed]),
      empty = Board([]);

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('gog-automatic-');
    addTearDown(() => dir.delete(recursive: true));
    tv = _Holder(BoardStore(Directory('${dir.path}/tv')));
    phone = _Holder(BoardStore(Directory('${dir.path}/phone')));
    await phone.save(empty);
    await tv.save(empty);
    phones = PairedPhones(tv.store);
    record = PairedTvFile(phone.store);
    now = Duration.zero;
    keys = _Keys();
    finder = _Finder();
    normalize = tv.store.addPhoto;
    sync = AutoSync(
      phone.store,
      keys: keys,
      finder: finder,
      allowLoopbackForTest: true,
    );
    await start();
    addTearDown(() async {
      AutoSync.holder = null;
      AutoSync.opening = null;
      await host.close();
    });
  });

  test(
    'the host clears a missing category and returns the expected revision',
    () async {
      await tv.save(
        const Board([
          Slide(id: 'a', text: 'first', category: 'work'),
        ], category: 'work'),
      );
      await pair();
      final c = await channel();
      expect(await c.apply((await c.state()).revision, one), revision(one));
      expect(tv.board.category, isEmpty);
    },
  );

  test('an incomplete pair request does not keep the writer lock', () async {
    await pair();
    final client = HttpClient()
      ..findProxy = ((_) => 'DIRECT')
      ..badCertificateCallback = (cert, _, _) =>
          digest(cert.der) == identity.fingerprint;
    addTearDown(() => client.close(force: true));
    final request = await client.postUrl(
      Uri.https('127.0.0.1:${host.port}', '/v1/pair'),
    );
    request.contentLength = 2;
    request.write('{');
    await request.flush();
    final c = await channel();
    final state = await c.state();
    try {
      expect(await c.apply(state.revision, one), revision(one));
    } finally {
      request.write('}');
      await (await request.close()).drain<void>();
    }
  });

  test(
    'a paired upload still reserves the writer while receiving a photo',
    () async {
      await pair();
      final client = HttpClient()
        ..findProxy = ((_) => 'DIRECT')
        ..badCertificateCallback = (cert, _, _) =>
            digest(cert.der) == identity.fingerprint;
      addTearDown(() => client.close(force: true));
      final request = await client.postUrl(
        Uri.https('127.0.0.1:${host.port}', '/v1/asset'),
      );
      final tv = await paired();
      request.headers.set(
        'Authorization',
        'Bearer ${tv.phone}.${keys.saved[tv.display]}',
      );
      request.contentLength = _png.length;
      request.add(_png.sublist(0, 10));
      await request.flush();
      final c = await channel();
      final state = await c.state();
      try {
        await expectLater(c.apply(state.revision, one), throwsA(isA<TvBusy>()));
      } finally {
        request.add(_png.sublist(10));
        await (await request.close()).drain<void>();
      }
    },
  );

  test(
    'choosing after an interrupted save updates both possible records',
    () async {
      await pair();
      await phone.save(two);
      final original = (await paired()).copyWith(kept: {'a', 'b'});
      await record.update(
        (_) => original.copyWith(saving: PhoneSave({'a': stamp(a)}, original)),
      );
      await sync.choose({'b'});
      final next = await paired();
      expect(next.saving!.next.shown, {'b'});
      expect(next.saving!.next.kept, {'a'});
      expect(next.kept, {'a'});
      await run();
      expect(tv.board.cards.single.id, 'b');
    },
  );

  test('only interactive checks or actual changes report updating', () async {
    await pair();
    await run();
    final moods = <TvMood>[];
    sync.status.addListener(() => moods.add(sync.status.value.mood));
    await run();
    expect(moods, isNot(contains(TvMood.updating)));
    await sync.run(ask: (_, _) async => null);
    expect(moods, contains(TvMood.updating));
    moods.clear();
    await tv.save(one);
    await run();
    expect(moods, contains(TvMood.updating));
    moods.clear();
    await host.close();
    await sync.run();
    expect(moods, isNot(contains(TvMood.updating)));
  });

  test('errors while reading a reply become a problem', () async {
    await pair();
    final broken = AutoSync(
      phone.store,
      keys: keys,
      channel: (_, _) => throw StateError('broken'),
    );
    await broken.run();
    expect(broken.status.value.mood, TvMood.problem);
  });

  test(
    'pairing twice releases the first place with the original key',
    () async {
      await pair();
      final old = await paired();
      await pair();
      for (var i = 0; i < 40 && (await phones.read()).length > 1; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect((await phones.read()).single.id, isNot(old.phone));
      await run();
    },
  );

  test(
    'replacing a lost TV removes its key without affecting the new one',
    () async {
      await pair();
      final wrong = newId();
      await record.update((v) => v!.copyWith(display: wrong));
      keys.saved[wrong] = keys.saved.values.single;
      await pair();
      await run();
      expect(keys.saved, isNot(contains(wrong)));
    },
  );

  test(
    'refresh settles the saved manifest and counts without connecting',
    () async {
      final local = AutoSync(phone.store, channel: (_, _) => fail('network'));
      await local.refresh();
      expect(local.tv.value, isNull);
      expect(local.status.value.mood, TvMood.unpaired);
      await sync.pair(offer());
      expect(sync.tv.value!.ready, isFalse);
      await local.refresh();
      expect(local.status.value.mood, TvMood.choose);
      await phone.save(one);
      await sync.choose({});
      await local.refresh();
      expect(local.status.value.mood, TvMood.upToDate);
      expect(local.status.value.miss, TvMiss.notFound);
      await record.update(
        (v) => v!.copyWith(
          saving: PhoneSave({'a': stamp(a)}, v.copyWith(shown: {'a'})),
        ),
      );
      await local.refresh();
      expect(local.tv.value!.shown, {'a'});
      expect(local.tv.value!.saving, isNull);
      expect(local.status.value.mood, TvMood.waiting);
      expect(local.status.value.waiting, 1);
      await run();
      expect(sync.tv.value!.agreed.keys, ['a']);
      expect(sync.status.value.miss, isNull);
      await sync.forget();
      expect(sync.tv.value, isNull);
    },
  );

  test(
    'waiting count survives retries and misses explain the outcome',
    () async {
      await phone.save(one);
      await pair({'a'});
      tv.busy = true;
      await sync.run();
      expect(sync.status.value.miss, TvMiss.busy);
      expect(sync.status.value.waiting, 1);
      tv.busy = false;
      tv.before = () async => throw const FileSystemException('change');
      await sync.run();
      expect(sync.status.value.miss, TvMiss.changing);
      expect(sync.status.value.waiting, 1);
      tv.before = null;
      await run();
      await host.close();
      await sync.run();
      expect(sync.status.value.mood, TvMood.upToDate);
      expect(sync.status.value.miss, TvMiss.notFound);
      expect(sync.status.value.waiting, 0);
    },
  );

  test('dispose during a run lets it finish without notifications', () async {
    await phone.save(one);
    await pair({'a'});
    var notified = false;
    sync.status.addListener(() => notified = true);
    sync.tv.addListener(() => notified = true);
    final done = sync.run();
    sync.dispose();
    await done;
    expect(tv.board.encode(), one.encode());
    expect(notified, isFalse);
    expect(() => sync.tv.addListener(() {}), throwsFlutterError);
    expect(() => sync.status.addListener(() {}), throwsFlutterError);
  });

  test('a filter-only correction leaves a readable pairing', () async {
    await phone.save(const Board([a], category: 'empty'));
    await pair({'a'});
    await run();
    expect((await phone.store.load())!.category, isEmpty);
    expect((await paired()).shown, {'a'});
    expect(tv.board.encode(), one.encode());
  });

  test(
    'the switch reflects a committed save even when the holder throws',
    () async {
      await tv.save(one);
      await pair();
      AutoSync.holder = phone;
      phone.after = () async => throw const FileSystemException('interrupted');
      await sync.run();
      expect(sync.status.value.mood, TvMood.problem);
      expect(phone.board.encode(), one.encode());
      expect(sync.tv.value!.shown, {'a'});
      expect(sync.tv.value!.saving, isNull);
      final reopened = AutoSync(phone.store, keys: keys);
      await reopened.suggested();
      expect(reopened.tv.value!.shown, {'a'});
      expect(reopened.tv.value!.saving, isNull);
    },
  );

  test(
    'choose while the holder saves wins over the pending agreements',
    () async {
      await tv.save(one);
      await phone.save(const Board([b]));
      await pair();
      AutoSync.holder = phone;
      phone.before = () async {
        phone.before = null;
        await sync.choose({'b'});
      };
      await run();
      expect(sync.tv.value!.shown, {'b'});
      expect(phone.board.cards.map((c) => c.id), ['b', 'a']);
      expect(tv.board.cards.single.id, 'b');
    },
  );

  test('pair once, resume selection, pull the TV, then forget', () async {
    await tv.save(two);
    await phone.save(one);
    expect(await sync.pair(offer()), {'a'});
    expect((await paired()).ready, isFalse);
    await sync.run();
    expect(sync.status.value.mood, TvMood.choose);
    expect(await sync.suggested(), {'a'});
    await sync.choose({'a'});
    await run();
    expect((await phone.store.load())!.encode(), two.encode());
    expect((await paired()).shown, {'a', 'b'});
    expect(
      await File('${phone.store.dir.path}/paired-tv.json').readAsString(),
      isNot(contains(keys.saved.values.single)),
    );
    await sync.forget();
    expect(keys.saved, isEmpty);
    expect(await record.read(), isNull);
    expect(await phones.read(), isEmpty);
  });

  test(
    'new offers supersede old ones and expire after two minutes or five misses',
    () async {
      Future<void> refused(PairCode c) =>
          expectLater(TvChannel.pair(c, 'n'), throwsA(isA<TvDenied>()));
      final old = offer(), single = offer();
      await refused(old);
      await TvChannel.pair(single, 'n');
      await refused(single);
      final expired = offer();
      now += const Duration(minutes: 2);
      await refused(expired);
      final withdrawn = offer();
      host.withdraw();
      await refused(withdrawn);
      final locked = offer();
      for (var i = 0; i < 5; i++) {
        await refused(old);
      }
      await refused(locked);
      expect(await phones.read(), hasLength(1));
      for (var i = 1; i < 5; i++) {
        await phones.add('device');
      }
      await expectLater(
        TvChannel.pair(offer(), 'six'),
        throwsA(isA<TvChanged>()),
      );
    },
  );

  test(
    'the wrong certificate gets neither a code nor a bearer header',
    () async {
      await pair();
      final stranger = await _server(imposter: true);
      var requests = 0;
      stranger.listen((r) {
        requests++;
        r.response.close();
      }, onError: (_) {});
      final code = PairCode.parse(
        offer().text.replaceFirst(':${host.port}:', ':${stranger.port}:'),
        allowLoopbackForTest: true,
      )!;
      await expectLater(
        TvChannel.pair(code, 'name'),
        throwsA(isA<TvStranger>()),
      );
      final c = TvChannel(
        (await paired()).copyWith(port: stranger.port),
        keys.saved.values.single,
      );
      addTearDown(c.close);
      await expectLater(c.state(), throwsA(isA<TvStranger>()));
      expect(requests, 0);
    },
  );

  test('the host limits requests and refuses browser origins', () async {
    final client = HttpClient()
      ..findProxy = ((_) => 'DIRECT')
      ..badCertificateCallback = (cert, _, _) =>
          digest(cert.der) == identity.fingerprint;
    addTearDown(() => client.close(force: true));
    Future<int> request(String method, {String? origin, int size = 0}) async {
      final req = await client.openUrl(
        method,
        Uri.https('127.0.0.1:${host.port}', '/v1/pair'),
      );
      if (origin != null) req.headers.set('Origin', origin);
      req.contentLength = size;
      if (size > 0) req.add(Uint8List(size));
      final response = await req.close();
      expect(response.headers.value('Cache-Control'), 'no-store');
      await response.drain<void>();
      return response.statusCode;
    }

    expect(await request('GET'), 403);
    expect(await request('POST', origin: 'null'), 403);
    expect(await request('POST', size: 1025), 413);
    await pair();
    final c = await channel();
    await expectLater(
      c.apply(
        (await c.state()).revision,
        Board(
          List.generate(maxCards + 1, (i) => Slide(id: 'c$i', text: 'item')),
        ),
      ),
      throwsA(isA<TvFull>()),
    );
  });

  test(
    'another writer is busy while a save runs and close waits for it',
    () async {
      await pair();
      final first = await channel(), second = await channel();
      final started = Completer<void>(), release = Completer<void>();
      tv.before = () async {
        started.complete();
        await release.future;
      };
      final revision = (await first.state()).revision;
      final save = expectLater(
        first.apply(revision, one),
        throwsA(isA<TvGone>()),
      );
      await started.future;
      await expectLater(second.apply(revision, two), throwsA(isA<TvBusy>()));
      var closed = false;
      final closing = host.close().then((_) {
        closed = true;
      });
      await save;
      expect(closed, isFalse);
      release.complete();
      await closing;
      expect(tv.board.encode(), one.encode());
    },
  );

  test('a full disk on the TV leaves the change ready for retry', () async {
    await phone.save(one);
    await pair({'a'});
    tv.before = () async {
      throw const FileSystemException('No space', '', OSError('Full', 28));
    };
    await sync.run();
    expect(sync.status.value.mood, TvMood.noSpace);
    tv.before = null;
    await sync.run(ask: (_, _) async => null);
    expect(sync.status.value.mood, TvMood.upToDate);
    expect(tv.board.encode(), one.encode());
  });

  test('a rejected removal cannot make a private edit look agreed', () async {
    await phone.save(one);
    await pair({'a'});
    await run();
    await phone.save(edit);
    await sync.setShown(['a'], false);
    tv.busy = true;
    await sync.run();
    tv.busy = false;
    await tv.save(const Board([Slide(id: 'a', text: 'TV')]));
    await run();
    expect(tv.board.cards, isEmpty);
    expect((await phone.store.load())!.cards.map((c) => c.text), [
      'TV',
      'edited',
    ]);
    expect((await paired()).kept, hasLength(1));
    await sync.acknowledge();
    expect((await paired()).kept, isEmpty);
  });

  test(
    'a phone save interrupted before recording a conflict survives another edit',
    () async {
      await phone.save(one);
      await tv.save(edit);
      await pair({'a'});
      AutoSync.holder = phone;
      phone.after = () async {
        throw const TvGone();
      };
      await sync.run();
      expect(phone.board.cards, hasLength(2));
      final kept = phone.board.cards.last.id;
      phone.after = null;
      await phone.save(Board([...phone.board.cards, b]));
      await run();
      expect((await paired()).kept, {kept});
      expect((await paired()).shown, {'a'});
      expect(phone.board.cards.map((c) => c.text), [
        'edited',
        'first',
        'second',
      ]);
      await sync.setShown([kept], true);
      expect((await paired()).kept, isEmpty);
      await run();
      expect(tv.board.cards.map((c) => c.id), ['a', kept]);
    },
  );

  test('malformed network data becomes a problem status', () async {
    await pair();
    final broken = await _server();
    broken.listen((request) async {
      request.response.write('{"revision":[],"display":null}');
      await request.response.close();
    });
    await record.update((v) => v!.copyWith(port: broken.port));
    await sync.run();
    expect(sync.status.value.mood, TvMood.problem);
  });

  test('a revoked phone sees forgotten and retains the record', () async {
    await pair();
    await phones.remove((await paired()).phone);
    await sync.run();
    expect(sync.status.value.mood, TvMood.forgotten);
    expect(await record.read(), isNotNull);
  });

  test('a new empty phone never clears the TV, including on retry', () async {
    await tv.save(two);
    await pair();
    AutoSync.opening = () => true;
    await sync.run();
    expect(sync.status.value.mood, TvMood.waiting);
    AutoSync.opening = null;
    await run();
    await run();
    expect(tv.attempts, 0);
    expect((await phone.store.load())!.encode(), two.encode());
  });

  test('busy TV and busy editor stop with waiting', () async {
    await phone.save(one);
    await pair({'a'});
    tv.busy = true;
    await sync.run();
    expect(sync.status.value.mood, TvMood.waiting);
    tv.busy = false;
    await tv.save(Board([b]));
    AutoSync.holder = phone..busy = true;
    await sync.run();
    expect(sync.status.value.mood, TvMood.waiting);
    expect(phone.attempts, inInclusiveRange(3, 4));
    phone.busy = false;
    await run();
    expect(tv.board.cards, hasLength(2));
  });

  test(
    'a changed TV revision replans without overwriting a late upload',
    () async {
      await phone.save(one);
      await pair({'a'});
      normalize = (data) async {
        await tv.save(const Board([b]));
        return tv.store.addPhoto(data);
      };
      await phone.save(Board([a.withImage(await phone.store.addPhoto(_png))]));
      await run();
      expect(tv.board.cards.map((c) => c.id), unorderedEquals(['a', 'b']));
      expect((await phone.store.load())!.cards, hasLength(2));
    },
  );

  test('a phone edit during apply is sent on the next run', () async {
    await phone.save(one);
    await pair({'a'});
    tv.after = () => phone.save(edit);
    await run();
    expect((await paired()).agreed['a']!.phone, stamp(a));
    expect(tv.board.encode(), one.encode());
    tv.after = null;
    await run();
    expect(tv.board.encode(), edit.encode());
  });

  test(
    'retries when another save prunes a downloaded or staged photo',
    () async {
      final hash = await phone.store.addPhoto(_png);
      await phone.save(Board([a.withImage(hash)]));
      await pair({'a'});
      tv.before = () async {
        tv.before = null;
        await tv.save(empty);
      };
      await run();
      expect(tv.attempts, 2);
      expect(await tv.store.photo(hash).exists(), true);
      final data = Uint8List.fromList([..._png, 2]);
      await tv.save(Board([a.withImage(await tv.store.addPhoto(data))]));
      AutoSync.holder = phone;
      phone.before = () async {
        phone.before = null;
        await phone.save(phone.board);
      };
      await run();
      expect(phone.attempts, 2);
      expect(await phone.store.photo(digest(data)).exists(), true);
    },
  );

  test('assets are scoped to the authenticated phone and board', () async {
    await pair();
    final first = await channel();
    final other = await TvChannel.pair(offer(), 'second');
    final second = TvChannel(
      (await paired()).copyWith(phone: other.phone),
      other.key,
    );
    addTearDown(second.close);
    final hash = await first.asset(_png);
    final rev = (await first.state()).revision;
    final next = Board([a.withImage(hash)], seconds: 5);
    await expectLater(second.apply(rev, next), throwsA(isA<TvChanged>()));
    await expectLater(first.photo(hash), throwsA(anything));
    await first.apply(rev, next);
    expect(tv.board.seconds, 30);
    expect(await second.photo(hash), _png);
    await expectLater(first.apply(rev, empty), throwsA(isA<TvChanged>()));
    await expectLater(first.asset(Uint8List(33)), throwsA(anything));
  });

  test(
    'concurrent runs share work, an interactive run follows a silent one',
    () async {
      await phone.save(two);
      await pair({'a', 'b'});
      await run();
      await sync.setShown(['a', 'b'], false);
      final before = await File(
        '${phone.store.dir.path}/paired-tv.json',
      ).readAsString();
      final first = sync.run();
      expect(identical(first, AutoSync(phone.store, keys: keys).run()), isTrue);
      final next = sync.run(
        ask: (count, of) async {
          expect((count, of), (2, 2));
          return null;
        },
      );
      expect(identical(first, next), isFalse);
      await next;
      expect(sync.status.value.mood, TvMood.needsYou);
      expect(sync.status.value.removals, 2);
      expect(
        await File('${phone.store.dir.path}/paired-tv.json').readAsString(),
        before,
      );
      expect(tv.board.encode(), two.encode());
      await sync.run(ask: (_, _) async => false);
      expect((await paired()).shown, {'a', 'b'});
      await phone.save(empty);
      await sync.run(ask: (_, _) async => true);
      expect(tv.board.cards, isEmpty);
    },
  );

  test(
    'removing four out of five requires a decision even with a new TV card',
    () async {
      final cards = List.generate(5, (i) => Slide(id: 'x$i', text: '$i'));
      await tv.save(Board(cards));
      await pair();
      await run();
      await phone.save(Board([cards.first]));
      await tv.save(Board([...cards, b]));
      await sync.run();
      expect(sync.status.value.mood, TvMood.needsYou);
      expect(sync.status.value.removals, 4);
      expect((await phone.store.load())!.cards, hasLength(1));
      await sync.run(ask: (_, _) async => false);
      expect((await phone.store.load())!.cards, hasLength(6));
    },
  );

  for (final change in ['edit', 'hide', 'show', 'delete']) {
    test('lost apply reply followed by $change', () async {
      await phone.save(one);
      await pair({'a'});
      if (change == 'show') {
        await run();
        await sync.setShown(['a'], false);
      }
      late Future<void> closed;
      tv.after = () async {
        closed = host.close();
      };
      await sync.run();
      await closed;
      expect((await paired()).pending, contains('a'));
      await start();
      tv.after = null;
      switch (change) {
        case 'edit':
          await phone.save(edit);
        case 'hide':
          await sync.setShown(['a'], false);
        case 'show':
          await sync.setShown(['a'], true);
        case 'delete':
          await phone.save(empty);
      }
      await run();
      final expected = change == 'edit'
          ? edit
          : change == 'show'
          ? one
          : empty;
      expect(tv.board.encode(), expected.encode());
      expect((await paired()).pending, isEmpty);
      expect((await paired()).kept, isEmpty);
      await run();
      expect(tv.board.encode(), expected.encode());
    });
  }

  test(
    'a rediscovered address survives a busy editor and the finder cooldown',
    () async {
      await pair();
      await tv.save(one);
      final other = await ServerSocket.bind(_loop, 0);
      final stale = other.port;
      await other.close();
      await record.update((v) => v!.copyWith(port: stale));
      finder.address = (_loop.address, host.port);
      AutoSync.holder = phone..busy = true;
      await sync.run();
      expect(sync.status.value.mood, TvMood.waiting);
      expect((await paired()).port, host.port);
      phone.busy = false;
      await run();
      expect(phone.board.encode(), one.encode());
      expect(finder.calls, 1);
    },
  );

  test(
    'restart keeps the port, falls back when taken and rediscovers the TV',
    () async {
      await pair();
      await run();
      final old = host.port;
      final time = sync.status.value.at;
      await host.close();
      await start();
      expect(host.port, old);
      await host.close();
      await sync.run();
      expect(sync.status.value.at, time);
      await phone.save(one);
      await sync.setShown(['a'], true);
      await sync.run();
      expect(sync.status.value.waiting, 1);
      expect(finder.calls, 1);
      final taken = await ServerSocket.bind(_loop, old);
      addTearDown(taken.close);
      await start();
      await taken.close();
      expect(host.port, isNot(old));
      finder.address = (_loop.address, host.port);
      await sync.run(search: true);
      expect((await paired()).port, host.port);
      expect(tv.board.encode(), one.encode());
    },
  );

  for (final linked in [true, false]) {
    test('temporary send is recognized with legacy receipt=$linked', () async {
      normalize = (data) => tv.store.addPhoto(Uint8List.fromList([...data, 0]));
      final incoming = IncomingCards(tv.store, normalize);
      final sent = Board([a.withImage(await phone.store.addPhoto(_png)), b]);
      await incoming.stage(_png);
      tv.board = (await incoming.apply(
        tv.board,
        utf8.encode(
          jsonEncode({
            'applyPlayback': false,
            'board': jsonDecode(sent.encode()),
          }),
        ),
      ))!;
      if (linked) {
        await linkSent(
          phone.store,
          sent,
          await boardReceipt(tv.store, incoming),
        );
      }
      await phone.save(
        linked
            ? Board([sent.cards.first, const Slide(id: 'b', text: 'edited')])
            : sent,
      );
      expect(await sync.pair(offer()), {'a', 'b'});
      if (linked) {
        expect((await paired()).agreed['a']!.phone, stamp(sent.cards.first));
        expect((await paired()).agreed['b']!.phone, isNull);
      }
      await sync.choose({'a', 'b'});
      await run();
      expect((await phone.store.load())!.cards, hasLength(2));
      expect((await paired()).kept, isEmpty);
      expect(tv.board.cards.last.text, linked ? 'edited' : b.text);
      expect(tv.board.uploads.single, isNot(sent.uploads.single));
    });
  }

  test(
    'no private content in any request, including headers and binary uploads',
    () async {
      final proxy = await _server();
      final client = HttpClient()
        ..badCertificateCallback = ((_, _, _) => true)
        ..findProxy = (_) => 'DIRECT';
      addTearDown(() => client.close(force: true));
      final wire = StringBuffer();
      final routes = <String>[];
      proxy.listen((request) async {
        routes.add(request.uri.path);
        wire.write('${request.method} ${request.uri} ${request.headers}');
        final forward = await client.postUrl(
          Uri.https('127.0.0.1:${host.port}', request.uri.path),
        );
        final auth = request.headers.value('authorization');
        if (auth != null) forward.headers.set('authorization', auth);
        await for (final chunk in request) {
          wire.write(latin1.decode(chunk));
          forward.add(chunk);
        }
        final response = await forward.close();
        request.response.statusCode = response.statusCode;
        await response.pipe(request.response);
      });
      final private = Uint8List.fromList([
        ..._png,
        ...utf8.encode('SECRET_BYTES'),
      ]);
      final hash = await phone.store.addPhoto(private);
      await phone.save(
        Board([
          Slide(id: 'DRAFT_ID', text: 'DRAFT_WORDS', image: hash),
          a.withImage(await phone.store.addPhoto(_png)),
        ]),
      );
      final code = PairCode.parse(
        offer().text.replaceFirst(':${host.port}:', ':${proxy.port}:'),
        allowLoopbackForTest: true,
      )!;
      await sync.pair(code);
      await sync.choose({'a'});
      await run();
      routes.clear();
      final other = AutoSync(
        phone.store,
        keys: keys,
        finder: finder,
        allowLoopbackForTest: true,
      );
      await other.run();
      expect(routes, ['/v1/state']);
      expect(tv.board.cards.single.id, 'a');
      for (final path in ['pair', 'state', 'board', 'asset', 'apply']) {
        expect(wire.toString(), contains('/v1/$path'));
      }
      for (final secret in [hash, 'DRAFT_WORDS', 'DRAFT_ID', 'SECRET_BYTES']) {
        expect(wire.toString(), isNot(contains(secret)));
      }
    },
  );

  test('every open screen sees what another sync just changed', () async {
    // A check that began before the editor opened finishes behind it. The
    // switch on a card must not go on showing "off" once the card is on.
    await phone.save(one);
    await tv.save(const Board([b]));
    await pair({'a'});
    final editor = AutoSync(phone.store, keys: keys, finder: finder);
    addTearDown(editor.dispose);
    await editor.refresh();
    expect(editor.tv.value!.shown, {'a'});
    sync.dispose();
    await sync.run();
    expect(editor.tv.value!.shown, {'a', 'b'});
    expect(editor.status.value.mood, TvMood.upToDate);
    await editor.setShown(['b'], false);
    expect(editor.status.value.waiting, 1);
  });

  test('a new order waits for the TV like any other change', () async {
    await phone.save(two);
    await pair({'a', 'b'});
    await run();
    await phone.save(const Board([b, a]));
    await sync.refresh();
    expect(sync.status.value.waiting, 1);
    await run();
    expect(tv.board.cards.first.id, 'b');
    await tv.save(two);
    await run();
    await sync.refresh();
    expect(sync.status.value.waiting, 0);
  });

  test('a full phone is not reported as a full TV', () async {
    await phone.save(
      Board(List.generate(maxCards, (i) => Slide(id: 'm$i', text: 'm$i'))),
    );
    await tv.save(one);
    await pair();
    await sync.run();
    expect(sync.status.value.mood, TvMood.phoneFull);
    expect(tv.board.cards, hasLength(1));
  });

  test('a card chosen while pairing goes to a TV that once had it', () async {
    await phone.save(one);
    final display = await displayId(tv.store);
    await linkSent(
      phone.store,
      one,
      utf8.encode(jsonEncode({'display': display, 'photos': {}})),
    );
    await pair({'a'});
    await run();
    expect(tv.board.cards.single.id, 'a');
    expect((await paired()).shown, {'a'});
  });

  test('the older sync leaves a paired TV to the automatic one', () async {
    await phone.save(one);
    await pair({'a'});
    await run();
    final shared = SharedTvBoard(tv.store, () => tv.board, (_) {});
    final receiver = await Receiver.open(
      '',
      (_, _) async => false,
      loopback: _loop,
    );
    addTearDown(receiver.close);
    receiver.share(shared.handle);
    final link = TvLink.parse(receiver.syncLink!, allowLoopbackForTest: true)!;
    await expectLater(
      TvSync(
        link,
        phone.store,
        paired: (await paired()).display,
      ).run(edit, approve: (_) async => fail('Nothing to approve.')),
      throwsA(isA<AlreadyPaired>()),
    );
    expect(tv.board.cards.single.text, 'first');
  });

  test('opening a board waits for a save that is still running', () async {
    await phone.save(one);
    final saving = phone.store.save(two);
    expect((await phone.store.load())!.cards, hasLength(2));
    await saving;
  });

  test('photos wait at home while someone uses the TV', () async {
    var received = 0;
    normalize = (data) {
      received++;
      return tv.store.addPhoto(data);
    };
    await phone.save(Board([a.withImage(await phone.store.addPhoto(_png)), b]));
    await pair({'a', 'b'});
    tv.busy = true;
    for (var i = 0; i < 3; i++) {
      await sync.run();
      expect(sync.status.value.miss, TvMiss.busy);
      expect(sync.status.value.waiting, 2);
    }
    expect(received, 0);
    // The screen can also open just after the TV said it was free.
    final c = await channel();
    await expectLater(c.asset(_png), throwsA(isA<TvBusy>()));
    expect(received, 0);
    tv.busy = false;
    await run();
    expect(received, 1);
    expect(tv.board.cards, hasLength(2));
  });

  test('a TV without space is not sent the photos every ten seconds', () async {
    var received = 0, full = true;
    normalize = (data) {
      received++;
      if (full) throw const FileSystemException('w', 'x', OSError('', 28));
      return tv.store.addPhoto(data);
    };
    await phone.save(Board([a.withImage(await phone.store.addPhoto(_png))]));
    await pair({'a'});
    for (var i = 0; i < 3; i++) {
      await sync.run();
      expect(sync.status.value.mood, TvMood.noSpace);
    }
    expect(received, 1);
    await sync.run(ask: (_, _) async => null);
    expect(received, 2, reason: 'a tap tries at once');
    full = false;
    await phone.save(Board([...phone.board.cards, b]));
    await sync.setShown(['b'], true);
    await run();
    expect(received, 3, reason: 'so does a change');
  });

  test('a TV that refuses the content is not reported as missing', () async {
    normalize = (_) => throw const FormatException('Cannot decode.');
    await phone.save(Board([a.withImage(await phone.store.addPhoto(_png))]));
    await pair({'a'});
    await sync.run();
    expect(sync.status.value.mood, TvMood.problem);
    expect(finder.calls, 0);
  });

  test('a pairing the TV cannot save says so and ends the code', () async {
    for (final (code, error) in [
      (28, isA<TvNoSpace>()),
      (5, isA<TvRejected>()),
    ]) {
      await host.close();
      phones = _FullPhones(tv.store, code);
      await start();
      var told = 0;
      final watch = host.changes.listen((_) => told++);
      await expectLater(TvChannel.pair(offer(), 'n'), throwsA(error));
      await pumpEventQueue();
      expect(host.offering, isFalse);
      expect(told, 1);
      await watch.cancel();
    }
  });

  test('a pairing this phone cannot keep leaves nothing on the TV', () async {
    final locked = AutoSync(
      phone.store,
      keys: _LockedKeys(),
      finder: finder,
      allowLoopbackForTest: true,
    );
    addTearDown(locked.dispose);
    await expectLater(locked.pair(offer()), throwsA(isA<PlatformException>()));
    expect(await phones.read(), isEmpty);
    expect(await record.read(), isNull);
  });

  test('pairing again on a full phone keeps the pairing that works', () async {
    final full = _FullRecord(phone.store);
    final again = AutoSync(
      phone.store,
      keys: keys,
      finder: finder,
      record: full,
      allowLoopbackForTest: true,
    );
    addTearDown(again.dispose);
    await phone.save(one);
    await again.pair(offer());
    await again.choose({'a'});
    await again.run();
    full.full = true;
    await expectLater(again.pair(offer()), throwsA(isA<FileSystemException>()));
    full.full = false;
    expect(await phones.read(), hasLength(1));
    await phone.save(edit);
    await again.run();
    expect(again.status.value.mood, TvMood.upToDate);
    expect(tv.board.cards.single.text, 'edited');
  });
}
