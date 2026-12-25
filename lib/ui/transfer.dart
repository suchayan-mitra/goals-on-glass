import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/board.dart';
import '../data/local_share.dart';
import '../data/music.dart';
import '../data/receiver.dart';
import '../data/store.dart';
import '../data/tv_sync.dart';
import 'art.dart';
import 'awake.dart';
import 'editor.dart';
import 'qr.dart';

class Transfer extends StatefulWidget {
  const Transfer(this.store, this.board, {super.key, this.music});
  final BoardStore store;
  final MusicStore? music;
  final Board board;
  @override
  State<Transfer> createState() => _TransferState();
}

class _TransferState extends State<Transfer> with WidgetsBindingObserver {
  Receiver? receiver;
  Timer? expiry;
  String info = 'Starting a local connection…';
  late Board board = widget.board;
  int added = 0;
  late final incoming = IncomingCards(widget.store, _normalize);
  bool finished = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(Awake.keep(this, true));
    _open();
  }

  Future<void> _open() async {
    try {
      final page = await rootBundle.loadString('assets/send.html');
      final server = await Receiver.open(
        page,
        _accept,
        receiveBoard: _acceptBoard,
        receipt: () => boardReceipt(widget.store, incoming),
        receiveMusic: widget.music == null ? null : _acceptMusic,
      );
      if (!mounted || finished) {
        await server.close();
        return;
      }
      setState(() {
        receiver = server;
        info = 'Waiting for your phone';
      });
      expiry = Timer(const Duration(minutes: 10), _close);
    } on SocketException {
      if (mounted) {
        setState(
          () => info =
              'Connect to a private Wi-Fi or Ethernet network, then try again.',
        );
      }
    }
  }

  bool get sharing => receiver?.syncLink != null;
  late final shared = SharedTvBoard(widget.store, () => board, (updated) {
    board = updated;
    incoming.reset();
    if (mounted) setState(() => info = 'Synced · ${board.cards.length} cards');
  });

  Future<void> _share() async {
    if (sharing) {
      setState(() => receiver?.share(null));
      return;
    }
    final ok = await confirm(
      context,
      'Share your TV board?',
      'Anyone with the new code can read all local photos, answers and hidden cards, and can edit or delete them. Use only on trusted Wi-Fi. The code expires with this session.',
      'Show sync code',
    );
    if (!mounted || finished) return;
    if (ok) setState(() => receiver?.share(shared.handle));
  }

  Future<bool> _acceptBoard(String route, Uint8List data) async {
    if (finished) return false;
    if (route == '/asset') return incoming.stage(data);
    final update = await incoming.apply(board, data);
    if (update == null) return false;
    board = update;
    if (mounted) {
      setState(() => info = 'Board updated · ${board.cards.length} cards');
    }
    return true;
  }

  Future<int> _acceptMusic(String name, Stream<List<int>> data) async {
    if (finished) return HttpStatus.gone;
    void show(String text) {
      if (mounted) setState(() => info = text);
    }

    show('Receiving music…');
    try {
      final track = await widget.music!.add(name, data);
      show('Added music · ${track.name}');
      return HttpStatus.created;
    } on MusicRefused catch (e) {
      show('That music was not added');
      return switch (e.reason) {
        MusicRefusal.full => HttpStatus.conflict,
        MusicRefusal.noSpace => HttpStatus.insufficientStorage,
        MusicRefusal.tooLarge => HttpStatus.requestEntityTooLarge,
        MusicRefusal.unreadable => HttpStatus.unsupportedMediaType,
      };
    } catch (_) {
      show('The phone stopped sending. Try again.');
      return HttpStatus.badRequest;
    }
  }

  Future<String> _normalize(Uint8List png) async {
    final codec = await ui.instantiateImageCodec(png);
    try {
      final frame = await codec.getNextFrame();
      try {
        final bytes = await frame.image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (bytes == null) throw const FormatException('Invalid image');
        return await widget.store.addPhoto(bytes.buffer.asUint8List());
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  Future<bool> _accept(String? text, Uint8List? png) async {
    if (finished || board.cards.length >= maxCards) return false;
    final image = png == null ? null : await _normalize(png);
    incoming.reset();
    final next = board.withCards([
      if (!identical(board, Board.demo)) ...board.cards,
      Slide(id: newId(), image: image, text: text ?? '', fit: true),
    ]);
    await widget.store.save(next);
    board = next;
    added++;
    if (mounted) {
      setState(() => info = 'Received $added ${added == 1 ? 'card' : 'cards'}');
    }
    return true;
  }

  Future<void> _close() async {
    if (finished) return;
    finished = true;
    expiry?.cancel();
    await receiver?.close();
    try {
      await widget.store.prune(board);
    } on FileSystemException {
      /* Next save retries. */
    }
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) {
      Navigator.popUntil(context, (candidate) => candidate == route);
    }
    if (mounted) Navigator.pop(context, board);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _close();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(Awake.keep(this, false));
    expiry?.cancel();
    if (!finished) receiver?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<Board>(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _close();
    },
    child: Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final size = min(box.maxWidth * .35, box.maxHeight * .72);
            return Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(box.maxWidth * .05),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Brand(),
                          const SizedBox(height: 18),
                          Text(
                            sharing
                                ? 'Sync with phone'
                                : 'Scan to add cards or music',
                            style: display.copyWith(fontSize: 34),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            sharing
                                ? 'In the phone editor choose Sync TV and scan this code. Anyone with it can view, edit or remove TV cards. Select Done to end access.'
                                : 'Use your phone camera on the same Wi-Fi. Anyone with this code can add music, and add or update cards, for 10 minutes or until you select Done.',
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'Trusted networks only. Transfers use unencrypted local HTTP.',
                            style: TextStyle(color: citrus),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            info,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 18,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Wrap(
                            spacing: 12,
                            runSpacing: 6,
                            children: [
                              FilledButton(
                                autofocus: true,
                                onPressed: _close,
                                child: const Text('Done'),
                              ),
                              if (receiver != null &&
                                  !identical(board, Board.demo))
                                OutlinedButton(
                                  onPressed: _share,
                                  child: Text(
                                    sharing ? 'Stop sync' : 'Sync with phone',
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (receiver != null) ...[
                      SizedBox(width: box.maxWidth * .06),
                      Semantics(
                        label: 'Temporary upload link',
                        child: CustomPaint(
                          size: Size.square(size),
                          painter: QrPainter(
                            receiver!.syncLink ?? receiver!.link,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}
