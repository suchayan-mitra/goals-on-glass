import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:goals_on_glass/data/music.dart';
import 'package:goals_on_glass/data/receiver.dart';
import 'package:goals_on_glass/goals_on_glass.dart';
import 'package:goals_on_glass/ui/art.dart';
import 'package:goals_on_glass/ui/music.dart';
import 'package:goals_on_glass/ui/player.dart';

/// Answers like the TV's player, and remembers what it was asked.
class FakePlayer extends MusicPlayer {
  FakePlayer({this.plays = true});
  bool plays;
  final log = <String>[];
  double volume = 0;
  @override
  Future<void> play(List<String> sources, double volume) async {
    this.volume = volume;
    log.add('play ${sources.map((s) => s.split('/').last).join(' ')}');
  }

  @override
  Future<void> pause() async => log.add('pause');
  @override
  Future<void> stop() async => log.add('stop');
  @override
  Future<bool> canPlay(String path) async => plays;
}

class MemoryMusic extends MusicStore {
  MemoryMusic(this.music, {required super.player}) : super(Directory('unused'));
  Music music;
  @override
  Future<Music> read() async => music;
  @override
  Future<Music> choose(String choice) async =>
      music = music.copyWith(choice: choice);
  @override
  Future<Music> setLevel(MusicLevel level) async =>
      music = music.copyWith(level: level);
  @override
  Future<Music> remove(String id) async => music = music.copyWith(
    tracks: [
      for (final t in music.tracks)
        if (t.id != id) t,
    ],
  );
}

class NoCards extends BoardStore {
  NoCards() : super(Directory('build/no-music-store'));
  @override
  Future<Board?> load() async => null;
}

Stream<List<int>> song(String seed, {int size = 5000}) async* {
  final data = [...ascii.encode('ID3'), ...utf8.encode(seed)];
  yield data.take(5).toList(); // The first piece can be tiny.
  yield data.skip(5).toList();
  yield List.filled(size - data.length, 7);
}

const Track mine = (id: 'a', type: 'mp3', name: 'My song');
const Track other = (id: 'b', type: 'm4a', name: 'Another');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('store', () {
    late Directory root;
    late FakePlayer player;
    late MusicStore store;
    setUp(() {
      root = Directory.systemTemp.createTempSync('gog-music-');
      player = FakePlayer();
      store = MusicStore(Directory('${root.path}/music'), player: player);
    });
    tearDown(() => root.deleteSync(recursive: true));
    List<String> files() =>
        [for (final f in store.dir.listSync()) f.uri.pathSegments.last]..sort();

    test('starts silent, and remembers a choice and its volume', () async {
      expect((await store.read()).on, isFalse);
      await store.choose('still_water');
      await store.setLevel(MusicLevel.quiet);
      final again = await MusicStore(store.dir, player: player).read();
      expect(again.choice, 'still_water');
      expect(again.level, MusicLevel.quiet);
      expect(store.sources(again), ['builtin:still_water']);
      expect(store.sources(again.copyWith(choice: allBuiltIn)), [
        'builtin:first_light',
        'builtin:still_water',
        'builtin:evening_glow',
      ]);
    });

    test('plays one song by itself and several in turn', () async {
      final a = await store.add('Rain_song.mp3', song('a'));
      expect(a.name, 'Rain song');
      expect((await store.read()).choice, a.id);
      final b = await store.add('../../Second.MP3', song('b'));
      expect(b.name, 'Second');
      final music = await store.read();
      expect(music.choice, allMine);
      expect(store.sources(music), [
        for (final t in [a, b]) '${store.dir.path}/${t.id}.mp3',
      ]);
      expect(await store.file(a).length(), 5000);
      // The same song again takes its new name and no more space.
      final same = await store.add('Rain.mp3', song('a'));
      expect(same.id, a.id);
      expect((await store.read()).tracks.map((t) => t.name), [
        'Second',
        'Rain',
      ]);
      expect(files(), hasLength(3));
    });

    test('forgets a removed song, its file and a choice of it', () async {
      final a = await store.add('a.mp3', song('a'));
      final b = await store.add('b.mp3', song('b'));
      await store.choose(a.id);
      final left = await store.remove(a.id);
      expect(left.on, isFalse);
      expect(left.tracks, [b]);
      expect(await store.file(a).exists(), isFalse);
      await store.choose(allMine);
      expect((await store.remove(b.id)).on, isFalse);
      expect(files(), ['music.json']);
    });

    test('a refused or interrupted song leaves nothing behind', () async {
      final kept = await store.add('kept.mp3', song('kept'));
      final before = files();
      Future<void> refused(Stream<List<int>> data, MusicRefusal why) =>
          expectLater(
            store.add('x.mp3', data),
            throwsA(isA<MusicRefused>().having((e) => e.reason, 'reason', why)),
          );
      await refused(
        Stream.value(utf8.encode('<html>not a song</html>')),
        MusicRefusal.unreadable,
      );
      await refused(const Stream.empty(), MusicRefusal.unreadable);
      player.plays = false;
      await refused(song('broken'), MusicRefusal.unreadable);
      player.plays = true;
      var read = 0;
      await refused(() async* {
        yield* song('long');
        final block = List.filled(8 * 1024 * 1024, 1);
        for (var i = 0; i < 9; i++) {
          read++;
          yield block;
        }
      }(), MusicRefusal.tooLarge);
      expect(read, 9, reason: 'the phone must hear why, not lose its line');
      await expectLater(
        store.add('cut.mp3', () async* {
          yield* song('cut');
          throw const SocketException('gone');
        }()),
        throwsA(isA<SocketException>()),
      );
      expect(files(), before);
      expect((await store.read()).tracks, [kept]);
      expect((await store.add('after.mp3', song('after'))).name, 'after');
    });

    test('holds a limited number of songs', () async {
      for (var i = 0; i < maxTracks; i++) {
        await store.add('$i.mp3', song('$i', size: 100));
      }
      await expectLater(
        store.add('more.mp3', song('more')),
        throwsA(isA<MusicRefused>()),
      );
    });

    test(
      'a damaged list or a missing file never stops the slideshow',
      () async {
        final a = await store.add('a.mp3', song('a'));
        await store.file(a).delete();
        expect((await store.read()).on, isFalse);
        for (final bad in ['{', '[]', '{"tracks":[{"id":3}]}', '{}']) {
          await File('${store.dir.path}/music.json').writeAsString(bad);
          expect((await store.read()).on, isFalse, reason: bad);
        }
        await store.choose('first_light');
        expect((await store.read()).on, isTrue);
      },
    );

    test('knows music by its content', () {
      List<int> head(String text) => ascii.encode(text.padRight(12));
      expect(musicType(head('ID3')), 'mp3');
      expect(musicType([0xff, 0xfb, ...List.filled(10, 0)]), 'mp3');
      expect(musicType([0xff, 0xf1, ...List.filled(10, 0)]), 'aac');
      expect(musicType(head('RIFF1234WAVE')), 'wav');
      expect(musicType(head('RIFF1234AVI ')), isNull);
      expect(musicType(head('fLaC')), 'flac');
      expect(musicType(head('OggS')), 'ogg');
      expect(musicType([0, 0, 0, 32, ...ascii.encode('ftypM4A ')]), 'm4a');
      expect(musicType([0, 0, 0, 32, ...ascii.encode('ftypM4P ')]), isNull);
      expect(musicType([0xff, 0xd8, ...List.filled(10, 0)]), isNull);
      expect(musicType([1, 2]), isNull);
    });

    test('names stay short and readable', () {
      expect(trackName('C:\\Music\\01 - Été.m4a'), '01 - Été');
      expect(trackName('\u202egnp.mp3'), 'gnp');
      expect(trackName('.mp3'), 'My music');
      expect(trackName('🎵' * 200).runes, hasLength(80));
    });
  });

  group('upload', () {
    late Receiver server;
    late List<(String, int)> heard;
    late int answer;
    setUp(() async {
      heard = [];
      answer = 201;
      server = await HttpOverrides.runWithHttpOverrides(
        () => Receiver.open(
          'page',
          (_, _) async => true,
          loopback: InternetAddress.loopbackIPv4,
          receiveMusic: (name, data) async {
            heard.add((name, await data.fold(0, (n, b) => n + b.length)));
            return answer;
          },
        ),
        _Real(),
      );
    });
    tearDown(() => server.close());

    Future<int> send(List<int> body, {String? key, String? name}) =>
        HttpOverrides.runWithHttpOverrides(() async {
          final client = HttpClient();
          try {
            final link = Uri.parse(server.link);
            final request = await client.postUrl(link.resolve('/music'));
            request.headers
              ..set('Authorization', 'Bearer ${key ?? link.fragment}')
              ..set('X-Name', Uri.encodeComponent(name ?? 'song.mp3'));
            request.contentLength = body.length;
            request.add(body);
            final reply = await request.close();
            await reply.drain<void>();
            return reply.statusCode;
          } finally {
            client.close(force: true);
          }
        }, _Real());

    test('takes a song with its name, and only with the key', () async {
      expect(await send(List.filled(300000, 1), name: 'Été 🎵.mp3'), 201);
      expect(heard, [('Été 🎵.mp3', 300000)]);
      expect(await send([1], key: 'wrong'), 403);
      expect(heard, hasLength(1));
    });

    test('passes on why a song was refused', () async {
      for (final code in [409, 413, 415, 507]) {
        answer = code;
        expect(await send([1, 2, 3]), code);
      }
    });

    test('a sync key cannot add music', () async {
      server.share((_, _) async => Uint8List(0));
      final key = Uri.parse(server.syncLink!).fragment;
      expect(await send([1], key: key), 403);
    });
  });

  group('slideshow', () {
    late FakePlayer player;
    setUp(() => player = FakePlayer());

    Future<void> show(
      WidgetTester tester, {
      Music music = const Music(choice: 'first_light'),
      Board board = Board.demo,
      Future<String> Function()? refresh,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(dark: true),
          home: Player(
            board: board,
            store: NoCards(),
            refresh: refresh,
            music: MemoryMusic(music, player: player),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    testWidgets('music follows play, pause, the ↑ key and exit', (
      tester,
    ) async {
      await show(tester);
      expect(player.log, ['play builtin:first_light']);
      expect(player.volume, MusicLevel.medium.volume);
      expect(find.textContaining('↑ Music off'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      expect(player.log.last, 'pause');
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      expect(player.log.last, startsWith('play'));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      expect(player.log.last, 'pause');
      await tester.pump();
      expect(find.text('Music off'), findsOneWidget);
      // Still off after a pause, and the cards keep moving without it.
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      expect(player.log.last, 'pause');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      expect(player.log.last, startsWith('play'));
      await tester.pumpWidget(const SizedBox());
      expect(player.log.last, 'stop');
    });

    testWidgets('music pauses behind another app and comes back', (
      tester,
    ) async {
      await show(tester);
      final app = tester.binding;
      app.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(player.log.last, 'pause');
      app.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(player.log.last, startsWith('play'));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('no cards, or no choice, means no music', (tester) async {
      await show(tester, board: const Board([]));
      expect(player.log.where((l) => l.startsWith('play')), isEmpty);
      await tester.pumpWidget(const SizedBox());
      player.log.clear();
      await show(tester, music: const Music());
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      expect(find.textContaining('Music'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      expect(player.log, isEmpty);
    });

    testWidgets('↑ still refreshes a board from Drive', (tester) async {
      var checks = 0;
      await show(
        tester,
        refresh: () async {
          checks++;
          return 'Ready';
        },
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(checks, 1);
      expect(player.log.last, startsWith('play'));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      expect(player.log.last, 'pause');
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('choosing', () {
    late FakePlayer player;
    late MemoryMusic store;
    bool? result;
    Future<void> open(WidgetTester tester, Music music) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(960, 540);
      addTearDown(tester.view.reset);
      player = FakePlayer();
      store = MemoryMusic(music, player: player);
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(dark: true),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await Navigator.push(
                context,
                MaterialPageRoute<bool>(builder: (_) => MusicScreen(store)),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('each choice plays at once and stops on leaving', (
      tester,
    ) async {
      await open(tester, const Music());
      expect(player.log, isEmpty);
      await tester.tap(find.text('First light'));
      await tester.pumpAndSettle();
      expect(player.log.last, 'play builtin:first_light');
      await tester.tap(find.text('Quiet'));
      await tester.pumpAndSettle();
      expect(player.volume, MusicLevel.quiet.volume);
      expect(store.music.choice, 'first_light');
      await tester.tap(find.text('No music'));
      await tester.pumpAndSettle();
      expect(player.log.last, 'stop');
      expect(store.music.on, isFalse);
      player.log.clear();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(player.log, ['stop']);
      expect(result, isNull);
    });

    testWidgets('songs from the phone can play in turn and be removed', (
      tester,
    ) async {
      await open(tester, const Music(choice: 'a', tracks: [mine, other]));
      await tester.scrollUntilVisible(find.text('Another'), 80);
      await tester.ensureVisible(find.text('All of yours in turn'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All of yours in turn'));
      await tester.pumpAndSettle();
      expect(player.log.last, 'play a.mp3 b.m4a');
      await tester.ensureVisible(find.byTooltip('Remove My song'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Remove My song'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(find.text('My song'), findsNothing);
      expect(player.log.last, 'play b.m4a');
    });

    testWidgets('the remote reaches every choice from the first one', (
      tester,
    ) async {
      await open(tester, const Music(choice: 'first_light', tracks: [mine]));
      String? focused() => FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<ListTile>()
          ?.key
          ?.toString();
      expect(focused(), contains('first_light'));
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      final seen = <String?>{};
      for (var i = 0; i < 5; i++) {
        seen.add(focused());
        await press(LogicalKeyboardKey.arrowDown);
      }
      expect(seen, hasLength(4), reason: '$seen');
      await press(LogicalKeyboardKey.select);
      expect(store.music.choice, allBuiltIn);
      expect(focused(), contains(allBuiltIn), reason: 'keeps its place');
      for (var i = 0; i < 4; i++) {
        await press(LogicalKeyboardKey.arrowUp);
      }
      expect(focused(), contains('music-a'));
      await press(LogicalKeyboardKey.select);
      expect(player.log.last, 'play a.mp3');
      expect(focused(), contains('music-a'));
      for (var i = 0; i < 3; i++) {
        await press(LogicalKeyboardKey.arrowUp);
      }
      expect(focused(), isNot(contains('music-')));
    });

    testWidgets('a long list opens at the song that plays now', (tester) async {
      final many = [
        for (var i = 0; i < maxTracks; i++)
          (id: 'song$i', type: 'mp3', name: 'Song $i'),
      ];
      await open(tester, Music(choice: 'song20', tracks: many));
      final tile = tester.getRect(find.text('Song 20'));
      expect(tile.top, greaterThan(60));
      expect(tile.bottom, lessThan(540));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(player.log.last, 'play song21.mp3');
    });

    testWidgets('adding from a phone hands over to the code screen', (
      tester,
    ) async {
      await open(tester, const Music());
      await tester.tap(find.text('Add from phone'));
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });
  });

  for (final demo in [true, false]) {
    testWidgets('the TV home fits one screen, ${demo ? 'demo' : 'own'} board', (
      tester,
    ) async {
      for (final (name, file) in [
        ('DM Sans', 'DMSans'),
        ('DM Serif', 'DMSerifDisplay'),
      ]) {
        await (FontLoader(
          name,
        )..addFont(rootBundle.load('assets/$file.ttf'))).load();
      }
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(960, 540);
      addTearDown(tester.view.reset);
      Future<void> until(String text) async {
        for (var i = 0; i < 100 && find.text(text).evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      await tester.pumpWidget(
        GlassApp(
          store: NoCards(),
          initial: demo
              ? Board.demo
              : const Board([Slide(id: 'one', text: 'One')]),
          tv: true,
        ),
      );
      await until('Music');
      await tester.pumpAndSettle();
      final hint = tester.getRect(find.textContaining('Pause / play'));
      expect(hint.bottom, lessThanOrEqualTo(540));
      final rows = {
        for (final label in [
          demo ? 'Play demo' : 'Play',
          'Music',
          'Manage',
          'Add from phone',
          'Pair a phone',
          'Autoplay off',
          'TV startup',
        ])
          tester.getRect(find.text(label)).top.round(),
      };
      expect(rows, hasLength(3));
      await tester.tap(find.text('Music'));
      await until('No music');
      expect(find.text('Still water'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }
}

class _Real extends HttpOverrides {}
