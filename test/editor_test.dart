import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:goals_on_glass/data/auto_sync.dart';
import 'package:goals_on_glass/data/pairing.dart';
import 'package:goals_on_glass/data/local_share.dart';
import 'package:goals_on_glass/data/unfinished.dart';
import 'package:goals_on_glass/goals_on_glass.dart';
import 'package:goals_on_glass/ui/art.dart';
import 'package:goals_on_glass/ui/editor.dart';
import 'package:goals_on_glass/ui/recover.dart';
import 'package:goals_on_glass/ui/send.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

class _Picker extends ImagePickerPlatform {
  _Picker(this.files, {this.ready});
  final List<XFile> files;

  /// The system may need a while to prepare the chosen photos.
  final Completer<void>? ready;
  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async {
    await ready?.future;
    return files;
  }
}

PairedTv _paired() => PairedTv(
  display: newId(),
  phone: newId(),
  host: '10.0.0.2',
  port: 2222,
  fingerprint: digest([1]),
  paired: '2026-12-24',
  ready: true,
);

class _RecordingStore extends BoardStore {
  _RecordingStore(super.dir);
  final writes = <String>[];
  @override
  Future<void> save(Board board) async {
    writes.add('board');
  }
}

class _Record extends PairedTvFile {
  _Record(this.store) : super(store);
  final _RecordingStore store;
  PairedTv value = _paired();
  Completer<void>? opening;
  @override
  Future<PairedTv?> read() async {
    await opening?.future;
    return value;
  }

  @override
  Future<PairedTv?> update(PairedTv? Function(PairedTv?) change) async {
    final next = change(value)!;
    store.writes.add(next.shown.length > value.shown.length ? 'on' : 'off');
    return value = next;
  }
}

class _Service extends AutoSync {
  _Service(super.store, {required super.record});
  int attempts = 0;
  @override
  Future<void> run({
    AskTvRemoval? ask,
    SyncProgress? progress,
    bool search = false,
  }) async {
    attempts++;
  }
}

void main() {
  late Directory tmp;
  late BoardStore store;
  final host = GlobalKey<NavigatorState>();
  const paths = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('gog-editor-');
    store = BoardStore(Directory('${tmp.path}/goals-on-glass'));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, (_) async => tmp.path);
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, null);
    await tmp.delete(recursive: true);
  });

  /// Let real file and image work finish between frames. A busy machine needs
  /// more of them.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    final real = Stopwatch()..start();
    while (!done() && real.elapsed < const Duration(seconds: 20)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(done(), isTrue);
  }

  bool shown(Finder finder) => finder.evaluate().isNotEmpty;

  Future<void> hostApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: host,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => openGoalsOnGlass(context),
              child: const Text('Vision board'),
            ),
          ),
        ),
      ),
    );
  }

  Future<List<XFile>> photos(WidgetTester tester, int count) async =>
      (await tester.runAsync(() async {
        final files = <XFile>[];
        for (var i = 0; i < count; i++) {
          final recorder = ui.PictureRecorder();
          Canvas(recorder).drawColor(Color(0xff000000 + i * 40), BlendMode.src);
          final image = await recorder.endRecording().toImage(320, 240);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File('${tmp.path}/picked-$i.png');
          await file.writeAsBytes(data!.buffer.asUint8List());
          files.add(XFile(file.path));
        }
        return files;
      }))!;

  Future<Board?> saved(WidgetTester tester) =>
      tester.runAsync<Board?>(store.load);

  testWidgets(
    'typed and photo defaults, ordered saves and a two second debounce',
    (tester) async {
      final memory = _RecordingStore(store.dir);
      final record = _Record(memory);
      final service = _Service(memory, record: record);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 1000);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Home(
            store: memory,
            initial: const Board([]),
            tv: false,
            sync: service,
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }

      bool on() => tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, 'Show on TV'),
          )
          .value;
      await tap('Text');
      expect(on(), isTrue);
      expect(find.text('Off keeps this card off your TV.'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, 'One');
      await tester.pump();
      await tap('Add');
      expect(memory.writes, ['board', 'on']);
      expect(service.attempts, 1);
      await tester.pump(const Duration(seconds: 2));
      expect(service.attempts, 2);
      memory.writes.clear();
      await tap('One');
      expect(on(), isTrue);
      await tap('Show on TV');
      await tester.enterText(find.byType(TextField).first, 'New words');
      await tester.pump();
      await tap('Save');
      expect(memory.writes, ['off', 'board']);
      memory.writes.clear();
      await tap('New words');
      expect(on(), isFalse);
      await tap('Show on TV');
      await tap('Save');
      expect(memory.writes, ['board', 'on']);
      memory.writes.clear();
      ImagePickerPlatform.instance = _Picker(await photos(tester, 1));
      await tap('Photos');
      await until(tester, () => !shown(find.text('Working…')));
      expect(memory.writes, ['board', 'on']);
      await tap('Photograph');
      expect(on(), isTrue);
    },
  );

  testWidgets(
    'shown badge, card menu and removal warnings follow the selection',
    (tester) async {
      final memory = _RecordingStore(store.dir);
      final record = _Record(memory);
      final service = _Service(memory, record: record);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 1000);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Home(
            store: memory,
            initial: const Board([Slide(id: 'a', text: 'Only card')]),
            tv: false,
            sync: service,
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder button) async {
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      final menu = find.byTooltip('Card actions');
      final badge = find.byWidgetPredicate(
        (w) => w is Icon && w.semanticLabel == 'On your TV',
      );
      await tap(menu);
      await tap(find.text('Show on TV'));
      expect(record.value.shown, {'a'});
      expect(badge, findsOneWidget);
      await tap(menu);
      await tap(find.text('Remove card'));
      expect(find.textContaining('It goes from your TV too.'), findsOneWidget);
      await tap(find.text('Cancel'));
      await tap(find.byTooltip('Board actions'));
      await tap(find.text('Clear board'));
      expect(
        find.textContaining('Cards shown on your TV go from there too.'),
        findsOneWidget,
      );
      await tap(find.text('Cancel'));
      await tap(menu);
      await tap(find.text('Take off TV'));
      expect(record.value.shown, isEmpty);
      expect(badge, findsNothing);
    },
  );

  testWidgets(
    'opening a card before the first record read still shows its switch',
    (tester) async {
      final memory = _RecordingStore(store.dir);
      final record = _Record(memory)..opening = Completer<void>();
      final service = _Service(memory, record: record);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 1000);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Home(
            store: memory,
            initial: const Board([Slide(id: 'a', text: 'Only card')]),
            tv: false,
            sync: service,
          ),
        ),
      );
      await tester.tap(find.text('Text').first);
      await tester.pump();
      record.opening!.complete();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SwitchListTile>(
              find.widgetWithText(SwitchListTile, 'Show on TV'),
            )
            .value,
        isTrue,
      );
    },
  );

  testWidgets(
    'host words start private and foreground checks skip an open editor',
    (tester) async {
      const storage = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      var reads = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(storage, (
        call,
      ) async {
        reads++;
        return null;
      });
      await tester.runAsync(syncBoardWithTv);
      final record = PairedTvFile(store);
      await tester.runAsync(() => record.update((_) => _paired()));
      await tester.runAsync(syncBoardWithTv);
      expect(reads, 0);
      await tester.runAsync(() async {
        await store.save(const Board([Slide(id: 'a', text: 'Existing')]));
        await record.update((v) => v!.copyWith(shown: {'a'}));
      });
      await tester.runAsync(syncBoardWithTv);
      expect(reads, 1);
      await hostApp(tester);
      final context = tester.element(find.text('Vision board'));
      unawaited(openGoalsOnGlass(context, selectedText: 'From host'));
      await until(tester, () => shown(find.byType(CardEditor)));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SwitchListTile>(
              find.widgetWithText(SwitchListTile, 'Show on TV'),
            )
            .value,
        isFalse,
      );
      await tester.runAsync(syncBoardWithTv);
      expect(reads, 1);
      await tester.tap(find.text('Add'));
      await until(tester, () => shown(find.text('My board')));
      await tester.pumpAndSettle();
      await until(tester, () => reads == 2);
      expect((await tester.runAsync(record.read))!.shown, {'a'});
    },
  );

  testWidgets('Back waits for photos that are still being added', (
    tester,
  ) async {
    ImagePickerPlatform.instance = _Picker(await photos(tester, 6));
    await tester.runAsync(
      () => store.save(const Board([Slide(id: 'old', text: 'Earlier')])),
    );
    await hostApp(tester);
    await tester.tap(find.text('Vision board'));
    await until(tester, () => shown(find.text('My board')));
    await tester.tap(find.text('Photos'));
    await tester.pump();
    await tester.pump();
    expect(Unfinished.any, isTrue);
    await tester.tap(find.byType(BackButton));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('My board'), findsOneWidget);
    expect(find.textContaining('Still saving'), findsWidgets);
    await until(tester, () => !Unfinished.any);
    await tester.pumpAndSettle();
    expect((await saved(tester))!.cards, hasLength(7));
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('My board'), findsNothing);
  });

  testWidgets('Back waits while the system prepares the chosen photos', (
    tester,
  ) async {
    final ready = Completer<void>();
    ImagePickerPlatform.instance = _Picker(
      await photos(tester, 2),
      ready: ready,
    );
    await hostApp(tester);
    await tester.tap(find.text('Vision board'));
    await until(tester, () => shown(find.text('My board')));
    await tester.tap(find.text('Photos'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byType(BackButton));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('My board'), findsOneWidget);
    ready.complete();
    await tester.pump();
    await until(tester, () => !Unfinished.any && !shown(find.text('Working…')));
    expect((await saved(tester))!.cards, hasLength(2));
  });

  testWidgets('photos chosen before a notification still arrive', (
    tester,
  ) async {
    final ready = Completer<void>();
    ImagePickerPlatform.instance = _Picker(
      await photos(tester, 2),
      ready: ready,
    );
    await tester.runAsync(
      () => store.save(const Board([Slide(id: 'old', text: 'Earlier')])),
    );
    await hostApp(tester);
    await tester.tap(find.text('Vision board'));
    await until(tester, () => shown(find.text('My board')));
    await tester.tap(find.text('Photos'));
    await tester.pump(const Duration(milliseconds: 100));
    // A notification in the host app does this.
    host.currentState!.popUntil((route) => route.isFirst);
    await tester.pumpAndSettle();
    expect(find.text('My board'), findsNothing);
    // They join the board as it is saved by then, never an older copy.
    const newer = Board([
      Slide(id: 'old', text: 'Earlier'),
      Slide(id: 'new', text: 'Written since'),
    ]);
    await tester.runAsync(() => store.save(newer));
    // Opening the board again waits for them, unless the user would rather not.
    await tester.tap(find.text('Vision board'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Finishing your last change…'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Finishing your last change…'), findsNothing);
    expect(find.text('My board'), findsNothing);
    await tester.tap(find.text('Vision board'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Finishing your last change…'), findsOneWidget);
    ready.complete();
    await tester.pump();
    await until(tester, () => shown(find.text('My board')));
    await tester.pumpAndSettle();
    expect(find.text('Finishing your last change…'), findsNothing);
    expect(find.textContaining('4 cards'), findsOneWidget);
    final cards = (await saved(tester))!.cards;
    expect(cards.take(2).map((c) => c.id), ['old', 'new']);
    expect(cards.where((c) => c.isUpload), hasLength(2));
  });

  testWidgets('a host closing the editor mid-import loses no photos', (
    tester,
  ) async {
    ImagePickerPlatform.instance = _Picker(await photos(tester, 6));
    await tester.runAsync(
      () => store.save(const Board([Slide(id: 'old', text: 'Earlier')])),
    );
    await hostApp(tester);
    await tester.tap(find.text('Vision board'));
    await until(tester, () => shown(find.text('My board')));
    await tester.tap(find.text('Photos'));
    await tester.pump();
    await tester.pump();
    // A notification in the host app does this.
    host.currentState!.popUntil((route) => route.isFirst);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('My board'), findsNothing);
    expect(Unfinished.any, isTrue);
    await tester.tap(find.text('Vision board'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Finishing your last change…'), findsOneWidget);
    await until(tester, () => shown(find.text('My board')));
    await tester.pumpAndSettle();
    expect(find.text('Finishing your last change…'), findsNothing);
    expect(find.textContaining('7 cards'), findsOneWidget);
    // Saving from the reopened editor keeps every photo.
    await tester.tap(find.byTooltip('Playback settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shuffle cards'));
    await tester.tap(find.text('Save settings'));
    await until(tester, () => !shown(find.text('Working…')));
    final board = (await saved(tester))!;
    expect(board.shuffle, isTrue);
    expect(board.cards, hasLength(7));
  });

  testWidgets('one unreadable photo does not lose the others', (tester) async {
    final files = await photos(tester, 3);
    await tester.runAsync(
      () => File(files[1].path).writeAsString('Not a picture'),
    );
    ImagePickerPlatform.instance = _Picker(files);
    await hostApp(tester);
    await tester.tap(find.text('Vision board'));
    await until(tester, () => shown(find.text('My board')));
    await tester.tap(find.text('Photos'));
    await until(tester, () => shown(find.textContaining('Added 2 of 3')));
    expect((await saved(tester))!.cards, hasLength(2));
  });

  testWidgets('a double tap opens one editor', (tester) async {
    await hostApp(tester);
    await tester.tap(find.text('Vision board'));
    await tester.tap(find.text('Vision board'));
    await until(tester, () => shown(find.text('My board')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('My board'), findsNothing);
    expect(find.text('Vision board'), findsOneWidget);
  });

  testWidgets('an unreadable board offers a way forward and is kept', (
    tester,
  ) async {
    final damaged = File('${store.dir.path}/board.json');
    await tester.runAsync(() async {
      await store.dir.create(recursive: true);
      await damaged.writeAsString('{"version":9}');
    });
    await hostApp(tester);
    await tester.tap(find.text('Vision board'));
    await until(tester, () => shown(find.text('Start a new board')));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('My board'), findsNothing);
    expect(await tester.runAsync(damaged.readAsString), '{"version":9}');
    await tester.tap(find.text('Vision board'));
    await until(tester, () => shown(find.text('Start a new board')));
    await tester.tap(find.text('Start a new board'));
    await until(tester, () => shown(find.text('My board')));
    final kept = File('${store.dir.path}-unreadable-1/board.json');
    expect(await tester.runAsync(kept.readAsString), '{"version":9}');
  });

  testWidgets('the app itself recovers from an unreadable board', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await store.dir.create(recursive: true);
      await File('${store.dir.path}/board.json').writeAsString('damaged');
    });
    var opened = false;
    await tester.pumpWidget(
      UnreadableBoard(store: store, open: () => opened = true),
    );
    await tester.pump();
    // A TV remote can reach the only button at once.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await until(tester, () => opened);
    expect(await saved(tester), isNull);
  });

  testWidgets('long emoji stop at the size a board accepts', (tester) async {
    Slide? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        navigatorKey: host,
        home: const SizedBox(),
      ),
    );
    host.currentState!
        .push(
          MaterialPageRoute<Slide>(
            builder: (_) =>
                CardEditor(const Slide(id: 'a'), store, isNew: true),
          ),
        )
        .then((value) => result = value);
    await tester.pumpAndSettle();
    const flag = '\u{1F1E8}\u{1F1E6}';
    await tester.enterText(find.byType(TextField).first, flag * 200);
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(result!.text, flag * 150);
    expect(Board.decode(Board([result!]).encode()).cards, hasLength(1));
  });

  testWidgets('a TV remote can leave the text box and add the card', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(1920, 1080);
    addTearDown(tester.view.reset);
    Slide? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(dark: true),
        navigatorKey: host,
        home: const SizedBox(),
      ),
    );
    host.currentState!
        .push(
          MaterialPageRoute<Slide>(
            builder: (_) =>
                CardEditor(const Slide(id: 'a'), store, isNew: true),
          ),
        )
        .then((value) => result = value);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Walk outside');
    await tester.pump();
    // Down leaves at the end of the text. Up returns, then reaches Add.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    bool typing() =>
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<TextField>() !=
        null;
    expect(typing(), isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(typing(), isTrue);
    for (var i = 0; i < 3 && typing(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
    }
    expect(typing(), isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(result?.text, 'Walk outside');
  });

  test('delivery problems say what to do next', () {
    String said(Object e, {bool syncing = false}) =>
        deliveryProblem(e, syncing: syncing);
    expect(said(TvRefused(400)), contains('0.4 or later'));
    expect(said(TvRefused(409)), contains('150 cards'));
    expect(said(TvRefused(409), syncing: true), contains('Review it again'));
    expect(
      said(const TvUnreachable(expired: true)),
      contains('Add from phone'),
    );
    expect(
      said(const TvUnreachable(expired: true), syncing: true),
      contains('Sync with phone'),
    );
    expect(said(const TvUnreachable()), contains('same Wi-Fi'));
    expect(said(const SocketException('Reset')), contains('Send again'));
    expect(
      said(const FormatException('Updated photo needs an explicit send.')),
      contains('new photo'),
    );
  });
}
