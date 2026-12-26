import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:goals_on_glass/data/local_share.dart';
import 'package:goals_on_glass/data/pairing.dart';
import 'package:goals_on_glass/data/receiver.dart';
import 'package:goals_on_glass/data/tv_sync.dart';
import 'package:goals_on_glass/goals_on_glass.dart';
import 'package:goals_on_glass/ui/art.dart';
import 'package:goals_on_glass/ui/send.dart';

/// The phone screen and a TV receiver, over a real local connection.
void main() {
  late Directory tmp;
  late BoardStore phone, tv;
  late Board display;
  late Receiver server;
  var failReceipt = false;
  final nav = GlobalKey<NavigatorState>();

  setUp(() async {
    HttpOverrides.global = null;
    failReceipt = false;
    tmp = await Directory.systemTemp.createTemp('gog-send-');
    phone = BoardStore(Directory('${tmp.path}/phone'));
    tv = BoardStore(Directory('${tmp.path}/tv'));
    display = const Board([Slide(id: 'other', text: 'Already on TV')]);
    await tv.save(display);
    final incoming = IncomingCards(tv, tv.addPhoto);
    server = await Receiver.open(
      '',
      (_, _) async => false,
      loopback: InternetAddress.loopbackIPv4,
      receiveBoard: (route, data) async {
        if (route == '/asset') return incoming.stage(data);
        final next = await incoming.apply(display, data);
        if (next != null) display = next;
        return next != null;
      },
      receipt: () async {
        if (failReceipt) throw const FileSystemException('No receipt');
        return boardReceipt(tv, incoming);
      },
    );
    server.share(SharedTvBoard(tv, () => display, (b) => display = b).handle);
  });
  tearDown(() async {
    await server.close();
    await tmp.delete(recursive: true);
  });

  // Files and connections take real time, and more of it on a busy machine.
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

  Future<bool? Function()> open(
    WidgetTester tester,
    Board board,
    String link,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 1200);
    addTearDown(tester.view.reset);
    bool? result;
    await tester.pumpWidget(
      MaterialApp(theme: appTheme(), navigatorKey: nav, home: const SizedBox()),
    );
    nav.currentState!
        .push(
          MaterialPageRoute<bool>(
            builder: (_) => SendCards(board, phone, parse: _loopback),
          ),
        )
        .then((value) => result = value);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), link);
    await tester.pump();
    return () => result;
  }

  bool shown(String text) => find.textContaining(text).evaluate().isNotEmpty;

  testWidgets('cards that arrive without a link say so, and a retry links', (
    tester,
  ) async {
    const board = Board([Slide(id: 'one', text: 'Original words')]);
    await tester.runAsync(() => phone.save(board));
    failReceipt = true;
    final result = await open(tester, board, server.link);
    await tester.tap(find.text('Select all'));
    await tester.pump();
    await tester.tap(find.text('Send 1 card'));
    await until(tester, () => result() != null || shown('not linked'));
    expect(result(), isNull);
    expect(find.textContaining('The TV has your cards'), findsOneWidget);
    expect(display.cards.last.text, 'Original words');
    failReceipt = false;
    await tester.tap(find.text('Send 1 card'));
    await until(tester, () => result() != null);
    expect(result(), isTrue);
    expect(display.cards, hasLength(2));
    // The link now carries a later edit to the same TV card.
    const edited = Board([Slide(id: 'one', text: 'New words')]);
    final synced = await tester.runAsync(() async {
      await phone.save(edited);
      return TvSync(
        _loopback(server.syncLink!)!,
        phone,
      ).run(edited, approve: (_) async => true);
    });
    expect(display.cards.map((c) => c.text), ['Already on TV', 'New words']);
    expect(synced!.cards.map((c) => c.text), ['New words', 'Already on TV']);
  });

  testWidgets('send, clear, then sync asks before touching the TV', (
    tester,
  ) async {
    const board = Board([
      Slide(id: 'one', text: 'First'),
      Slide(id: 'two', text: 'Second'),
    ]);
    final wakelock = <bool>[];
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (data) async {
        wakelock.add(true);
        return const StandardMessageCodec().encodeMessage(<Object?>[null]);
      },
    );
    await tester.runAsync(() => phone.save(board));
    var result = await open(tester, board, server.link);
    await tester.tap(find.text('Select all'));
    await tester.pump();
    await tester.tap(find.text('Send 2 cards'));
    await tester.pump();
    expect(find.text('Looking for the TV…'), findsOneWidget);
    await until(tester, () => result() != null);
    expect(result(), isTrue);
    expect(wakelock, isNotEmpty);
    expect(display.cards, hasLength(3));

    // The phone board is emptied, then synced.
    await tester.runAsync(() => phone.save(const Board([])));
    result = await open(tester, const Board([]), server.syncLink!);
    await tester.tap(find.text('Review TV sync'));
    await until(tester, () => shown('Delete 2 cards from the TV?'));
    expect(shown('2 of 3 cards on the TV are no longer on this phone'), isTrue);
    await tester.tap(find.text('Cancel sync'));
    await until(tester, () => shown('Sync cancelled'));
    expect(display.cards, hasLength(3));

    await tester.tap(find.text('Review TV sync'));
    await until(tester, () => shown('Delete 2 cards from the TV?'));
    await tester.tap(find.text('Keep them'));
    await until(tester, () => shown('TV · 0 updated, 0 removed'));
    await tester.tap(find.text('Sync now'));
    await until(tester, () => result() != null);
    expect(result(), isFalse);
    expect(display.cards, hasLength(3));
    final back = await tester.runAsync<Board?>(phone.load);
    expect(back!.cards.map((c) => c.id), ['other', 'one', 'two']);
  });

  testWidgets('a code that has ended says so and can be replaced', (
    tester,
  ) async {
    const board = Board([Slide(id: 'one', text: 'First')]);
    final link = server.link;
    await tester.runAsync(server.close);
    await open(tester, board, link);
    await tester.tap(find.text('Select all'));
    await tester.pump();
    await tester.tap(find.text('Send 1 card'));
    await until(tester, () => shown('no longer waiting'));
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
  });

  group('Scan TV code', () {
    const qr = MethodChannel('goals_on_glass/qr');
    void answer(WidgetTester tester, Future<Object?> Function() reply) {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(qr, (call) {
        expect(call.method, 'scan');
        return reply();
      });
      addTearDown(() => messenger.setMockMethodCallHandler(qr, null));
    }

    String pasted(WidgetTester tester) =>
        tester.widget<TextField>(find.byType(TextField)).controller!.text;
    final phones = TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    });
    final android = TargetPlatformVariant.only(TargetPlatform.android);

    testWidgets('reads a pairing code and a send code', (tester) async {
      final pair = PairCode('192.168.1.20', 40000, 'a' * 32, 'b' * 64).text;
      final send = 'http://127.0.0.1:40000/#${'c' * 32}';
      var next = pair;
      answer(tester, () async => next);
      await open(tester, const Board([Slide(id: 'one', text: 'One')]), '');
      await tester.tap(find.text('Scan TV code'));
      await tester.pumpAndSettle();
      expect(pasted(tester), pair);
      expect(shown('Pair with this TV'), isTrue);
      expect(shown('Opening the scanner'), isFalse);
      next = send;
      await tester.tap(find.text('Scan TV code'));
      await tester.pumpAndSettle();
      expect(pasted(tester), send);
      expect(shown('Send 0 cards'), isTrue);
    }, variant: phones);

    testWidgets('refuses another code and never shows it', (tester) async {
      answer(tester, () async => 'https://example.com/other');
      await open(tester, const Board([]), '');
      await tester.tap(find.text('Scan TV code'));
      await tester.pumpAndSettle();
      expect(shown('Scan the code on the TV’s Pair a phone'), isTrue);
      expect(shown('example.com'), isFalse);
      expect(pasted(tester), isEmpty);
    }, variant: phones);

    testWidgets('a refused camera explains how to continue', (tester) async {
      answer(tester, () async => throw PlatformException(code: 'denied'));
      await open(tester, const Board([]), '');
      await tester.tap(find.text('Scan TV code'));
      await tester.pumpAndSettle();
      final onAndroid =
          debugDefaultTargetPlatformOverride == TargetPlatform.android;
      expect(shown('Google Play services has no camera access'), onAndroid);
      expect(shown('Camera access is off for this app'), !onAndroid);
      expect(find.byType(TextField), findsOneWidget);
    }, variant: phones);

    testWidgets('a missing scanner leaves the link field', (tester) async {
      for (final reply in <Future<Object?> Function()>[
        () async => throw PlatformException(code: 'unavailable'),
        () async => throw MissingPluginException(),
      ]) {
        answer(tester, reply);
        await open(tester, const Board([]), '');
        await tester.tap(find.text('Scan TV code'));
        await tester.pumpAndSettle();
        expect(shown('Scanner unavailable'), isTrue);
        expect(find.byType(TextField), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    }, variant: phones);

    testWidgets('says that it is opening, once, and can be cancelled', (
      tester,
    ) async {
      final closed = Completer<Object?>();
      var scans = 0;
      answer(tester, () {
        scans++;
        return closed.future;
      });
      await open(tester, const Board([]), '');
      await tester.tap(find.text('Scan TV code'));
      await tester.pump();
      expect(shown('Opening the scanner'), isTrue);
      await tester.tap(find.text('Scan TV code'));
      await tester.pump();
      expect(scans, 1);
      closed.complete(null);
      await tester.pumpAndSettle();
      expect(shown('Scan cancelled'), isTrue);
      expect(shown('Opening the scanner'), isFalse);
    }, variant: android);

    testWidgets('a late scan leaves a running send alone', (tester) async {
      const board = Board([Slide(id: 'one', text: 'One')]);
      await tester.runAsync(() => phone.save(board));
      final scanned = Completer<Object?>();
      answer(tester, () => scanned.future);
      final result = await open(tester, board, server.link);
      await tester.tap(find.text('Scan TV code'));
      await tester.tap(find.text('Select all'));
      await tester.pump();
      await tester.tap(find.text('Send 1 card'));
      await tester.pump();
      scanned.complete('http://127.0.0.1:40000/#${'c' * 32}');
      await tester.pump();
      expect(pasted(tester), server.link);
      await until(tester, () => result() != null);
      expect(result(), isTrue);
    }, variant: android);

    testWidgets(
      'other systems only paste',
      (tester) async {
        await open(tester, const Board([]), '');
        expect(find.text('Scan TV code'), findsNothing);
        expect(find.byType(TextField), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  });
}

TvLink? _loopback(String text) =>
    TvLink.parse(text, allowLoopbackForTest: true);
