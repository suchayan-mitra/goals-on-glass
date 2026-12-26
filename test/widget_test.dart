import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:goals_on_glass/goals_on_glass.dart';
import 'package:goals_on_glass/ui/art.dart';
import 'package:goals_on_glass/ui/library.dart';
import 'package:goals_on_glass/ui/player.dart';
import 'package:goals_on_glass/ui/startup.dart';

class MemoryStore extends BoardStore {
  MemoryStore() : super(Directory('build/empty-ui-store'));
  Board? last;
  @override
  Future<void> save(Board board) async {
    last = board;
  }

  @override
  Future<Board?> load() async => last;
}

const capture = bool.fromEnvironment('CAPTURE');
final root = GlobalKey();
Future<void> mount(WidgetTester tester, Widget child, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(RepaintBoundary(key: root, child: child));
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 120));
  });
  await tester.pumpAndSettle();
}

Future<void> snapshot(WidgetTester tester, String name) async {
  if (!capture) return;
  await tester.runAsync(() async {
    final boundary =
        root.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('docs/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Keep layout metrics identical in checks and screenshot runs.
  setUpAll(() async {
    for (final (family, file) in [
      ('DM Sans', 'assets/DMSans.ttf'),
      ('DM Serif', 'assets/DMSerifDisplay.ttf'),
      ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
    ]) {
      final loader = FontLoader(family)..addFont(rootBundle.load(file));
      await loader.load();
    }
  });
  testWidgets('phone creates a styled text card and previews it offline', (
    tester,
  ) async {
    final store = MemoryStore();
    await mount(tester, GlassApp(store: store), const Size(390, 844));
    expect(find.text('My board'), findsOneWidget);
    await snapshot(tester, 'phone');
    await tester.tap(find.text('Text').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).first,
      'Practice for ten minutes.',
    );
    await tester.tap(find.byKey(const ValueKey(Palette.cobalt)));
    await tester.pumpAndSettle();
    await snapshot(tester, 'edit');
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    // The samples make way for the first own card.
    expect(store.last!.cards, hasLength(1));
    expect(store.last!.cards.last.text, 'Practice for ten minutes.');
    expect(store.last!.cards.last.palette, Palette.cobalt);
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(find.byType(Player), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(Player), findsNothing);
  });
  testWidgets('TV home can open without a phone or credentials', (
    tester,
  ) async {
    await mount(
      tester,
      GlassApp(store: MemoryStore(), tv: true),
      const Size(960, 540),
    );
    expect(find.text('Add from phone'), findsOneWidget);
    expect(find.text('Connect Drive'), findsNothing);
    await snapshot(tester, 'television');
    await tester.tap(find.text('Manage'));
    await tester.pumpAndSettle();
    expect(find.text('New text card'), findsOneWidget);
    await tester.tap(find.text('Clear board'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear board').last);
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsNothing);
  });
  testWidgets('a new interval does not turn the samples into own cards', (
    tester,
  ) async {
    final store = MemoryStore();
    await mount(
      tester,
      GlassApp(
        store: store,
        tv: true,
        initial: Board(Board.demo.cards, seconds: 3),
      ),
      const Size(960, 540),
    );
    expect(find.text('Play demo'), findsOneWidget);
    await tester.tap(find.text('Manage'));
    await tester.pumpAndSettle();
    // The remote's first OK opens the list of times.
    await tester.tap(find.text('Playback'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    await tester.tap(find.text('5 seconds').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save settings'));
    await tester.pumpAndSettle();
    expect(store.last!.isSample, isTrue);
    await tester.tap(find.text('New text card'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'My own card');
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(store.last!.cards.single.text, 'My own card');
    expect(store.last!.seconds, 5);
  });
  testWidgets('TV autoplay opens playback only with an eligible card', (
    tester,
  ) async {
    final folder = Directory.systemTemp.createTempSync('gog-autoplay-');
    addTearDown(() => folder.deleteSync(recursive: true));
    File('${folder.path}/autoplay').writeAsStringSync('on');
    final store = BoardStore(folder);
    await mount(tester, GlassApp(store: store, tv: true), const Size(960, 540));
    expect(find.byType(Player), findsOneWidget);
    expect(find.byTooltip('Pause'), findsNothing);
    expect(find.text('1 / 4'), findsNothing);
    expect(find.text('TV startup'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.text('Autoplay on'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byType(Player), findsOneWidget);
    expect(find.byTooltip('Pause'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('TV startup'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await mount(
      tester,
      GlassApp(store: store, tv: true, initial: const Board([])),
      const Size(960, 540),
    );
    expect(find.byType(Player), findsNothing);
    expect(find.text('Add from phone'), findsOneWidget);
  });
  testWidgets(
    'choosing Home requires Autoplay and confirmation, and is reversible',
    (tester) async {
      final calls = <String>[];
      var state = 'available';
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(tvDevice, (call) async {
        if (call.method == 'homeState') return state;
        calls.add(call.method);
        if (call.method == 'chooseHome') state = 'selected';
        if (call.method == 'removeHome') state = 'available';
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(tvDevice, null));
      final folder = Directory.systemTemp.createTempSync('gog-home-');
      addTearDown(() => folder.deleteSync(recursive: true));
      await mount(
        tester,
        GlassApp(store: BoardStore(folder), tv: true),
        const Size(960, 540),
      );
      Future<void> press(String name) async {
        await tester.tap(find.text(name));
        await tester.pumpAndSettle();
      }

      await press('TV startup');
      expect(find.text('Choose Home app'), findsNothing);
      await press('Done');
      await tester.tap(find.text('Autoplay off'));
      for (
        var i = 0;
        i < 60 && find.text('Autoplay on').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pumpAndSettle();
      }
      expect(find.text('Autoplay on'), findsOneWidget);
      expect(File('${folder.path}/autoplay').existsSync(), isTrue);
      await press('TV startup');
      await snapshot(tester, 'startup');
      await press('Choose Home app');
      await press('Cancel');
      expect(calls, isEmpty);
      await press('Choose Home app');
      await press('Continue');
      expect(calls, ['chooseHome']);
      expect(find.text('Android settings'), findsOneWidget);
      await press('Remove Home option');
      expect(calls, ['chooseHome', 'removeHome']);
      expect(find.text('Remove Home option'), findsNothing);
      await press('Done');
      expect(find.text('Autoplay on'), findsOneWidget);
    },
  );

  testWidgets('idle settings do not require autoplay or change Home', (
    tester,
  ) async {
    final calls = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tvDevice, (call) async {
      if (call.method == 'homeState') return 'unavailable';
      calls.add(call.method);
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(tvDevice, null));
    await mount(
      tester,
      GlassApp(store: MemoryStore(), tv: true),
      const Size(960, 540),
    );
    await tester.tap(find.text('TV startup'));
    await tester.pumpAndSettle();
    final settings = find.text('Screensaver settings');
    await tester.ensureVisible(settings);
    await tester.pumpAndSettle();
    await tester.tap(settings);
    await tester.pumpAndSettle();
    expect(calls, ['dreamSettings']);
    expect(find.textContaining('No screensaver picker'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Autoplay off'), findsOneWidget);
  });
  testWidgets('an unsupported Home picker leaves TV controls usable', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tvDevice, (call) async => 'unavailable');
    addTearDown(() => messenger.setMockMethodCallHandler(tvDevice, null));
    await mount(
      tester,
      GlassApp(store: MemoryStore(), tv: true),
      const Size(960, 540),
    );
    await tester.tap(find.text('TV startup'));
    await tester.pumpAndSettle();
    expect(find.textContaining('does not offer Home'), findsOneWidget);
    expect(find.text('Choose Home app'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Play demo'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Pause'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('TV startup'), findsOneWidget);
  });
  testWidgets('D-pad pauses, navigates, refreshes and resumes playback', (
    tester,
  ) async {
    var checks = 0;
    await mount(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: appTheme(dark: true),
        home: Player(
          board: Board.demo,
          store: MemoryStore(),
          refresh: () async {
            checks++;
            return 'Ready';
          },
        ),
      ),
      const Size(960, 540),
    );
    await tester.pump(const Duration(seconds: 5));
    await snapshot(tester, 'slideshow');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(seconds: 32));
    expect(find.text('1 / 4'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('2 / 4'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(checks, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(seconds: 5));
    await snapshot(tester, 'quote');
    await tester.pump(const Duration(seconds: 26));
    await tester.pumpAndSettle();
    expect(tester.widget<Artwork>(find.byType(Artwork)).slide.id, 'earthrise');
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'a single flashcard reveals halfway, pauses and repeats at its own speed',
    (tester) async {
      const board = Board([
        Slide(id: 'q', text: 'Q', answer: 'A', seconds: 10),
      ]);
      await mount(
        tester,
        MaterialApp(
          theme: appTheme(),
          home: Player(board: board, store: MemoryStore()),
        ),
        const Size(960, 540),
      );
      bool showing() => tester.widget<Artwork>(find.byType(Artwork)).reveal;
      expect(showing(), isFalse);
      await tester.pump(const Duration(seconds: 5));
      expect(showing(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(seconds: 7));
      expect(showing(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(seconds: 5));
      expect(showing(), isFalse);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'local send starts with no selected cards and requires a TV link',
    (tester) async {
      await mount(
        tester,
        GlassApp(
          store: MemoryStore(),
          initial: const Board([
            Slide(id: 'x', text: 'Chosen', answer: 'Help'),
          ]),
        ),
        const Size(375, 812),
      );
      await tester.tap(find.text('Send to TV'));
      await tester.pumpAndSettle();
      expect(find.text('Send 0 cards'), findsOneWidget);
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tester.enterText(
        find.byType(TextField),
        'http://192.168.1.3:3387/#${newId()}',
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNotNull,
      );
      expect(find.text('Send 1 card'), findsOneWidget);
    },
  );
  testWidgets(
    'completed actions stay editable and leave the slideshow until reopened',
    (tester) async {
      final store = MemoryStore();
      await mount(
        tester,
        GlassApp(
          store: store,
          initial: const Board([
            Slide(id: 'action', text: 'Walk', completed: false),
          ]),
        ),
        const Size(390, 844),
      );
      for (final label in ['Mark as done', 'Reopen action']) {
        await tester.tap(find.byTooltip('Card actions'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        final saved = Board.decode(store.last!.encode());
        expect(saved.cards.single.completed, label == 'Mark as done');
        expect(
          saved.active(DateTime.now()),
          hasLength(label == 'Mark as done' ? 0 : 1),
        );
      }
    },
  );
  testWidgets('narrow handsets and empty boards stay usable', (tester) async {
    await mount(
      tester,
      GlassApp(store: MemoryStore(), initial: const Board([])),
      const Size(320, 640),
    );
    expect(find.text('Start with one goal.'), findsOneWidget);
    await tester.tap(find.byTooltip('Playback settings'));
    await tester.pumpAndSettle();
    expect(find.text('Save settings'), findsOneWidget);
  });

  testWidgets('the main phone button sends to the TV, with or without Drive', (
    tester,
  ) async {
    for (final drive in [false, true]) {
      LibraryAction? chosen;
      Library library(Board board) => Library(
        board: board,
        store: MemoryStore(),
        action: (action, _) => chosen = action,
        reorder: (_, _) {},
        busy: false,
        driveEnabled: drive,
        status: 'On device',
      );
      await mount(
        tester,
        MaterialApp(theme: appTheme(), home: library(Board.demo)),
        const Size(390, 844),
      );
      expect(
        find.byTooltip('Google Drive'),
        drive ? findsOneWidget : findsNothing,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Send to TV'));
      expect(chosen, LibraryAction.send);
      await tester.pumpWidget(
        MaterialApp(theme: appTheme(), home: library(const Board([]))),
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Send to TV'),
            )
            .onPressed,
        isNotNull,
        reason: 'A new phone pairs before it has a card.',
      );
    }
  });

  testWidgets('clearing says what happens to camera photos and the TV', (
    tester,
  ) async {
    final store = MemoryStore();
    await mount(
      tester,
      GlassApp(
        store: store,
        initial: Board([
          Slide(id: 'shot', image: 'a' * 64),
          const Slide(id: 'note', text: 'Words'),
        ]),
      ),
      const Size(390, 844),
    );
    await tester.tap(find.byTooltip('Board actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear board'));
    await tester.pumpAndSettle();
    expect(find.textContaining('removes all 2 cards'), findsOneWidget);
    expect(find.textContaining('camera button is saved only'), findsOneWidget);
    expect(find.textContaining('The next sync asks'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(store.last, isNull);
    // A text card has no photo to warn about.
    await tester.tap(find.byTooltip('Card actions').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove card'));
    await tester.pumpAndSettle();
    expect(find.textContaining('camera button'), findsNothing);
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(store.last!.cards.single.id, 'shot');
  });
}
