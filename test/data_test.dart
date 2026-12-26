import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:goals_on_glass/data/board.dart';
import 'package:goals_on_glass/data/store.dart';
import 'package:goals_on_glass/data/drive.dart';
import 'package:goals_on_glass/data/receiver.dart';
import 'package:goals_on_glass/data/local_share.dart';
import 'package:goals_on_glass/data/folder.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class MemoryCloud implements Cloud {
  final files = <String, RemoteFile>{};
  final content = <String, Uint8List>{};
  int photoReads = 0, reads = 0;
  bool failReplace = false;
  final events = <String>[];
  @override
  Future<String> folder({required bool create}) async => 'folder';
  @override
  Future<List<RemoteFile>> list(String folder) async => files.values.toList();
  @override
  Future<void> create(
    String folder,
    String name,
    String kind,
    List<int> data,
  ) async {
    final id = newId();
    files[id] = RemoteFile(id, name, kind, digest(data));
    content[id] = Uint8List.fromList(data);
    events.add(kind);
  }

  @override
  Future<void> replaceBoard(String id, List<int> data) async {
    if (failReplace) throw const SyncProblem('Interrupted');
    content[id] = Uint8List.fromList(data);
    final f = files[id]!;
    files[id] = RemoteFile(id, f.name, f.kind, digest(data));
    events.add('update');
  }

  @override
  Future<void> trash(String id) async {
    events.add('trash');
    files.remove(id);
    content.remove(id);
  }

  @override
  Future<Uint8List> read(String id, int limit) async {
    reads++;
    if (files[id]!.kind == 'photo-v1') photoReads++;
    return content[id]!;
  }
}

void main() {
  late Directory tmp;
  late BoardStore phone, tv;
  late MemoryCloud cloud;
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
  );
  test('samples stay samples until a card changes', () async {
    final slower = Board(Board.demo.cards, seconds: 3, shuffle: true);
    await tv.save(slower);
    final saved = (await tv.load())!;
    for (final board in [Board.demo, slower, saved]) {
      expect(board.isSample, isTrue);
      expect(board.own.cards, isEmpty);
    }
    expect((saved.own.seconds, saved.own.shuffle), (3, true));
    final [first, ...rest] = Board.demo.cards;
    for (final cards in [
      rest,
      [...rest, first],
      [Slide(id: first.id, text: 'Mine', image: first.image), ...rest],
      [...Board.demo.cards, const Slide(id: 'mine', text: 'Mine')],
      <Slide>[],
    ]) {
      final board = saved.withCards(cards);
      expect(board.isSample, isFalse);
      expect(board.own, same(board));
    }
  });
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('glass-test-');
    phone = BoardStore(Directory('${tmp.path}/phone'));
    tv = BoardStore(Directory('${tmp.path}/tv'));
    cloud = MemoryCloud();
  });
  tearDown(() async => tmp.delete(recursive: true));
  test(
    'flashcards preserve formatting, filters, playback overrides and legacy defaults',
    () async {
      const source = Board([
        Slide(
          id: 'a',
          text: 'Question',
          answer: 'Answer',
          category: 'Study',
          seconds: 10,
          lettering: Lettering.bold,
        ),
        Slide(id: 'b', text: 'Action'),
      ], category: 'Study');
      final loaded = Board.decode(source.encode());
      expect(loaded.active(DateTime.now()).single.answer, 'Answer');
      expect(loaded.cards.first.seconds, 10);
      expect(loaded.cards.first.lettering, Lettering.bold);
      expect(loaded.cards.last.lettering, Lettering.classic);
      expect(loaded.withCards([loaded.cards.last]).category, '');
      await tv.savePlayback(const Board([], seconds: 60, shuffle: true));
      final override = loaded.withPlayback((await tv.playback())!);
      expect(override.seconds, 60);
      expect(override.active(DateTime.now()), hasLength(2));
      expect(loaded.seconds, 30);
      await tv.savePlayback(null);
      expect(await tv.playback(), isNull);
    },
  );

  test(
    'unchanged Drive checksums skip manifest downloads and uploads',
    () async {
      final publisher = BoardSync(cloud, phone);
      await publisher.publish(Board.demo);
      final reader = BoardSync(cloud, tv);
      await reader.pull();
      await publisher.publish(Board.demo);
      await reader.pull();
      expect(cloud.reads, 1);
      expect(cloud.events, ['board-v1']);
    },
  );

  test('cards from the phone take the place of the samples', () async {
    final next = await IncomingCards(tv, tv.addPhoto).apply(
      Board(Board.demo.cards, seconds: 3),
      utf8.encode(
        jsonEncode({
          'applyPlayback': false,
          'board': jsonDecode(
            const Board([Slide(id: 'mine', text: 'Mine')]).encode(),
          ),
        }),
      ),
    );
    expect(next!.cards.single.text, 'Mine');
    expect(next.seconds, 3);
  });
  test(
    'local rich transfer preserves other cards, verifies assets and resends safely',
    () async {
      final key = await phone.addPhoto(png);
      final originalPhoto = await tv.addPhoto(Uint8List.fromList([4, 5]));
      var local = Board([
        Slide(id: 'personal', image: originalPhoto),
      ], seconds: 30);
      await tv.save(local);
      final incoming = IncomingCards(tv, (data) => tv.addPhoto(data));
      final server = await Receiver.open(
        'page',
        (_, _) async => false,
        loopback: InternetAddress.loopbackIPv4,
        receiveBoard: (route, data) async {
          if (route == '/asset') return incoming.stage(data);
          final next = await incoming.apply(local, data);
          if (next == null) return false;
          local = next;
          return true;
        },
      );
      addTearDown(server.close);
      expect(TvLink.parse(server.link), isNull);
      final target = TvLink.parse(server.link, allowLoopbackForTest: true)!;
      final question = Slide(
        id: 'rich',
        text: 'Q',
        answer: 'A',
        category: 'Learn',
        lettering: Lettering.italic,
        seconds: 10,
        image: key,
      );
      await target.send(
        Board([question], seconds: 5),
        phone,
        applyPlayback: false,
      );
      expect(local.seconds, 30);
      expect(local.cards.last.answer, 'A');
      expect(local.cards.last.image, key);
      expect(local.cards.last.lettering, Lettering.italic);
      expect(local.cards.last.seconds, 10);
      final revised = Slide.parse({...question.toJson(), 'text': 'Q2'});
      await target.send(
        Board([revised], seconds: 5),
        phone,
        applyPlayback: true,
      );
      expect(local.seconds, 5);
      expect(local.cards, hasLength(2));
      expect(local.cards.last.text, 'Q2');
      expect(await tv.photo(originalPhoto).exists(), isTrue);
      final unauthorized = utf8.encode(
        jsonEncode({
          'applyPlayback': false,
          'board': jsonDecode(
            Board([Slide(id: 'unknown', image: originalPhoto)]).encode(),
          ),
        }),
      );
      expect(await incoming.apply(local, unauthorized), isNull);
      expect((await tv.load())!.encode(), local.encode());
      for (final address in [
        'https://10.1.2.3:1234',
        'http://10.1.2.3:65536',
        'http://10.1.2.3:1234/bad',
        'http://192.168.1.2:2334@domain.example',
        'http://8.8.8.8:7777',
        'http://local:3333',
      ]) {
        expect(TvLink.parse('$address/#${newId()}'), isNull);
      }
      expect(TvLink.parse('http://192.168.1.2:2334/#${newId()}'), isNotNull);
    },
  );

  test(
    'phone Drive folder is reviewed and local, preserves edits and skips unchanged images',
    () async {
      final source = PhotoFolder(phone, 'person@example.com');
      const url =
          'https://drive.google.com/drive/u/0/folders/abc_d-12?usp=sharing';
      final folder = driveFolderId(url)!;
      expect(folder, 'abc_d-12');
      expect(
        driveFolderId('https://drive.google.com.evil/folders/abc'),
        isNull,
      );
      expect(
        driveFolderId('https://drive.google.com/drive/folders/bad%27id'),
        isNull,
      );
      var board = const Board([Slide(id: 'manual', text: 'private')]);
      await phone.save(board);
      var downloads = 0;
      var approved = false;
      var bytes = png;
      var ids = ['source-a', 'source-b'];
      var review = '';
      Future<Board?> sync() => source.refresh(
        board: board,
        folder: folder,
        photos: [
          for (final id in ids)
            RemoteFile(id, 'private filename', '', digest(bytes)),
        ],
        read: (id, limit) async {
          downloads++;
          return bytes;
        },
        normalize: (data) => phone.addPhoto(data),
        approve: (a, c, r) async {
          review = '$a/$c/$r';
          return approved;
        },
      );
      expect(await sync(), isNull);
      expect(downloads, 0);
      expect(review, '2/0/0');
      approved = true;
      board = (await sync())!;
      expect(board.cards, hasLength(3));
      expect(board.encode(), isNot(contains('source-a')));
      expect(board.encode(), isNot(contains('private filename')));
      expect(board.encode(), isNot(contains(folder)));
      expect(driveFolderId(await source.lastLink), folder);
      await expectLater(sync(), throwsA(isA<SyncProblem>()));
      expect(downloads, 2);
      board = board.withCards([
        board.cards.first,
        Slide.parse({
          ...board.cards[1].toJson(),
          'text': 'caption',
          'seconds': 10,
        }),
        board.cards.last,
      ]);
      ids = ['source-a'];
      bytes = Uint8List.fromList([1, 2, 3]);
      board = (await sync())!;
      expect(review, '0/1/1');
      expect(downloads, 3);
      expect(board.cards.first.text, 'private');
      expect(board.cards.last.text, 'caption');
      expect(board.cards.last.seconds, 10);
      expect(board.cards.last.image, digest(bytes));
      ids = [];
      board = (await sync())!;
      expect(board.cards.single.id, 'manual');
      await source.forget();
      expect(await source.lastLink, isEmpty);
    },
  );
  test(
    'folder source rejects app folders, partial listings and invalid ids',
    () async {
      var tagged = true;
      var partial = false;
      final drive = Drive(
        MockClient((req) async {
          expect(req.method, 'GET');
          if (req.url.path.endsWith('/abc')) {
            return http.Response(
              jsonEncode({
                'mimeType': 'application/vnd.google-apps.folder',
                'trashed': false,
                if (tagged) 'appProperties': {'gog': 'root-v1'},
              }),
              200,
            );
          }
          expect(req.url.queryParameters['q'], contains("'abc' in parents"));
          return http.Response(
            jsonEncode({
              'incompleteSearch': partial,
              'files': [
                {'id': 'test', 'name': 'x.jpg'},
              ],
            }),
            200,
          );
        }),
        'token',
      );
      await expectLater(
        drive.sourcePhotos("bad'folder"),
        throwsA(isA<SyncProblem>()),
      );
      await expectLater(drive.sourcePhotos('abc'), throwsA(isA<SyncProblem>()));
      tagged = false;
      partial = true;
      await expectLater(drive.sourcePhotos('abc'), throwsA(isA<SyncProblem>()));
      partial = false;
      expect((await drive.sourcePhotos('abc')).single.name, 'x.jpg');
    },
  );

  test('board round-trip and schedule boundaries in display local time', () {
    const item = Slide(
      id: 'a',
      text: 'Go',
      period: Period.morning,
      until: '2026-01-01',
    );
    final board = Board.decode(
      const Board([item], seconds: 120, fade: false).encode(),
    );
    expect(board.seconds, 120);
    expect(board.fade, false);
    expect(board.active(DateTime(2026, 1, 1, 4, 59)), isEmpty);
    expect(board.active(DateTime(2026, 1, 1, 5)), hasLength(1));
    expect(board.active(DateTime(2026, 1, 1, 12)), isEmpty);
    expect(board.active(DateTime(2026, 1, 2, 8)), isEmpty);
    expect(Period.evening.includes(0), isTrue);
    expect(Period.afternoon.includes(17), isFalse);
  });
  test('untrusted manifests cannot name local paths or invent a schema', () {
    for (final board in [
      Board.demo.encode().replaceFirst('mountain', '../../bad'),
      Board.demo.encode().replaceFirst('"version":1', '"version":99'),
      Board.demo.encode().replaceFirst('peaks', 'earthrise'),
      Board.demo.encode().replaceFirst('"seconds":30', '"seconds":0'),
      '{}',
    ]) {
      expect(() => Board.decode(board), throwsFormatException);
    }
    expect(() => tv.photo('../secret'), throwsFormatException);
  });
  test(
    'publishes assets first, caches unique photos and propagates deletion',
    () async {
      final key = await phone.addPhoto(png);
      final board = Board([
        Slide(id: 'one', image: key),
        Slide(id: 'two', image: key, text: 'Again'),
      ]);
      final publisher = BoardSync(cloud, phone), display = BoardSync(cloud, tv);
      await publisher.publish(board);
      expect(cloud.events, ['photo-v1', 'board-v1']);
      expect((await display.pull()).encode(), board.encode());
      await display.pull();
      expect(cloud.photoReads, 1);
      expect(await tv.photo(key).exists(), true);
      await publisher.publish(const Board([]));
      expect(cloud.events, ['photo-v1', 'board-v1', 'update', 'trash']);
      expect((await display.pull()).cards, isEmpty);
      expect(await tv.photo(key).exists(), false);
      expect(await phone.photo(key).exists(), true);
    },
  );
  test('failed publish keeps old remote photos and a readable board', () async {
    final key = await phone.addPhoto(png);
    final pub = BoardSync(cloud, phone);
    await pub.publish(Board([Slide(id: 'a', image: key)]));
    cloud.failReplace = true;
    await expectLater(
      pub.publish(const Board([])),
      throwsA(isA<SyncProblem>()),
    );
    expect((await BoardSync(cloud, tv).pull()).uploads, {key});
    expect(cloud.events, isNot(contains('trash')));
  });
  test(
    'incomplete or corrupt download preserves the previous offline board',
    () async {
      await tv.save(Board.demo);
      final key = await phone.addPhoto(png);
      await BoardSync(
        cloud,
        phone,
      ).publish(Board([Slide(id: 'a', image: key)]));
      cloud.content[cloud.files.keys.first] = Uint8List(12);
      await expectLater(BoardSync(cloud, tv).pull(), throwsFormatException);
      expect((await tv.load())!.encode(), Board.demo.encode());
      expect(await tv.photo(key).exists(), false);
    },
  );
  test(
    'Drive follows pagination and uses app properties, without redirects',
    () async {
      var seen = 0;
      final client = MockClient((req) async {
        expect(req.url.host, 'www.googleapis.com');
        expect(req.headers['authorization'], 'Bearer fixture');
        expect(req.followRedirects, false);
        expect(req.url.queryParameters['q'], contains("key='gog'"));
        if (seen++ == 0) {
          return http.Response('{"nextPageToken":"page2","files":[]}', 200);
        }
        expect(req.url.queryParameters['pageToken'], 'page2');
        return http.Response(
          '{"files":[{"id":"F","name":"root","appProperties":{"gog":"root-v1"}}]}',
          200,
        );
      });
      expect(await Drive(client, 'fixture').folder(create: false), 'F');
      expect(seen, 2);
    },
  );
  test(
    'local receiver accepts QR-authorized cards and rejects other requests',
    () async {
      final cards = <Object>[];
      final server = await Receiver.open('upload page', (text, bytes) async {
        cards.add(text ?? bytes!);
        return true;
      }, loopback: InternetAddress.loopbackIPv4);
      addTearDown(server.close);
      final link = Uri.parse(server.link);
      final headers = {'Authorization': 'Bearer ${link.fragment}'};
      Future<int> send(
        String path,
        Object body, {
        Map<String, String>? auth,
      }) async => (await http.post(
        link.resolve(path),
        headers: auth ?? headers,
        body: body,
      )).statusCode;
      expect((await http.get(link)).body, 'upload page');
      expect(await send('text', 'no', auth: {}), 403);
      expect(
        await send(
          'text',
          'no',
          auth: {...headers, 'Origin': 'https://example.com'},
        ),
        403,
      );
      expect(await send('text', '  '), 400);
      expect(await send('text', 'a' * 1025), 413);
      expect(await send('photo', 'bad'), 400);
      expect(await send('text', ' One day '), 201);
      expect(await send('photo', png), 201);
      expect((await http.get(link.resolve('board.json'))).statusCode, 403);
      expect(cards, ['One day', png]);
    },
  );

  test('a card that could not be read back never replaces the board', () async {
    final tmp = await Directory.systemTemp.createTemp('gog-');
    addTearDown(() => tmp.delete(recursive: true));
    final store = BoardStore(Directory('${tmp.path}/board'));
    await store.save(const Board([Slide(id: 'good', text: 'Keep me')]));
    final flags = '\u{1F1E8}\u{1F1E6}' * 200;
    expect(flags.length, 800);
    await expectLater(
      store.save(Board([Slide(id: 'long', text: flags)])),
      throwsFormatException,
    );
    expect((await store.load())!.cards.single.text, 'Keep me');
  });

  test('an unreadable board is set aside whole, and never deleted', () async {
    final tmp = await Directory.systemTemp.createTemp('gog-');
    addTearDown(() => tmp.delete(recursive: true));
    final store = BoardStore(Directory('${tmp.path}/board'));
    for (var round = 1; round <= 2; round++) {
      await store.dir.create(recursive: true);
      await File('${store.dir.path}/board.json').writeAsBytes([0xff, round]);
      await expectLater(store.load(), throwsFormatException);
      await store.setAside();
      expect(await store.load(), isNull);
      expect(
        await File(
          '${tmp.path}/board-unreadable-$round/board.json',
        ).readAsBytes(),
        [0xff, round],
      );
    }
    await store.save(const Board([Slide(id: 'new', text: 'Start again')]));
    expect((await store.load())!.cards.single.id, 'new');
  });

  test(
    'old partial files are cleaned up, recent ones are left alone',
    () async {
      final tmp = await Directory.systemTemp.createTemp('gog-');
      addTearDown(() => tmp.delete(recursive: true));
      final store = BoardStore(Directory('${tmp.path}/board'));
      await store.save(const Board([]));
      final old = File('${store.dir.path}/${'a' * 64}.png.part');
      final recent = File('${store.dir.path}/${'b' * 64}.png.part');
      await old.writeAsBytes([1]);
      await recent.writeAsBytes([1]);
      await old.setLastModified(
        DateTime.now().subtract(const Duration(hours: 2)),
      );
      await store.prune(const Board([]));
      expect(await old.exists(), isFalse);
      expect(await recent.exists(), isTrue);
    },
  );

  test('a category that is gone from the board never blanks the TV', () {
    const chosen = Board([], seconds: 5, category: 'Travel');
    const now = Board([Slide(id: 'a', text: 'A', category: 'Home')]);
    final time = DateTime(2026, 12, 24, 12);
    expect(now.withPlayback(chosen).active(time), isEmpty);
    final played = now.withSavedPlayback(chosen);
    expect(played.active(time), hasLength(1));
    expect(played.seconds, 5);
    const back = Board([
      Slide(id: 'a', text: 'A', category: 'Home'),
      Slide(id: 'b', text: 'B', category: 'Travel'),
    ]);
    expect(back.withSavedPlayback(chosen).active(time).single.id, 'b');
  });
}
