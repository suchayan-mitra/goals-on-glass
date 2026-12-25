import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:goals_on_glass/data/auth.dart';
import 'package:goals_on_glass/data/auto_rules.dart' show stamp;
import 'package:goals_on_glass/data/auto_sync.dart';
import 'package:goals_on_glass/data/pairing.dart';
import 'package:goals_on_glass/data/tv_channel.dart';
import 'package:goals_on_glass/data/tv_host.dart';
import 'package:goals_on_glass/goals_on_glass.dart';
import 'package:goals_on_glass/ui/art.dart';
import 'package:goals_on_glass/ui/manage.dart';
import 'package:goals_on_glass/ui/pair.dart';
import 'package:goals_on_glass/ui/player.dart';
import 'package:goals_on_glass/ui/qr.dart';
import 'package:goals_on_glass/ui/send.dart';
import 'package:goals_on_glass/ui/television.dart';

import 'fixtures/identities.dart';

const a = Slide(id: 'a', text: 'Original');
const b = Slide(id: 'b', text: 'Private draft');
const two = Board([a, b]);
const empty = Board([]);
final paired = PairedTv(
  display: newId(),
  phone: newId(),
  fingerprint: digest([1]),
  host: '10.0.0.2',
  port: 2345,
  paired: '2026-12-24',
  ready: true,
  shown: {'a'},
);

class _Keys implements PairKeys {
  final map = <String, String>{};
  @override
  Future<String?> read(String display) async => map[display];
  @override
  Future<void> write(String display, String key) async {
    map[display] = key;
  }

  @override
  Future<void> delete(String display) async {
    map.remove(display);
  }
}

class _Sync extends AutoSync {
  _Sync(super.store);
  int runs = 0, taps = 0, acknowledged = 0;
  bool? remove;
  Object? error;
  TvStatus? answer;
  Set<String>? chosen;
  bool unpaired = false, gone = false;
  @override
  void dispose() {
    gone = true;
    super.dispose();
  }

  final switched = <(String, bool)>[];
  @override
  Future<void> setShown(Iterable<String> ids, bool show) async {
    switched.add((ids.single, show));
  }

  @override
  Future<void> refresh() async {
    if (unpaired) return;
    tv.value = paired;
    status.value = const TvStatus(TvMood.upToDate);
  }

  @override
  Future<void> run({
    AskTvRemoval? ask,
    SyncProgress? progress,
    bool search = false,
  }) async {
    runs++;
    if (ask == null) return;
    taps++;
    if (status.value.removals > 0) {
      remove = await ask(status.value.removals, 8);
      if (gone) return;
    }
    status.value = answer ?? const TvStatus(TvMood.upToDate);
  }

  @override
  Future<void> acknowledge() async {
    acknowledged++;
  }

  @override
  Future<Set<String>> suggested() async => {'b'};
  @override
  Future<void> choose(Set<String> ids) async {
    chosen = ids;
    tv.value = paired.copyWith(shown: ids);
    status.value = const TvStatus(TvMood.waiting, waiting: 1);
  }

  @override
  Future<void> forget() async {
    tv.value = null;
    status.value = const TvStatus(TvMood.unpaired);
  }

  @override
  Future<Set<String>> pair(PairCode code, {String name = 'Phone'}) async {
    if (error != null) throw error!;
    tv.value = paired.copyWith(ready: false);
    status.value = const TvStatus(TvMood.choose);
    return {'b'};
  }
}

class _SlowStore extends BoardStore {
  _SlowStore(super.dir);
  final ready = Completer<void>();
  @override
  Future<void> save(Board board) async {
    await ready.future;
    await super.save(board);
  }
}

class _BrokenLogin extends _Drive {
  @override
  Future<bool> connected() async => throw PlatformException(code: 'locked');
}

class _Drive implements TvLogin {
  @override
  bool get configured => true;
  @override
  Future<bool> connected() async => true;
  @override
  Future<String> token() async => throw const SocketException('offline');
  @override
  Future<void> forget() async {}
  @override
  Future<String?> pair(
    void Function(DevicePrompt) show,
    bool Function() cancelled,
  ) async => 'token';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late BoardStore phone, tv;
  late _Sync sync;
  late PairedPhones phones;
  const channel = MethodChannel('goals_on_glass/host');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final events = <MethodCall>[];
  int calls(String method) => events.where((e) => e.method == method).length;
  bool visible(String label) => find.text(label).evaluate().isNotEmpty;
  bool containsText(String label) =>
      find.textContaining(label).evaluate().isNotEmpty;
  Finder qr() =>
      find.byWidgetPredicate((w) => w is CustomPaint && w.painter is QrPainter);
  String code(WidgetTester tester) =>
      (tester.widget<CustomPaint>(qr()).painter as QrPainter).url;
  // Files and connections take real time, and more of it on a busy machine.
  // A phone that misses its first chance to sync tries again in ten seconds.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    final real = Stopwatch()..start();
    while (!done() && real.elapsed < const Duration(seconds: 20)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 6)),
      );
      await tester.pump(const Duration(milliseconds: 35));
    }
    expect(done(), isTrue);
  }

  setUp(() async {
    HttpOverrides.global = null;
    root = await Directory.systemTemp.createTemp('gog-pair-ui-');
    tv = BoardStore(Directory('${root.path}/tv'));
    phone = BoardStore(Directory('${root.path}/phone'));
    phones = PairedPhones(tv);
    sync = _Sync(phone);
    events.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      events.add(call);
      if (call.method == 'identity') {
        return {'certificate': tvCertificate, 'key': tvKey};
      }
      return null;
    });
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });

  Future<void> mount(
    WidgetTester t,
    Widget app, {
    Size size = const Size(420, 960),
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(t.view.reset);
    await t.pumpWidget(app);
    await t.pumpAndSettle();
  }

  Widget handset({Board board = two, AutoSync? service}) => MaterialApp(
    theme: appTheme(),
    home: Home(store: phone, initial: board, tv: false, sync: service ?? sync),
  );
  Widget display({Board board = empty, TvLogin? login}) => MaterialApp(
    theme: appTheme(dark: true),
    home: Home(
      store: tv,
      initial: board,
      tv: true,
      allowLoopbackForTest: true,
      login: login,
    ),
  );
  Future<void> tap(WidgetTester t, String label) async {
    final target = find.text(label).last;
    await t.ensureVisible(target);
    await t.tap(target);
    await t.pumpAndSettle();
  }

  Future<void> back(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
  }

  Future<void> boot(
    WidgetTester t, {
    Board board = empty,
    TvLogin? login,
  }) async {
    await mount(
      t,
      display(board: board, login: login),
      size: const Size(1080, 680),
    );
    await until(
      t,
      () =>
          visible('TV startup') ||
          visible('Autoplay on') ||
          find.byType(Player).evaluate().isNotEmpty,
    );
    await t.pumpAndSettle();
  }

  Future<void> prepare(WidgetTester t, int count) async {
    await t.runAsync(() async {
      await TvIdentity.load(
        tv,
        () async => (certificate: tvCertificate, key: tvKey),
      );
      for (var i = 0; i < count; i++) {
        await phones.add('iPhone');
      }
    });
  }

  testWidgets('status lines, manual notices and update targets', (t) async {
    await mount(t, handset());
    expect(sync.runs, 1);
    expect(find.byTooltip('Update TV now'), findsOneWidget);
    final context = t.element(find.text('My board'));
    final today = DateTime.now();
    final old = today.subtract(const Duration(days: 3));
    for (final (state, line) in [
      (const TvStatus(TvMood.upToDate), 'On your TV · up to date'),
      (const TvStatus(TvMood.upToDate, miss: TvMiss.notFound), 'On your TV'),
      (
        TvStatus(TvMood.upToDate, miss: TvMiss.notFound, at: today),
        'On your TV · checked ${TimeOfDay.fromDateTime(today).format(context)}',
      ),
      (
        TvStatus(TvMood.upToDate, miss: TvMiss.notFound, at: old),
        'On your TV · checked ${MaterialLocalizations.of(context).formatShortDate(old)}',
      ),
      (const TvStatus(TvMood.updating), 'Updating your TV…'),
      (
        const TvStatus(TvMood.waiting, waiting: 1),
        '1 change waiting for the TV',
      ),
      (
        const TvStatus(TvMood.waiting, waiting: 2),
        '2 changes waiting for the TV',
      ),
      (const TvStatus(TvMood.waiting, miss: TvMiss.busy), 'On your TV'),
      (const TvStatus(TvMood.full), 'The TV is full. It holds up to 150 cards'),
      (const TvStatus(TvMood.noSpace), 'The TV is out of space'),
      (
        const TvStatus(TvMood.problem),
        'Could not update the TV. Tap to try again',
      ),
    ]) {
      sync.status.value = state;
      await t.pump();
      expect(find.text(line), findsOneWidget);
      final button = find
          .ancestor(of: find.text(line), matching: find.byType(InkWell))
          .first;
      expect(t.getSize(button).height, greaterThanOrEqualTo(44));
      final taps = sync.taps;
      await tap(t, line);
      expect(sync.taps, taps + 1);
      expect(visible('Your TV is up to date.'), isTrue);
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
    }
    for (final (miss, message) in [
      (
        TvMiss.notFound,
        'Could not find the TV. Open Goals on Glass on it and use the same Wi-Fi. If this phone was removed on the TV, pair again.',
      ),
      (
        TvMiss.busy,
        'The TV is busy. Close Add from phone or Manage there, then try again.',
      ),
      (TvMiss.changing, 'A card changed during the update. Try again.'),
    ]) {
      sync.answer = TvStatus(TvMood.waiting, miss: miss, waiting: 1);
      await t.tap(find.byTooltip('Update TV now'));
      await t.pumpAndSettle();
      expect(visible(message), isTrue);
    }
    sync.status.value = const TvStatus(TvMood.forgotten);
    await t.pump();
    await tap(t, 'The TV forgot this phone. Tap to pair again');
    expect(visible('Send or sync'), isTrue);
  });

  testWidgets('removal choices and kept versions need an explicit tap', (
    t,
  ) async {
    await mount(t, handset());
    for (final (n, button, answer) in [
      (5, 'Not now', null),
      (5, 'Remove 5', true),
      (8, 'Keep them', false),
    ]) {
      sync.status.value = TvStatus(TvMood.needsYou, removals: n);
      await t.pump();
      expect(find.byType(AlertDialog), findsNothing);
      await tap(t, 'Remove $n cards from the TV? Tap to choose');
      expect(
        visible(
          n == 8
              ? 'Remove every card from the TV?'
              : 'Remove 5 cards from the TV?',
        ),
        isTrue,
      );
      expect(
        visible(
          '$n of 8 cards on the TV are no longer shown by this phone.\n\nKeep them to show them again. Cards you deleted come back to this phone.',
        ),
        isTrue,
      );
      await tap(t, button);
      expect(sync.remove, answer);
    }
    sync.tv.value = paired.copyWith(kept: {'b'});
    for (final n in [1, 2]) {
      sync.status.value = TvStatus(TvMood.needsYou, kept: n);
      await t.pump();
      await tap(t, n == 1 ? '1 card needs you' : '2 cards need you');
      expect(visible('Two versions'), isTrue);
      expect(
        containsText(
          n == 1
              ? '“Private draft” changed on this phone and on the TV.'
              : '2 cards changed on this phone and on the TV.',
        ),
        isTrue,
      );
      await tap(t, 'Got it');
      expect(sync.acknowledged, n);
    }
  });

  testWidgets('choose suggests shared cards, back leaves choose pending', (
    t,
  ) async {
    await mount(t, handset());
    sync.tv.value = paired.copyWith(ready: false);
    sync.status.value = const TvStatus(TvMood.choose);
    await t.pump();
    await tap(t, 'Choose cards for your TV');
    expect(visible('Show on your TV'), isTrue);
    expect(
      t
          .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
          .map((w) => w.value),
      [false, true],
    );
    expect(visible('Show 1 card'), isTrue);
    await back(t);
    expect(sync.chosen, isNull);
    await tap(t, 'Choose cards for your TV');
    await tap(t, 'Select all');
    expect(visible('Show 2 cards'), isTrue);
    await tap(t, 'Deselect all');
    await tap(t, 'Continue without cards');
    expect(sync.chosen, isEmpty);
    await tap(t, 'Your TV');
    await tap(t, 'Update now');
    expect(sync.taps, 1);
    await tap(t, 'Choose cards');
    expect(
      t
          .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
          .map((w) => w.value),
      [false, false],
    );
    await back(t);
    await tap(t, 'Send with a code');
    expect(visible('Send or sync'), isTrue);
    await back(t);
    await tap(t, 'Forget this TV');
    expect(visible('Forget this TV?'), isTrue);
    await tap(t, 'Forget');
    expect(visible('Send to TV'), isTrue);
  });

  testWidgets(
    'paste and scan a pairing code, confirm replacement and show each error',
    (t) async {
      await mount(t, handset(board: empty));
      await tap(t, 'Your TV');
      await tap(t, 'Send with a code');
      expect(
        containsText(
          'Pair once: on the TV choose Pair a phone and scan the code.',
        ),
        isTrue,
      );
      final text = PairCode(
        '192.168.111.222',
        65535,
        newId(),
        digest([1]),
      ).text;
      await t.enterText(find.byType(TextField), text);
      await t.pump();
      expect(visible('Pair with this TV'), isTrue);
      await t.enterText(find.byType(TextField), '');
      messenger.setMockMethodCallHandler(
        const MethodChannel('goals_on_glass/qr'),
        (_) async => text,
      );
      await t.state<SendCardsState>(find.byType(SendCards)).scan();
      await t.pump();
      for (final (error, message) in [
        (
          const TvDenied(),
          'This code no longer works. Choose Pair a phone on the TV again and scan the new code.',
        ),
        (
          const TvChanged(),
          'This TV already has five paired phones. Remove one there in Manage → Paired phones.',
        ),
        (
          const TvGone(),
          'Could not find the TV. Open Goals on Glass on it and use the same Wi-Fi.',
        ),
        (
          const TvStranger(),
          'Another device answered at this address. Choose Pair a phone on the TV again.',
        ),
      ]) {
        sync.error = error;
        await tap(t, 'Pair with this TV');
        expect(visible('Pair with this TV?'), isTrue);
        expect(containsText('This replaces the TV you paired before.'), isTrue);
        await tap(t, 'Pair');
        expect(visible(message), isTrue);
      }
    },
  );

  testWidgets(
    'ticks, resume, editor exclusion, stale replacement, unpair and dispose',
    (t) async {
      await mount(t, handset());
      final holder = AutoSync.holder!;
      expect(sync.runs, 1);
      await t.pump(const Duration(seconds: 10));
      expect(sync.runs, 2);
      await tap(t, 'Text');
      await t.pump(const Duration(seconds: 20));
      expect(sync.runs, 2);
      expect(await holder.replace(two, empty), isFalse);
      await back(t);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await t.pump(const Duration(seconds: 20));
      expect(sync.runs, 2);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
      expect(sync.runs, 3);
      expect(await t.runAsync(() => holder.replace(two, empty)), isTrue);
      await t.pump(const Duration(seconds: 3));
      expect(sync.runs, 3);
      expect(visible('Start with one goal.'), isTrue);
      expect(await holder.replace(two, two), isFalse);
      await sync.forget();
      await t.pump(const Duration(seconds: 20));
      expect(sync.runs, 3);
      await sync.refresh();
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 20));
      expect(sync.runs, 3);
      expect(AutoSync.holder, isNull);
      expect(await holder.replace(empty, two), isFalse);
    },
  );

  testWidgets(
    'only listen while offering or paired, including a quick hide and show',
    (t) async {
      await boot(t);
      expect(events, isEmpty);
      await tap(t, 'Pair a phone');
      await until(t, () => qr().evaluate().isNotEmpty);
      expect(calls('identity'), 1);
      expect(calls('announce'), 1);
      final sent = events.last.arguments as Map;
      final offer = PairCode.parse(code(t), allowLoopbackForTest: true)!;
      expect(sent['port'], offer.port);
      expect(sent['name'], matches(r'^[a-f0-9]{32}$'));
      await t.pump(const Duration(seconds: 15));
      expect(visible('Waiting for your phone · 1:45'), isTrue);
      await t.pump(const Duration(seconds: 105));
      expect(visible('This code has expired'), isTrue);
      expect(qr(), findsNothing);
      await tap(t, 'Show a new code');
      await until(t, () => qr().evaluate().isNotEmpty);
      expect(code(t), isNot(offer.text));
      await tap(t, 'Done');
      await until(t, () => calls('withdraw') == 1);
      await tap(t, 'Pair a phone');
      await until(t, () => qr().evaluate().isNotEmpty);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await until(t, () => calls('withdraw') == 2);
      await prepare(t, 1);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(qr(), findsNothing);
      await until(t, () => calls('announce') == 3);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await t.pumpAndSettle();
      expect(calls('withdraw'), 2);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await until(t, () => calls('announce') == 4);
      expect(calls('withdraw'), 3);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await until(t, () => calls('withdraw') == 4);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await until(t, () => calls('announce') == 5);
      await t.pumpWidget(const SizedBox());
      await until(t, () => calls('withdraw') == 5);
    },
  );

  testWidgets('the keyboard does not cover the pairing button', (t) async {
    await mount(t, handset(board: empty));
    await tap(t, 'Your TV');
    await tap(t, 'Send with a code');
    addTearDown(t.view.resetViewInsets);
    final top = (t.view.physicalSize.height - 300) / t.view.devicePixelRatio;
    t.view.viewInsets = const FakeViewPadding(bottom: 300);
    await t.pump();
    final text = PairCode('192.168.111.222', 65535, newId(), digest([1])).text;
    await t.enterText(find.byType(TextField), text);
    await t.pumpAndSettle();
    final button = find.widgetWithText(FilledButton, 'Pair with this TV');
    expect(t.getRect(button).bottom, lessThanOrEqualTo(top));
    expect(t.getRect(find.byType(TextField)).bottom, lessThan(top));
    expect(t.takeException(), isNull);
  });

  testWidgets('five wrong codes take the code off the screen', (t) async {
    await boot(t);
    await tap(t, 'Pair a phone');
    await until(t, () => qr().evaluate().isNotEmpty);
    final offer = PairCode.parse(code(t), allowLoopbackForTest: true)!;
    final wrong = PairCode(offer.host, offer.port, newId(), offer.fingerprint);
    var denied = 0;
    for (var i = 1; i <= 5; i++) {
      unawaited(
        TvChannel.pair(wrong, 'n').then<void>(
          (_) => fail('A wrong code paired.'),
          onError: (Object e) {
            if (e is TvDenied) denied++;
          },
        ),
      );
      await until(t, () => denied == i);
    }
    await until(t, () => qr().evaluate().isEmpty);
    expect(visible('This code no longer works'), isTrue);
    expect(visible('Show a new code'), isTrue);
    await t.pumpWidget(const SizedBox());
    await until(t, () => calls('withdraw') == 1);
    await t.pump(const Duration(seconds: 16));
  });

  testWidgets('a menu that is already open does what it says', (t) async {
    await mount(t, handset());
    await t.tap(find.byTooltip('Card actions').first);
    await t.pumpAndSettle();
    expect(visible('Take off TV'), isTrue);
    // The TV took the card off while the menu was open.
    sync.tv.value = paired.copyWith(shown: {});
    await t.pumpAndSettle();
    await tap(t, 'Take off TV');
    expect(sync.switched, [('a', false)]);
    sync.switched.clear();
    await t.tap(find.byTooltip('Card actions').first);
    await t.pumpAndSettle();
    await tap(t, 'Show on TV');
    expect(sync.switched, [('a', true)]);
  });

  testWidgets('an empty phone can pair, and samples are not offered', (
    t,
  ) async {
    sync.unpaired = true;
    await mount(t, handset(board: empty));
    await tap(t, 'Send to TV');
    expect(find.byType(SendCards), findsOneWidget);
    await mount(
      t,
      MaterialApp(
        key: UniqueKey(),
        theme: appTheme(),
        home: ChooseCards(Board.demo, sync, const {}),
      ),
    );
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(containsText('no cards of its own yet'), isTrue);
    expect(visible('Continue'), isTrue);
  });

  testWidgets('sample cards carry no TV mark or menu entry', (t) async {
    await mount(t, handset(board: Board.demo));
    await t.tap(find.byTooltip('Card actions').first);
    await t.pumpAndSettle();
    expect(visible('Show on TV'), isFalse);
  });

  testWidgets('the code and Done stay in view with large text', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await mount(t, display(), size: const Size(960, 540));
    await until(t, () => visible('Pair a phone'));
    await tap(t, 'Pair a phone');
    await until(t, () => qr().evaluate().isNotEmpty);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    const screen = Rect.fromLTWH(0, 0, 960, 540);
    for (final part in [qr(), find.text('Done')]) {
      expect(screen.expandToInclude(t.getRect(part)), screen);
    }
    await t.pumpWidget(const SizedBox());
    await until(t, () => calls('withdraw') == 1);
  });

  testWidgets('a paired TV listens even if its sign-in cannot be read', (
    t,
  ) async {
    await prepare(t, 1);
    await boot(t, login: _BrokenLogin());
    await until(t, () => calls('announce') == 1);
    await t.pumpWidget(const SizedBox());
    await until(t, () => calls('withdraw') == 1);
  });

  testWidgets('a TV without a certificate does not blame the network', (
    t,
  ) async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: 'unavailable'),
    );
    await boot(t);
    await tap(t, 'Pair a phone');
    await until(
      t,
      () => visible(
        'This TV could not prepare a secure connection. Free some storage, then choose Pair a phone again.',
      ),
    );
  });

  testWidgets('removal texts tell a paired user what really happens', (
    t,
  ) async {
    await mount(t, handset());
    // Taken off while the TV was away, so it is still there.
    sync.tv.value = paired.copyWith(
      shown: {},
      agreed: {'a': (phone: stamp(a), tv: stamp(a))},
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Card actions').first);
    await t.pumpAndSettle();
    await tap(t, 'Remove card');
    expect(containsText('It goes from your TV too.'), isTrue);
    await prepare(t, 1);
    await mount(
      t,
      MaterialApp(
        key: UniqueKey(),
        theme: appTheme(dark: true),
        home: Manage(two, tv),
      ),
      size: const Size(1080, 680),
    );
    await until(t, () => visible('Paired phones'));
    await tap(t, 'Clear board');
    expect(
      containsText('Paired phones keep their cards, with Show on TV off.'),
      isTrue,
    );
    expect(containsText('asks before'), isFalse);
  });

  testWidgets('an error with large text leaves room to try again', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    sync.error = const TvStranger();
    await mount(
      t,
      MaterialApp(
        theme: appTheme(),
        home: SendCards(two, phone, sync: sync),
      ),
      size: const Size(320, 568),
    );
    await t.scrollUntilVisible(
      find.byType(TextField),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await t.enterText(
      find.byType(TextField),
      PairCode('192.168.111.222', 65535, newId(), digest([1])).text,
    );
    await t.pumpAndSettle();
    expect(containsText('10 minutes'), isFalse);
    await tap(t, 'Pair with this TV');
    final dialog = t.getRect(find.byType(AlertDialog));
    final risk = t.getRect(find.textContaining('A paired phone can see'));
    expect(dialog.contains(risk.topLeft), isTrue);
    await tap(t, 'Pair');
    expect(containsText('Another device answered'), isTrue);
    expect(t.takeException(), isNull);
    expect(t.getSize(find.byType(ListView)).height, greaterThan(150));
  });

  testWidgets('a question that disappears does not block later syncs', (
    t,
  ) async {
    await mount(t, handset());
    sync.status.value = const TvStatus(TvMood.needsYou, removals: 5);
    sync.remove = true;
    await t.pump();
    await t.tap(find.byTooltip('Update TV now'));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await t.pumpWidget(MaterialApp(key: UniqueKey(), home: const SizedBox()));
    await t.pump();
    expect(sync.remove, isNull);
  });

  testWidgets('Drive suppresses listening and the pairing menu', (t) async {
    await prepare(t, 1);
    await boot(t, login: _Drive());
    expect(visible('Pair a phone'), isFalse);
    expect(calls('announce'), 0);
    await t.tap(find.text('Disconnect'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
    await t.tap(find.text('Disconnect').last);
    await until(t, () => calls('announce') == 1);
    await tap(t, 'Connect Drive');
    await until(t, () => calls('withdraw') == 1);
    expect(visible('Pair a phone'), isFalse);
  });

  testWidgets('five phones prevent an offer and Manage revokes immediately', (
    t,
  ) async {
    await prepare(t, 5);
    await boot(t);
    await until(t, () => calls('announce') == 1);
    await tap(t, 'Pair a phone');
    await until(
      t,
      () => visible(
        'This TV has five paired phones. Remove one in Manage → Paired phones.',
      ),
    );
    expect(qr(), findsNothing);
    await tap(t, 'Done');
    await tap(t, 'Manage');
    await until(t, () => visible('Paired phones'));
    await tap(t, 'Paired phones');
    await until(t, () => visible('iPhone 5'));
    expect(find.textContaining('Paired '), findsWidgets);
    for (var i = 5; i >= 1; i--) {
      await tap(t, 'Remove');
      expect(visible('Remove iPhone${i == 1 ? '' : ' $i'}?'), isTrue);
      expect(
        visible('It can no longer see or change this TV. Cards stay on both.'),
        isTrue,
      );
      await tap(t, 'Remove');
      await until(t, () => !visible('iPhone${i == 1 ? '' : ' $i'}'));
      await until(
        t,
        () =>
            (jsonDecode(File('${tv.dir.path}/phones.json').readAsStringSync())
                    as List)
                .length ==
            i - 1,
      );
      if (i > 1) expect(calls('withdraw'), 0);
    }
    // Nobody is left to answer, even before Manage closes.
    await until(t, () => calls('withdraw') == 1);
    if (!visible('Manage TV board')) await back(t);
    await t.binding.handlePopRoute();
    await until(t, () => calls('withdraw') == 1);
  });

  testWidgets('Manage waits for a pending TV write and sees its new cards', (
    t,
  ) async {
    final slow = _SlowStore(tv.dir);
    tv = slow;
    await boot(t);
    final owner = t.state(find.byType(Home)) as BoardHolder;
    final replaced = owner.replace(empty, two);
    await tap(t, 'Manage');
    expect(visible('Manage TV board'), isFalse);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    slow.ready.complete();
    await until(t, () => visible('Manage TV board'));
    expect(await replaced, isTrue);
    expect(visible('Private draft'), isTrue);
    expect(await owner.replace(two, empty), isFalse);
  });

  testWidgets('listen failure is silent and retried on the next resume', (
    t,
  ) async {
    await prepare(t, 1);
    await t.runAsync(() => File('${tv.dir.path}/identity.json').delete());
    var failed = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      events.add(call);
      if (!failed) {
        failed = true;
        throw PlatformException(code: 'unavailable');
      }
      if (call.method == 'identity') {
        return {'certificate': tvCertificate, 'key': tvKey};
      }
      throw MissingPluginException();
    });
    await boot(t);
    await until(t, () => failed);
    expect(find.byType(SnackBar), findsNothing);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await until(t, () => calls('identity') == 2);
    await tap(t, 'Pair a phone');
    await until(t, () => qr().evaluate().isNotEmpty);
    expect(calls('identity'), 2);
    expect(calls('announce'), 1);
    await t.pumpWidget(const SizedBox());
    await until(t, () => calls('withdraw') == 1);
  });

  testWidgets('the local menu keeps focus and the last removal ends playback', (
    t,
  ) async {
    await prepare(t, 1);
    await boot(t);
    await until(t, () => calls('announce') == 1);
    final owner = t.state(find.byType(Home)) as BoardHolder;
    final focus = FocusManager.instance.primaryFocus;
    expect(focus, isNotNull);
    var finished = false;
    owner.replace(empty, two).then((ok) {
      finished = ok;
    });
    await t.pump();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await until(t, () => finished);
    expect(containsText('2 local cards'), isTrue);
    expect(FocusManager.instance.primaryFocus, same(focus));
    await tap(t, 'Play');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(visible('Private draft'), isTrue);
    const next = Board([b]);
    expect(await t.runAsync(() => owner.replace(two, next)), isTrue);
    await t.pumpAndSettle();
    expect(visible('Private draft'), isTrue);
    expect(await t.runAsync(() => owner.replace(next, empty)), isTrue);
    await t.pumpAndSettle();
    expect(find.byType(Player), findsNothing);
    expect(visible('Manage'), isTrue);
    await t.pumpWidget(const SizedBox());
    await until(t, () => calls('withdraw') == 1);
  });

  testWidgets('autoplay waiting on an empty board starts on receipt', (
    t,
  ) async {
    await prepare(t, 1);
    await t.runAsync(() => File('${tv.dir.path}/autoplay').writeAsString('on'));
    await boot(t);
    await until(t, () => calls('announce') == 1);
    final owner = t.state(find.byType(Home)) as BoardHolder;
    expect(await t.runAsync(() => owner.replace(empty, two)), isTrue);
    await t.pumpAndSettle();
    expect(find.byType(Player), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await until(t, () => calls('withdraw') == 1);
  });

  testWidgets(
    'two Homes pair, choose, send, edit on TV and keep a removed card on the phone',
    (t) async {
      final service = AutoSync(
        phone,
        keys: _Keys(),
        allowLoopbackForTest: true,
      );
      await mount(
        t,
        Row(
          textDirection: TextDirection.ltr,
          children: [
            SizedBox(
              width: 420,
              child: handset(board: empty, service: service),
            ),
            Expanded(child: display()),
          ],
        ),
        size: const Size(1460, 940),
      );
      await until(t, () => visible('Pair a phone'));
      await tap(t, 'Pair a phone');
      await until(t, () => qr().evaluate().isNotEmpty);
      final text = code(t);
      await t.tap(find.byTooltip('Sync TV'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), text);
      await t.pump();
      await tap(t, 'Pair with this TV');
      await t.tap(find.text('Pair'));
      await until(t, () => visible('Continue'));
      await t.pumpAndSettle();
      await tap(t, 'Continue');
      // The notice may be gone before the first sync ends.
      await until(t, () => containsText('Paired with'));
      await until(t, () => visible('On your TV · up to date'));
      await tap(t, 'Text');
      await t.enterText(find.byType(TextField).first, 'From phone');
      await t.pump();
      await tap(t, 'Add');
      await until(t, () => service.tv.value!.shown.isNotEmpty);
      await t.pump(const Duration(seconds: 2));
      Board current() => t
          .widget<Television>(find.byType(Television, skipOffstage: false))
          .board;
      await until(t, () => current().cards.isNotEmpty);
      expect(current().cards.single.text, 'From phone');
      await tap(t, 'Done');
      await tap(t, 'Manage');
      await tap(t, 'From phone');
      expect(find.text('Show on TV'), findsNothing);
      await t.enterText(find.byType(TextField).first, 'From TV');
      await t.pump();
      await tap(t, 'Save');
      await until(t, () => visible('From TV'));
      Future<void> leaveAndCheck() async {
        await t.tap(find.byType(BackButton).last);
        await until(t, () => visible('Manage'));
        await t.pumpAndSettle();
        await t.pump(const Duration(seconds: 10));
      }

      await leaveAndCheck();
      await until(
        t,
        () => AutoSync.holder!.board.cards.single.text == 'From TV',
      );
      await tap(t, 'Manage');
      await t.tap(find.byTooltip('Remove'));
      await t.pumpAndSettle();
      await tap(t, 'Remove');
      await until(t, () => find.byTooltip('Remove').evaluate().isEmpty);
      await leaveAndCheck();
      await until(
        t,
        () =>
            service.tv.value!.shown.isEmpty &&
            visible('On your TV · up to date'),
      );
      expect(current().cards, isEmpty);
      expect((await t.runAsync(phone.load))!.cards.single.text, 'From TV');
      expect(visible('On your TV · up to date'), isTrue);
      await t.pumpWidget(const SizedBox());
      await until(t, () => calls('withdraw') == 1);
      // Let dart:io expire its pooled HTTP connections after both Homes close.
      await t.pump(const Duration(seconds: 16));
    },
  );
}
