import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import 'data/auth.dart';
import 'data/auto_sync.dart';
import 'data/board.dart';
import 'data/drive.dart';
import 'data/folder.dart';
import 'data/music.dart';
import 'data/store.dart';
import 'data/tv_host.dart';
import 'data/unfinished.dart';
import 'ui/art.dart';
import 'ui/editor.dart';
import 'ui/folder_prompt.dart';
import 'ui/library.dart';
import 'ui/manage.dart';
import 'ui/music.dart';
import 'ui/pair.dart';
import 'ui/player.dart';
import 'ui/recover.dart';
import 'ui/send.dart';
import 'ui/startup.dart';
import 'ui/television.dart';
import 'ui/transfer.dart';
import 'ui/tv_listener.dart';

export 'data/board.dart';
export 'data/drive.dart';
export 'data/store.dart';

/// The board has no room for another card.
class BoardFull implements Exception {
  const BoardFull();
}

// Whether the host still shows the editor it opened. If the host goes away, so
// does its claim.
bool Function()? _editorOpen;

bool _opening() => _editorOpen?.call() ?? false;

Future<BoardStore> _hostStore() async {
  final root = await getApplicationSupportDirectory();
  return BoardStore(
    Directory('${root.path}/goals-on-glass'),
    package: 'goals_on_glass',
  );
}

/// Give a host returning to the foreground a chance to send pending changes.
Future<void> syncBoardWithTv() async {
  if (_opening() || AutoSync.holder != null || Unfinished.any) return;
  AutoSync.opening = _opening;
  AutoSync? sync;
  try {
    final store = await _hostStore();
    if (_opening() || AutoSync.holder != null || Unfinished.any) return;
    sync = AutoSync(store);
    await sync.refresh();
    if (_opening() ||
        AutoSync.holder != null ||
        Unfinished.any ||
        sync.tv.value?.ready != true ||
        sync.status.value.waiting == 0) {
      return;
    }
    await sync.run();
  } catch (_) {
    // A foreground check must never interrupt the host app.
  } finally {
    sync?.dispose();
  }
}

/// Entry point for another Flutter app. The optional text goes through the
/// editor first. An explicit publish action is still required for Drive.
/// Only one editor opens at a time, so two copies of a board cannot diverge.
Future<void> openGoalsOnGlass(
  BuildContext context, {
  String? selectedText,
  String? iosClientId,
}) async {
  if (_editorOpen?.call() ?? false) return;
  bool hosted() => context.mounted;
  final claim = _editorOpen = hosted;
  AutoSync.opening = _opening;
  try {
    if (!await _finishEarlierChanges(context) || !context.mounted) return;
    await _openEditor(context, selectedText, iosClientId);
  } finally {
    if (identical(_editorOpen, claim)) _editorOpen = null;
  }
}

/// The host app can close an editor that is still adding photos. False means
/// that the user chose not to wait, or that the host moved on.
Future<bool> _finishEarlierChanges(BuildContext context) async {
  if (!Unfinished.any) return true;
  final navigator = Navigator.of(context, rootNavigator: true);
  final waiting = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => Theme(
      data: appTheme(),
      child: AlertDialog(
        content: const Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 20),
            Expanded(child: Text('Finishing your last change…')),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => navigator.pop(),
            child: const Text('Not now'),
          ),
        ],
      ),
    ),
  );
  unawaited(navigator.push(waiting));
  final finished = await Future.any([
    Unfinished.wait().then((_) => true),
    waiting.popped.then((_) => false),
  ]);
  if (waiting.isActive) navigator.removeRoute(waiting);
  return finished;
}

Future<void> _openEditor(
  BuildContext context,
  String? selectedText,
  String? iosClientId,
) async {
  final store = await _hostStore();
  if (!context.mounted) return;
  var board = await openBoard(context, store);
  if (board == null || !context.mounted) return;
  if (selectedText != null && selectedText.trim().isNotEmpty) {
    if (board.cards.length >= maxCards) throw const BoardFull();
    if (selectedText.length > 240) {
      throw const FormatException('Selected text exceeds 240 characters.');
    }
    final sync = AutoSync(store);
    final show = ValueNotifier(false);
    try {
      await sync.refresh();
      if (!context.mounted) return;
      final card = await Navigator.push(
        context,
        MaterialPageRoute<Slide>(
          builder: (_) => Theme(
            data: appTheme(),
            child: CardEditor(
              Slide(id: newId(), text: selectedText),
              store,
              isNew: true,
              onTv: sync.tv.value?.ready == true ? show : null,
            ),
          ),
        ),
      );
      if (card == null) return;
      board = board.withCards([...board.cards, card]);
      await store.save(board);
      if (show.value) await sync.setShown([card.id], true);
    } finally {
      show.dispose();
      sync.dispose();
    }
  }
  if (!context.mounted) return;
  await Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => Theme(
        data: appTheme(),
        child: Home(
          store: store,
          initial: board!,
          tv: false,
          iosClientId: iosClientId,
        ),
      ),
    ),
  );
}

class GlassApp extends StatelessWidget {
  const GlassApp({
    super.key,
    required this.store,
    this.initial = Board.demo,
    this.tv = false,
  });
  final BoardStore store;
  final Board initial;
  final bool tv;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Goals on Glass',
    debugShowCheckedModeBanner: false,
    theme: appTheme(dark: tv),
    home: Home(store: store, initial: initial, tv: tv),
  );
}

class Home extends StatefulWidget {
  const Home({
    super.key,
    required this.store,
    required this.initial,
    required this.tv,
    this.iosClientId,
    this.sync,
    this.login,
    this.allowLoopbackForTest = false,
  });
  final AutoSync? sync;
  final TvLogin? login;
  final bool allowLoopbackForTest;
  final BoardStore store;
  final Board initial;
  final bool tv;
  final String? iosClientId;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home>
    with WidgetsBindingObserver
    implements BoardHolder {
  late final current = ValueNotifier(widget.initial);
  final httpClient = http.Client();
  late final phone = PhoneLogin(iosClientId: widget.iosClientId);
  late final tv = widget.login ?? TvLogin(httpClient);
  late final sync = widget.sync ?? AutoSync(widget.store);
  late final listener = TvListener(
    widget.store,
    this,
    allowLoopbackForTest: widget.allowLoopbackForTest,
  );
  bool _offering = false;
  Future<void>? _receiving;
  Timer? _tick, _afterSave;
  bool _updating = false;
  final _gone = Completer<bool?>();
  late final Future<void> _initialRecord;

  late String status = widget.tv
      ? 'Scan a code to add photos, words and music.'
      : 'On device';
  @override
  bool busy = false;
  bool connected = false, foreground = true;
  bool _syncing = false;

  // Leaving now would drop work that is still being written.
  bool _writing = false;
  Board? _localPlayback;
  DevicePrompt? prompt;
  int pairing = 0;
  Timer? polling;
  @override
  Board get board => current.value;
  late final cache = BoardStore(Directory('${widget.store.dir.path}-cache'));
  BoardStore get store => connected ? cache : widget.store;
  late final music = MusicStore(Directory('${widget.store.dir.path}-music'));
  File get autoplayFlag => File('${widget.store.dir.path}/autoplay');
  bool auto = false;
  bool _booting = false, _hidden = false, _playing = false, _quiet = false;
  bool _waitingToPlay = false;
  Timer? _retryPlay;

  // Select the player as the first visible screen. No navigation animation
  // or dashboard frame should precede an automatic slideshow.
  void _autoplay() {
    if (!mounted ||
        !auto ||
        !foreground ||
        _booting ||
        _playing ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _retryPlay?.cancel();
    if (board.active(DateTime.now()).isEmpty) {
      _waitingToPlay = true;
      if (board.cards.isNotEmpty) {
        _retryPlay = Timer(const Duration(minutes: 1), _autoplay);
      }
      return;
    }
    setState(() {
      _waitingToPlay = false;
      _quiet = true;
      _playing = true;
    });
  }

  void _leavePlayer() {
    if (!mounted || !_playing) return;
    setState(() {
      _playing = false;
      _waitingToPlay = false;
    });
  }

  Future<void> _toggleAuto() async {
    try {
      await widget.store.dir.create(recursive: true);
      if (auto) {
        await autoplayFlag.delete();
      } else {
        await autoplayFlag.writeAsString('on', flush: true);
      }
      if (mounted) {
        setState(() {
          auto = !auto;
          _waitingToPlay = false;
          _retryPlay?.cancel();
          status = auto
              ? 'Opening the app starts playback. See TV startup for power-on options.'
              : 'Open the TV menu first.';
        });
      }
    } catch (e) {
      _notice(_reason(e));
    }
  }

  Future<void> _listen() => listener.update(
    enabled: mounted && !_booting && !_hidden && !connected,
    offering: _offering,
  );

  Future<void> _pairPhone() async {
    if (connected || busy || _offering) return;
    _offering = true;
    try {
      await _listen();
      if (!mounted || _hidden) return;
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => PairPhone(
            listener.host,
            listener.phones,
            allowLoopbackForTest: widget.allowLoopbackForTest,
          ),
        ),
      );
    } finally {
      _offering = false;
      if (mounted) {
        await _listen();
        if (_waitingToPlay) _autoplay();
      }
    }
  }

  String _localCount(Board value) =>
      '${value.cards.length} local cards · ${durationLabel(value.seconds)} default';

  void _showLocal(Board updated) {
    if (!mounted) return;
    setState(() {
      current.value = updated;
      status = _localCount(updated);
      if (_playing && updated.active(DateTime.now()).isEmpty) _playing = false;
    });
    if (_waitingToPlay) _autoplay();
  }

  @override
  Future<bool> replace(Board from, Board to) async {
    if (!mounted ||
        busy ||
        connected ||
        _receiving != null ||
        board.encode() != from.encode()) {
      return false;
    }
    if (widget.tv) {
      try {
        await (_receiving = widget.store.save(to));
        _showLocal(to);
      } finally {
        _receiving = null;
      }
    } else {
      setState(() => busy = true);
      try {
        await _finish(_save(to, fromSync: true));
      } finally {
        if (mounted) setState(() => busy = false);
      }
    }
    return true;
  }

  /// Shown there, or switched off while the TV was away.
  bool _onTv(String id) {
    final paired = sync.tv.value;
    return paired != null &&
        (paired.shown.contains(id) || paired.agreed.containsKey(id));
  }

  Future<bool> _beginLocalAction() async {
    try {
      await _receiving;
    } catch (_) {
      // An unsuccessful incoming save leaves the current board in place.
    }
    if (!mounted || connected || busy || _offering) return false;
    setState(() => busy = true);
    return true;
  }

  Future<void> _local(bool receive) async {
    if (!await _beginLocalAction() || !mounted) return;
    _retryPlay?.cancel();
    _waitingToPlay = false;
    try {
      if (receive) {
        await Navigator.push(
          context,
          MaterialPageRoute<Board>(
            builder: (_) => Transfer(store, board, music: music),
          ),
        );
      } else {
        await Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) =>
                Manage(board, store, phonesChanged: () => unawaited(_listen())),
          ),
        );
      }
      final updated = await store.load();
      if (updated != null) _showLocal(updated);
    } catch (e) {
      _notice(_reason(e));
    } finally {
      if (mounted) {
        setState(() => busy = false);
        unawaited(_listen());
      }
    }
  }

  Future<void> _music() async {
    if (!mounted || busy || _offering) return;
    _retryPlay?.cancel();
    final add = await Navigator.push(
      context,
      MaterialPageRoute<bool>(
        builder: (_) => MusicScreen(music, canAdd: !connected),
      ),
    );
    if (add == true) {
      await _local(true);
      return _music();
    }
    if (mounted && _waitingToPlay) _autoplay();
  }

  @override
  void initState() {
    super.initState();
    if (!widget.tv) {
      AutoSync.holder = this;
      AutoSync.opening = _opening;
    }
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    foreground = state == null || state == AppLifecycleState.resumed;
    _hidden =
        state == AppLifecycleState.hidden || state == AppLifecycleState.paused;
    if (widget.tv) {
      _booting = true;
      tvDevice.setMethodCallHandler((call) async {
        if (call.method == 'tvOpened') _autoplay();
      });
      busy = true;
      _bootTv();
    } else {
      sync.tv.addListener(_phoneSchedule);
      _initialRecord = _readPairing();
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await _initialRecord;
        if (!mounted) return;
        _automatic();
        if (Platform.isAndroid && widget.store.package == null) {
          await _recoverPicker();
        }
      });
    }
  }

  Future<void> _bootTv() async {
    try {
      final ready = await tv.connected();
      final cached = ready ? await _cachedBoard() : null;
      final preferences = ready ? await cache.playback() : null;
      final start = await autoplayFlag.exists();
      if (!mounted) return;
      setState(() {
        connected = ready;
        auto = start;
        if (ready) {
          _localPlayback = preferences;
          current.value = _applyPlayback(cached ?? const Board([]));
        } else if (!identical(board, Board.demo)) {
          status = _localCount(board);
        }
        busy = false;
        _booting = false;
      });
      _schedule();
      unawaited(_listen());
      _autoplay();
      if (ready) await _refresh();
    } catch (_) {
      if (mounted) {
        setState(() {
          _booting = false;
          busy = false;
          status = 'Could not access saved sign-in. Connect again.';
        });
        unawaited(_listen());
      }
    }
  }

  /// The next refresh replaces a damaged cache. Sign-in is not affected.
  Future<Board?> _cachedBoard() async {
    try {
      return await cache.load();
    } on FormatException {
      return null;
    }
  }

  void _schedule() {
    polling?.cancel();
    if (widget.tv && foreground && connected) {
      polling = Timer.periodic(const Duration(minutes: 30), (_) => _refresh());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasHere = foreground;
    foreground = state == AppLifecycleState.resumed;
    if (!widget.tv) {
      _phoneSchedule();
      if (!wasHere && foreground) _automatic();
      return;
    }
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.paused) {
      _hidden = true;
      unawaited(_listen());
      _retryPlay?.cancel();
    }
    if (_hidden && foreground) {
      _hidden = false;
      _autoplay();
    }
    if (!wasHere && foreground) unawaited(_listen());
    _schedule();
    if (!wasHere && foreground && connected) _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _gone.complete(null);
    pairing++;
    if (widget.tv) {
      tvDevice.setMethodCallHandler(null);
      unawaited(listener.update(enabled: false, offering: false));
    } else {
      if (identical(AutoSync.holder, this)) AutoSync.holder = null;
      _tick?.cancel();
      _afterSave?.cancel();
      sync.dispose();
    }
    _retryPlay?.cancel();
    polling?.cancel();
    current.dispose();
    httpClient.close();
    super.dispose();
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          // Long advice needs longer to read.
          duration: Duration(seconds: max(4, message.length ~/ 18)),
        ),
      );
  }

  String _reason(Object error) => switch (error) {
    SyncProblem e => e.message,
    TimeoutException() ||
    SocketException() ||
    http.ClientException() => 'Connection failed. Try again when online.',
    FileSystemException() => 'Could not save locally. Check free storage.',
    FormatException() =>
      'The board or image is invalid. Check the file and try again.',
    _ =>
      'Action cancelled or unavailable. Check sign-in and device permissions.',
  };

  /// Finish a local change before this screen can close.
  Future<T> _finish<T>(Future<T> work) async {
    if (mounted) setState(() => _writing = true);
    try {
      return await Unfinished.track(work);
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  Future<void> _save(Board updated, {bool fromSync = false}) async {
    await store.save(updated);
    if (mounted) {
      setState(() {
        current.value = updated;
        status = 'On device';
      });
      if (!fromSync) _changed();
    }
  }

  Future<void> _play() async {
    if (widget.tv) {
      _retryPlay?.cancel();
      setState(() {
        _waitingToPlay = false;
        _quiet = false;
        _playing = true;
      });
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ValueListenableBuilder(
          valueListenable: current,
          builder: (_, board, _) => Player(board: board, store: store),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _readPairing() async {
    try {
      await sync.refresh();
    } catch (_) {
      // A storage error need not prevent using the local board.
    }
  }

  void _phoneSchedule() {
    if (!foreground || sync.tv.value == null) {
      _tick?.cancel();
      _tick = null;
      _afterSave?.cancel();
    } else {
      _tick ??= Timer.periodic(
        const Duration(seconds: 10),
        (_) => _automatic(),
      );
    }
  }

  void _automatic() {
    if (!mounted || !foreground || busy || sync.tv.value?.ready != true) return;
    unawaited(sync.run());
  }

  void _changed() {
    if (!mounted || !foreground || sync.tv.value?.ready != true) return;
    _afterSave?.cancel();
    _afterSave = Timer(const Duration(seconds: 2), _automatic);
  }

  Future<void> _updateNow() async {
    if (busy || _updating) return;
    _updating = true;
    try {
      await sync.run(
        ask: (count, of) async {
          if (!mounted || busy || !foreground) return null;
          // A host can throw this screen away while the question is open.
          return Future.any([askTvRemoval(context, count, of), _gone.future]);
        },
      );
      if (!mounted) return;
      final result = sync.status.value;
      if (result.miss == TvMiss.notFound) {
        _notice(tvNotReached);
      } else if (result.miss == TvMiss.busy) {
        _notice(
          'The TV is busy. Close Add from phone or Manage there, then try again.',
        );
      } else if (result.miss == TvMiss.changing) {
        _notice('A card changed during the update. Try again.');
      } else if (result.mood == TvMood.problem) {
        _notice(
          'Could not update the TV. Check that Goals on Glass has the same version on both, then try again.',
        );
      } else if (result.mood == TvMood.upToDate) {
        _notice('Your TV is up to date.');
      }
    } finally {
      _updating = false;
    }
  }

  Future<void> _showStatus() async {
    final result = sync.status.value;
    if (result.mood == TvMood.choose) {
      await _action(LibraryAction.choose, null);
    } else if (result.mood == TvMood.forgotten) {
      await _action(LibraryAction.send, null);
    } else if (hasVersions(result)) {
      await explainVersions(context, sync, board);
    } else {
      await _updateNow();
    }
  }

  Future<void> _edit(List<Slide> cards, int? index) async {
    await _initialRecord;
    if (!mounted) return;
    final draft = index == null ? Slide(id: newId()) : cards[index];
    final paired = sync.tv.value;
    final initial = index == null || paired?.shown.contains(draft.id) == true;
    final show = paired?.ready == true ? ValueNotifier(initial) : null;
    try {
      final slide = await Navigator.push(
        context,
        MaterialPageRoute<Slide>(
          builder: (_) => Theme(
            data: appTheme(),
            child: CardEditor(draft, store, isNew: index == null, onTv: show),
          ),
        ),
      );
      if (slide == null || !mounted) return;
      if (index == null) {
        cards.add(slide);
      } else {
        cards[index] = slide;
      }
      final updated = board.withCards(cards);
      Future<void> save() async {
        // A cut between the writes may hide a card, never expose its new words.
        bool isShown() => sync.tv.value?.shown.contains(slide.id) == true;
        if (show?.value == false && isShown()) {
          await sync.setShown([slide.id], false);
        }
        await _save(updated);
        if (show?.value == true && !isShown()) {
          await sync.setShown([slide.id], true);
        }
      }

      await _finish(save());
    } finally {
      show?.dispose();
    }
  }

  Future<void> _showAdded(Iterable<Slide> added) async {
    await _initialRecord;
    if (sync.tv.value?.ready == true && added.isNotEmpty) {
      await sync.setShown(added.map((c) => c.id), true);
    }
  }

  Future<void> _action(LibraryAction action, int? index) async {
    if (busy) return;
    if (action == LibraryAction.play) return _play();
    if (action == LibraryAction.update) return _updateNow();
    if (action == LibraryAction.tvStatus) return _showStatus();
    if (action == LibraryAction.yourTv) {
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => Theme(
            data: appTheme(),
            child: YourTv(
              sync,
              update: _updateNow,
              onStatus: _showStatus,
              choose: () => _action(LibraryAction.choose, null),
              send: () => _action(LibraryAction.send, null),
            ),
          ),
        ),
      );
      return;
    }
    var startSync = false;
    setState(() => busy = true);
    try {
      final cards = [...board.cards];
      if (cards.length >= maxCards &&
          const [
            LibraryAction.gallery,
            LibraryAction.camera,
            LibraryAction.quote,
          ].contains(action)) {
        _notice('This board holds up to $maxCards cards. Remove a card first.');
        return;
      }
      switch (action) {
        case LibraryAction.camera:
        case LibraryAction.gallery:
          await _finish(_addPhotos(camera: action == LibraryAction.camera));
        case LibraryAction.quote:
        case LibraryAction.edit:
          await _edit(cards, index);
        case LibraryAction.showOnTv || LibraryAction.takeOffTv:
          await sync.setShown([
            cards[index!].id,
          ], action == LibraryAction.showOnTv);
          _changed();
        case LibraryAction.choose:
          final paired = sync.tv.value!;
          final ids = paired.ready ? paired.shown : await sync.suggested();
          if (!mounted) return;
          startSync =
              await Navigator.push(
                context,
                MaterialPageRoute<bool>(
                  builder: (_) => Theme(
                    data: appTheme(),
                    child: ChooseCards(board, sync, ids),
                  ),
                ),
              ) ==
              true;
        case LibraryAction.complete:
          final slide = cards[index!];
          cards[index] = Slide.parse({
            ...slide.toJson(),
            'completed': slide.completed != true,
          });
          await _save(board.withCards(cards));
        case LibraryAction.delete:
        case LibraryAction.clear:
          final all = action == LibraryAction.clear;
          final photo = all
              ? cards.any((card) => card.isUpload)
              : cards[index!].isUpload;
          if (!await confirm(
            context,
            all ? 'Clear this board?' : 'Remove this card?',
            [
              if (all)
                'This removes all ${cards.length} cards from this phone.',
              if (photo)
                'Pictures you chose from your photo library stay there. A picture taken with this app’s camera button is saved only on this board, so removing its card deletes it.',
              if (all && sync.tv.value != null)
                'Cards shown on your TV go from there too.'
              else if (!all && _onTv(cards[index!].id))
                'It goes from your TV too.'
              else
                'Cards already on a TV stay there. The next sync asks before removing them.',
            ].join('\n\n'),
            all ? 'Clear board' : 'Remove',
          )) {
            return;
          }
          if (all) {
            cards.clear();
          } else {
            cards.removeAt(index!);
          }
          await _save(board.withCards(cards));
        case LibraryAction.settings:
          final result = await showModalBottomSheet<Board>(
            context: context,
            isScrollControlled: true,
            builder: (_) => Theme(data: appTheme(), child: PlaySettings(board)),
          );
          if (result != null) await _save(result);
        case LibraryAction.send:
          await _initialRecord;
          if (!mounted) return;
          final previous = sync.tv.value?.phone;
          final sent = await Navigator.push(
            context,
            MaterialPageRoute<bool>(
              builder: (_) => Theme(
                data: appTheme(),
                child: SendCards(board, store, sync: sync),
              ),
            ),
          );
          if (!mounted) return;
          startSync = previous != sync.tv.value?.phone;
          if (sent == true) _notice('Sent. Select Done on the TV.');
          if (sent == false && mounted) {
            final fresh = await store.load();
            if (fresh != null && mounted) {
              setState(() {
                current.value = fresh;
                status = 'Synced with TV';
              });
              _notice('Synced. Select Done on the TV.');
            }
          }
        case LibraryAction.publish:
          await _phoneCloud();
        default:
          break;
      }
    } catch (e) {
      _notice(_reason(e));
    } finally {
      if (mounted) {
        setState(() => busy = false);
        if (startSync) _automatic();
      }
    }
  }

  /// The system prepares the photos for a few seconds after its picker closes.
  /// That is part of the change: leaving in that time must not lose them.
  Future<void> _addPhotos({required bool camera}) async {
    final picked = camera
        ? [
            ?await ImagePicker().pickImage(
              source: ImageSource.camera,
              maxWidth: 1920,
              maxHeight: 1920,
            ),
          ]
        : await ImagePicker().pickMultiImage(
            maxWidth: 1920,
            maxHeight: 1920,
            requestFullMetadata: false,
          );
    await _photos(picked);
  }

  Future<void> _recoverPicker() async {
    if (!mounted || busy) return;
    try {
      final lost = await ImagePicker().retrieveLostData();
      if (!mounted || lost.isEmpty || busy) return;
      setState(() => busy = true);
      try {
        await _finish(_photos(lost.files ?? []));
      } finally {
        if (mounted) setState(() => busy = false);
      }
    } catch (e) {
      _notice(_reason(e));
    }
  }

  Future<void> _photos(List<XFile> files) async {
    if (files.isEmpty) return;
    // If the host closed this editor, add to the board as it is saved now.
    final board = mounted ? this.board : await store.load() ?? const Board([]);
    final cards = [...board.cards];
    final before = cards.length;
    final limit = maxCards - before;
    final chosen = files.take(limit).toList();
    Object? problem;
    for (final (i, file) in chosen.indexed) {
      if (mounted) {
        setState(() => status = 'Adding photo ${i + 1} of ${chosen.length}…');
      }
      try {
        final key = await importPhoto(file, store);
        cards.add(Slide(id: newId(), image: key, fit: true));
      } on FileSystemException catch (e) {
        // The next one would fail too. Keep what is already here.
        problem = e;
        break;
      } catch (e) {
        problem = e;
      }
    }
    final added = cards.length - before;
    if (added > 0) {
      await _save(board.withCards(cards));
      await _showAdded(cards.skip(before));
    } else if (mounted) {
      setState(() => status = 'On device');
    }
    if (problem != null) {
      _notice(
        '${chosen.length == 1 ? 'Could not add this photo.' : 'Added $added of ${chosen.length} photos.'} ${problem is FileSystemException ? 'Check free storage, then try again.' : 'Try a JPEG or PNG instead.'}',
      );
    } else if (files.length > limit) {
      _notice('Board full. Only the first $limit photos were added.');
    }
  }

  Future<void> _reorder(int from, int to) async {
    if (busy) return;
    if (to > from) to--;
    final cards = [...board.cards];
    cards.insert(to, cards.removeAt(from));
    final previous = board;
    final updated = board.withCards(cards);
    setState(() {
      busy = true;
      current.value = updated;
    });
    try {
      await _save(updated);
    } catch (e) {
      if (mounted) current.value = previous;
      _notice(_reason(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _offlineInfo() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Offline build'),
      content: const Text(
        'This copy has no Google sign-in configuration. You can still play the sample board and edit cards on a phone. For Drive, follow docs/google-drive.md and rebuild.',
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: const Text('Got it'),
        ),
      ],
    ),
  );

  Future<void> _photoFolder() async {
    final source = PhotoFolder(store, phone.email!);
    final last = await source.lastLink;
    if (!mounted) return;
    final id = await showDialog<String>(
      context: context,
      builder: (_) => Theme(data: appTheme(), child: FolderPrompt(last)),
    );
    if (id == null || !mounted) return;
    final drive = Drive(httpClient, await phone.authorizeFolder());
    final photos = await drive.sourcePhotos(id);
    if (!mounted) return;
    final refresh = source.refresh(
      board: board,
      folder: id,
      photos: photos,
      read: drive.read,
      normalize: (bytes) async =>
          normalizePhoto(await ui.ImmutableBuffer.fromUint8List(bytes), store),
      approve: (added, changed, removed) async {
        if (!mounted) return false;
        return confirm(
          context,
          'Update your phone board?',
          'Add $added, refresh $changed and remove $removed linked photo cards. Your source files and other personal cards stay in place. Publish separately to update Drive TVs.',
          'Update board',
        );
      },
    );
    final before = board.cards.map((c) => c.id).toSet();
    final result = await _finish(refresh);
    if (result != null && mounted) {
      setState(() {
        current.value = result;
        status = 'On device';
      });
      await _showAdded(result.cards.where((c) => !before.contains(c.id)));
      _changed();
      _notice('Folder refreshed. Review your board before publishing.');
    }
  }

  Future<void> _phoneCloud() async {
    if (!phone.configured) {
      await _offlineInfo();
      return;
    }
    final token = await phone.authorize();
    if (!mounted) return;
    final operation = await showModalBottomSheet<LibraryAction>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Google Drive', style: display.copyWith(fontSize: 30)),
              Text(phone.email ?? ''),
              const SizedBox(height: 16),
              const Text(
                'Publish replaces this account’s entire board, including answers, hidden and completed cards. Removed app photos go to Drive trash. Your TV checks every 30 minutes.',
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () => Navigator.pop(sheet, LibraryAction.publish),
                icon: const Icon(Icons.cloud_upload_outlined),
                label: Text('Publish ${board.cards.length} cards'),
              ),
              ListTile(
                leading: const Icon(Icons.cloud_download_outlined),
                title: const Text('Load published board'),
                onTap: () => Navigator.pop(sheet, LibraryAction.load),
              ),
              ListTile(
                leading: const Icon(Icons.folder_open_outlined),
                title: const Text('Refresh photo folder'),
                subtitle: const Text(
                  'Optional · requires additional Drive access',
                ),
                onTap: () => Navigator.pop(sheet, LibraryAction.folder),
              ),
              ListTile(
                leading: const Icon(Icons.logout),
                title: const Text('Sign out and keep local board'),
                onTap: () => Navigator.pop(sheet, LibraryAction.signOut),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || operation == null) return;
    final sync = BoardSync(Drive(httpClient, token), store);
    if (operation == LibraryAction.folder) {
      await _photoFolder();
    } else if (operation == LibraryAction.signOut) {
      await PhotoFolder(store, phone.email!).forget();
      await phone.signOut();
      if (mounted) setState(() => status = 'On device');
    } else if (operation == LibraryAction.load) {
      if (!await confirm(
        context,
        'Load from Drive?',
        'Replace this phone’s local board, including any unpublished changes. Cards that are not on the published board are removed from this phone.',
        'Load board',
      )) {
        return;
      }
      final result = await _finish(sync.pull());
      if (mounted) {
        setState(() {
          current.value = result;
          status = 'From Drive';
        });
        _changed();
      }
    } else {
      final clean = await sync.publish(board);
      if (mounted) setState(() => status = 'Published');
      _notice(
        clean
            ? 'Published. Press ↑ on the TV to refresh now.'
            : 'Published. Some old photos remain in Drive. Retry to clean up.',
      );
    }
  }

  Board _applyPlayback(Board incoming) => _localPlayback == null
      ? incoming
      : incoming.withSavedPlayback(_localPlayback!);

  Future<void> _tvPlayback() async {
    if (!connected || busy) return;
    bool follow = false;
    final selected = await showModalBottomSheet<Board>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => PlaySettings(
        board,
        followPhone: () {
          follow = true;
          Navigator.pop(sheet);
        },
      ),
    );
    if (!mounted || !connected || (!follow && selected == null)) return;
    try {
      await cache.savePlayback(selected);
      if (!mounted) return;
      _localPlayback = selected;
      final defaults = selected ?? await _cachedBoard() ?? const Board([]);
      if (!mounted) return;
      setState(() {
        current.value = board.withPlayback(defaults);
        status =
            '${follow ? "Phone" : "This TV"} · ${durationLabel(board.seconds)} per card';
      });
    } catch (error) {
      _notice(_reason(error));
    }
  }

  Future<String> _refresh([String? initialToken]) async {
    if (busy || _syncing || !foreground || !connected) return status;
    setState(() {
      _syncing = true;
      status = 'Checking Drive…';
    });
    try {
      final token = initialToken ?? await tv.token();
      final result = await BoardSync(Drive(httpClient, token), store).pull();
      if (!mounted) return '';
      final effective = _applyPlayback(result);
      if (effective.encode() != board.encode()) current.value = effective;
      if (_waitingToPlay) _autoplay();
      status =
          'Synced at ${TimeOfDay.now().format(context)}  ·  ${result.cards.length} cards';
    } catch (e) {
      status = _reason(e);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
    return status;
  }

  Future<void> _connect() async {
    if (!tv.configured) {
      await _offlineInfo();
      return;
    }
    if (!await _beginLocalAction() || !mounted) return;
    final attempt = ++pairing;
    try {
      final token = await tv.pair(
        (p) => setState(() => prompt = p),
        () => !mounted || attempt != pairing,
      );
      if (!mounted || attempt != pairing || token == null) return;
      setState(() {
        connected = true;
        current.value = const Board([]);
        busy = false;
        prompt = null;
        status = 'Connected';
      });
      _schedule();
      unawaited(_listen());
      await _refresh(token);
    } catch (e) {
      if (mounted && attempt == pairing) {
        setState(() {
          prompt = null;
          busy = false;
          status = _reason(e);
        });
      }
    }
  }

  Future<void> _disconnect() async {
    if (busy) return;
    if (_syncing) {
      _notice('Wait for this refresh to finish, then disconnect.');
      return;
    }
    setState(() => busy = true);
    try {
      if (!await confirm(
        context,
        'Disconnect this TV?',
        'Remove the saved sign-in and cached board from this TV. Your Drive files will stay in place.',
        'Disconnect',
      )) {
        return;
      }
      final local = await widget.store.load();
      await cache.clear();
      await tv.forget();
      if (mounted) {
        setState(() {
          connected = false;
          _localPlayback = null;
          current.value = local ?? Board.demo;
          status = 'Disconnected';
        });
      }
      _schedule();
      unawaited(_listen());
    } catch (e) {
      if (mounted) setState(() => status = _reason(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_booting) return const ColoredBox(color: Colors.black);
    if (_playing) {
      return PopScope<void>(
        canPop: false,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _leavePlayer();
        },
        child: Player(
          board: board,
          store: store,
          quietStart: _quiet,
          onExit: _leavePlayer,
          refresh: connected ? () => _refresh() : null,
          music: widget.tv ? music : null,
        ),
      );
    }
    return widget.tv
        ? Television(
            board: board,
            store: store,
            status: status,
            prompt: prompt,
            connected: connected,
            busy: busy,
            play: _play,
            connect: _connect,
            receive: () => _local(true),
            pair: _pairPhone,
            manage: () => _local(false),
            music: _music,
            playback: _tvPlayback,
            toggle: _toggleAuto,
            auto: auto,
            driveEnabled: tv.configured,
            refresh: _refresh,
            disconnect: _disconnect,
            cancel: () {
              pairing++;
              setState(() {
                prompt = null;
                busy = false;
              });
            },
          )
        : PopScope<void>(
            canPop: !_writing,
            onPopInvokedWithResult: (popped, _) {
              if (!popped) {
                _notice('Still saving to your board. Wait a moment.');
              }
            },
            child: ListenableBuilder(
              listenable: Listenable.merge([sync.tv, sync.status]),
              builder: (_, _) => Library(
                tv: sync.tv.value,
                tvStatus: sync.status.value,
                board: board,
                store: store,
                action: _action,
                reorder: _reorder,
                driveEnabled: phone.configured,
                busy: busy,
                status: status,
              ),
            ),
          );
  }
}
