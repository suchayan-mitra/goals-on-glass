import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../data/board.dart';
import '../data/music.dart';
import '../data/store.dart';
import 'art.dart';
import 'awake.dart';

class Player extends StatefulWidget {
  const Player({
    super.key,
    required this.board,
    required this.store,
    this.startId,
    this.refresh,
    this.quietStart = false,
    this.onExit,
    this.music,
  });
  final Board board;
  final BoardStore store;
  final String? startId;
  final Future<String> Function()? refresh;
  final bool quietStart;
  final VoidCallback? onExit;

  /// The music on this display. Phones have none.
  final MusicStore? music;
  @override
  State<Player> createState() => _PlayerState();
}

class _PlayerState extends State<Player> with WidgetsBindingObserver {
  final random = Random();
  final focus = FocusNode();
  Timer? next, hide, schedule, revealTimer;
  bool revealed = false;
  bool paused = false, foreground = true, controls = true;
  late List<Slide> queue;
  int index = 0;
  String? message;
  Music music = const Music();
  bool muted = false;
  Slide? get current => queue.isEmpty ? null : queue[index];
  Board get board => widget.board;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    queue = [];
    _rebuild(widget.startId);
    controls = !widget.quietStart;
    if (controls) _show();
    _immersive(true);
    _start();
    _readMusic();
  }

  Future<void> _readMusic() async {
    try {
      final chosen = await widget.music?.read();
      if (chosen == null || !mounted) return;
      setState(() => music = chosen);
      _updateAwake();
    } catch (_) {
      // The cards matter more than the music.
    }
  }

  Future<void> _immersive(bool playing) async {
    try {
      if (playing || mounted) {
        await SystemChrome.setEnabledSystemUIMode(
          playing ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
        );
      }
    } on MissingPluginException {
      /* Widget test or unsupported target. */
    } on PlatformException {
      /* Display remains usable with system sleep policy. */
    }
  }

  /// The screen stays on, and the music plays, only while cards change.
  void _updateAwake({bool exiting = false}) {
    final playing = !exiting && !paused && foreground && queue.isNotEmpty;
    unawaited(Awake.keep(this, playing));
    final player = widget.music?.player;
    if (player == null || !music.on) return;
    unawaited(
      exiting
          ? player.stop()
          : playing && !muted
          ? widget.music!.play(music)
          : player.pause(),
    );
  }

  void _toggleMusic() {
    setState(() {
      muted = !muted;
      _show(muted ? 'Music off' : 'Music on');
    });
    _updateAwake();
  }

  void _rebuild(String? id) {
    revealed = false;
    queue = board.active(DateTime.now());
    _updateAwake();
    if (board.shuffle) queue.shuffle(random);
    index = max(0, queue.indexWhere((c) => c.id == id));
  }

  void _start() {
    schedule?.cancel();
    schedule = Timer.periodic(const Duration(minutes: 1), (_) {
      final active = board.active(DateTime.now());
      if (active.length != queue.length || !queue.every(active.contains)) {
        setState(() => _rebuild(current?.id));
        _arm();
      }
    });
    _arm();
  }

  void _arm() {
    next?.cancel();
    revealTimer?.cancel();
    final item = current;
    if (!foreground || paused || item == null) return;
    final duration = Duration(seconds: item.seconds ?? board.seconds);
    final flashcard = item.answer.isNotEmpty;
    if (flashcard && !revealed) {
      revealTimer = Timer(duration ~/ 2, () => setState(() => revealed = true));
    }
    if (queue.length > 1 || flashcard) {
      next = Timer(revealed ? duration ~/ 2 : duration, () => _move(1));
    }
    if (queue.length > 1) {
      final upcoming = queue[(index + 1) % queue.length];
      if (upcoming.image != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              foreground &&
              !paused &&
              queue.length > 1 &&
              queue[(index + 1) % queue.length] == upcoming) {
            precacheImage(
              Artwork.photo(upcoming, widget.store),
              context,
              onError: (_, _) {},
            );
          }
        });
      }
    }
  }

  void _show([String? notice]) {
    hide?.cancel();
    controls = true;
    message = notice;
    hide = Timer(const Duration(seconds: 4), () {
      if (mounted) {
        setState(() {
          controls = false;
          message = null;
        });
      }
    });
  }

  void _move(int delta, {bool manual = false}) {
    setState(() {
      revealed = false;
      if (queue.isNotEmpty) index = (index + delta) % queue.length;
      if (manual) _show();
    });
    _arm();
  }

  void _toggle() {
    setState(() {
      paused = !paused;
      _show();
    });
    _updateAwake();
    _arm();
  }

  void _exit() {
    if (widget.onExit != null) {
      widget.onExit!();
    } else {
      Navigator.maybePop(context);
    }
  }

  Future<void> _refresh() async {
    if (widget.refresh == null) return;
    setState(() => _show('Checking Drive…'));
    final status = await widget.refresh!();
    if (mounted) setState(() => _show(status));
  }

  @override
  void didUpdateWidget(Player oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.board != board) {
      _rebuild(current?.id);
      _arm();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground) {
      setState(() => _rebuild(current?.id));
      _start();
    } else {
      next?.cancel();
      revealTimer?.cancel();
      schedule?.cancel();
      _updateAwake();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _updateAwake(exiting: true);
    _immersive(false);
    next?.cancel();
    revealTimer?.cancel();
    hide?.cancel();
    schedule?.cancel();
    focus.dispose();
    super.dispose();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowLeft:
      case LogicalKeyboardKey.mediaTrackPrevious:
        _move(-1, manual: true);
      case LogicalKeyboardKey.arrowRight:
      case LogicalKeyboardKey.mediaTrackNext:
        _move(1, manual: true);
      case LogicalKeyboardKey.select:
      case LogicalKeyboardKey.enter:
      case LogicalKeyboardKey.mediaPlayPause:
      case LogicalKeyboardKey.space:
        _toggle();
      case LogicalKeyboardKey.arrowUp when widget.refresh == null:
      case LogicalKeyboardKey.keyM:
        if (music.on) _toggleMusic();
      case LogicalKeyboardKey.arrowUp:
      case LogicalKeyboardKey.keyR:
        _refresh();
      case LogicalKeyboardKey.escape:
      case LogicalKeyboardKey.arrowDown:
        _exit();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final item = current;
    final visible = controls || paused || item == null;
    final hint = widget.refresh != null
        ? '↑ Sync    •    ↓ Exit'
        : music.on
        ? '↑ Music ${muted ? 'on' : 'off'}    •    ↓ Exit'
        : '';
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        focusNode: focus,
        autofocus: true,
        onKeyEvent: _key,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(_show),
          onHorizontalDragEnd: (e) =>
              _move((e.primaryVelocity ?? 0) < 0 ? 1 : -1, manual: true),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (item == null)
                const Center(
                  child: Text(
                    'No cards scheduled right now.',
                    style: TextStyle(color: paper, fontSize: 22),
                  ),
                )
              else
                AnimatedSwitcher(
                  duration: Duration(milliseconds: board.fade ? 650 : 0),
                  layoutBuilder: (active, old) =>
                      Stack(fit: StackFit.expand, children: [...old, ?active]),
                  child: Artwork(
                    item,
                    widget.store,
                    reveal: revealed,
                    key: ValueKey(item.id),
                  ),
                ),
              if (visible)
                Align(
                  alignment: Alignment.bottomCenter,
                  child: SafeArea(
                    minimum: const EdgeInsets.all(12),
                    child: ExcludeFocus(
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(28),
                          color: Colors.black.withValues(alpha: .74),
                        ),
                        child: IconTheme(
                          data: const IconThemeData(color: paper),
                          child: Wrap(
                            alignment: WrapAlignment.center,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              IconButton(
                                onPressed: _exit,
                                tooltip: 'Exit',
                                icon: const Icon(Icons.close),
                              ),
                              if (item != null) ...[
                                IconButton(
                                  onPressed: () => _move(-1, manual: true),
                                  tooltip: 'Previous',
                                  icon: const Icon(Icons.skip_previous_rounded),
                                ),
                                IconButton(
                                  onPressed: _toggle,
                                  tooltip: paused ? 'Resume' : 'Pause',
                                  icon: Icon(
                                    paused
                                        ? Icons.play_arrow_rounded
                                        : Icons.pause_rounded,
                                  ),
                                ),
                                IconButton(
                                  onPressed: () => _move(1, manual: true),
                                  tooltip: 'Next',
                                  icon: const Icon(Icons.skip_next_rounded),
                                ),
                                Text(
                                  '${index + 1} / ${queue.length}',
                                  style: const TextStyle(color: paper),
                                ),
                              ],
                              if (music.on)
                                IconButton(
                                  onPressed: _toggleMusic,
                                  tooltip: muted ? 'Music on' : 'Music off',
                                  icon: Icon(
                                    muted ? Icons.music_off : Icons.music_note,
                                  ),
                                ),
                              if (widget.refresh != null)
                                IconButton(
                                  onPressed: _refresh,
                                  tooltip: 'Refresh',
                                  icon: const Icon(Icons.refresh),
                                ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                child: Text(
                                  message ?? hint,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(color: paper),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
