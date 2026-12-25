import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../data/auto_rules.dart';
import '../data/auto_sync.dart';
import '../data/board.dart';
import '../data/pairing.dart';
import '../data/receiver.dart';
import '../data/store.dart';
import '../data/tv_channel.dart';
import '../data/tv_host.dart';
import 'art.dart';
import 'awake.dart';
import 'editor.dart';
import 'qr.dart';

String get localNetworkHelp => Platform.isIOS
    ? ' If iPhone asked about devices on your local network, allow it. To change it later, open Settings → Privacy & Security → Local Network.'
    : '';
String get tvNotFound =>
    'Could not find the TV. Open Goals on Glass on it and use the same Wi-Fi.$localNetworkHelp';

/// For a TV that worked before. Once its last phone is removed there, it stops
/// listening and cannot say so.
String get tvNotReached =>
    '$tvNotFound If this phone was removed on the TV, pair again.';

String pairingProblem(Object error) => switch (error) {
  TvDenied() =>
    'This code no longer works. Choose Pair a phone on the TV again and scan the new code.',
  TvChanged() =>
    'This TV already has five paired phones. Remove one there in Manage → Paired phones.',
  TvNoSpace() =>
    'The TV is out of space. Remove some cards there, then choose Pair a phone again.',
  TvRejected() =>
    'The TV could not save the pairing. Choose Pair a phone there again.',
  TvBusy() => 'The TV is busy with another phone. Try again in a moment.',
  TvStranger() =>
    'Another device answered at this address. Choose Pair a phone on the TV again.',
  FileSystemException() => 'Check free storage on this phone, then try again.',
  PlatformException() =>
    'This phone could not save the pairing. Unlock it and scan a new code.',
  _ => tvNotFound,
};

Future<bool> confirmPair(BuildContext context, bool replacing) => confirm(
  context,
  'Pair with this TV?',
  [
    'A paired phone can see, change and remove every card on the TV. The connection is encrypted.',
    'This phone keeps the TV up to date whenever both apps are open on the same Wi-Fi. You choose which cards it shows.',
    if (replacing) 'This replaces the TV you paired before.',
  ].join('\n\n'),
  'Pair',
);

Future<bool?> askTvRemoval(
  BuildContext context,
  int count,
  int of,
) => showDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    scrollable: true,
    title: Text(
      count == of
          ? 'Remove every card from the TV?'
          : 'Remove $count cards from the TV?',
    ),
    content: Text(
      '$count of $of cards on the TV are no longer shown by this phone.\n\nKeep them to show them again. Cards you deleted come back to this phone.',
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Not now'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, true),
        child: Text('Remove $count'),
      ),
      FilledButton(
        autofocus: true,
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Keep them'),
      ),
    ],
  ),
);

Future<void> explainVersions(
  BuildContext context,
  AutoSync sync,
  Board board,
) async {
  final count = sync.status.value.kept;
  final kept = sync.tv.value?.kept;
  final card = board.cards
      .where((c) => kept?.contains(c.id) == true)
      .firstOrNull;
  final name = card == null ? 'A card' : '“${card.label}”';
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('Two versions'),
      content: Text(
        count == 1
            ? '$name changed on this phone and on the TV. The TV’s version is on your board. Your phone’s version is next to it, with Show on TV off. Keep the one you want and remove the other.'
            : '$count cards changed on this phone and on the TV. The TV’s versions are on your board. Your phone’s versions are next to them, with Show on TV off. Keep the ones you want and remove the others.',
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Got it'),
        ),
      ],
    ),
  );
  if (ok == true) await sync.acknowledge();
}

bool hasVersions(TvStatus status) =>
    status.kept > 0 &&
    status.removals == 0 &&
    (status.mood == TvMood.upToDate || status.mood == TvMood.needsYou);

String _checked(BuildContext context, DateTime? time) {
  if (time == null) return 'On your TV';
  final date = time.toLocal();
  final when = DateUtils.isSameDay(date, DateTime.now())
      ? TimeOfDay.fromDateTime(date).format(context)
      : MaterialLocalizations.of(context).formatShortDate(date);
  return 'On your TV · checked $when';
}

String tvLine(BuildContext context, TvStatus status) {
  if (hasVersions(status)) {
    return status.kept == 1
        ? '1 card needs you'
        : '${status.kept} cards need you';
  }
  return switch (status.mood) {
    TvMood.unpaired => '',
    TvMood.choose => 'Choose cards for your TV',
    TvMood.upToDate =>
      status.miss == TvMiss.notFound
          ? _checked(context, status.at)
          : 'On your TV · up to date',
    TvMood.updating => 'Updating your TV…',
    TvMood.waiting when status.waiting == 0 => _checked(context, status.at),
    TvMood.waiting =>
      status.waiting == 1
          ? '1 change waiting for the TV'
          : '${status.waiting} changes waiting for the TV',
    TvMood.needsYou =>
      'Remove ${status.removals} cards from the TV? Tap to choose',
    TvMood.forgotten => 'The TV forgot this phone. Tap to pair again',
    TvMood.full => 'The TV is full. It holds up to $maxCards cards',
    TvMood.phoneFull => 'Your board is full. It holds up to $maxCards cards',
    TvMood.noSpace => 'The TV is out of space',
    TvMood.problem => 'Could not update the TV. Tap to try again',
  };
}

class TvLine extends StatelessWidget {
  const TvLine(this.status, this.tap, {super.key});
  final TvStatus status;
  final VoidCallback tap;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      onTap: tap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          children: [
            const Icon(Icons.tv, size: 17),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                tvLine(context, status),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

List<Widget> cardChecklist(
  List<Slide> cards,
  BoardStore store,
  Set<String> selected,
  ValueChanged<Set<String>> change,
) {
  final all = cards.length == selected.length;
  return [
    if (cards.isNotEmpty)
      Row(
        children: [
          Expanded(child: Text('Cards', style: display.copyWith(fontSize: 25))),
          TextButton(
            onPressed: () => change(all ? {} : cards.map((c) => c.id).toSet()),
            child: Text(all ? 'Deselect all' : 'Select all'),
          ),
        ],
      ),
    for (final c in cards)
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(c.label, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(c.description),
        secondary: SizedBox(
          width: 76,
          height: 46,
          child: Artwork(c, store, thumbnail: true),
        ),
        value: selected.contains(c.id),
        onChanged: (v) => change(
          v == true ? {...selected, c.id} : selected.difference({c.id}),
        ),
      ),
  ];
}

class ChooseCards extends StatefulWidget {
  const ChooseCards(this.board, this.sync, this.suggested, {super.key});
  final Board board;
  final AutoSync sync;
  final Set<String> suggested;
  @override
  State<ChooseCards> createState() => _ChooseCardsState();
}

class _ChooseCardsState extends State<ChooseCards> {
  late final cards = actualBoard(widget.board).cards;
  late Set<String> selected = widget.suggested.intersection(
    cards.map((c) => c.id).toSet(),
  );
  bool saving = false;

  Future<void> _save() async {
    setState(() => saving = true);
    try {
      await widget.sync.choose(selected);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() => saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Check free storage on this phone, then try again.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: !saving,
    child: Scaffold(
      appBar: AppBar(title: const Text('Show on your TV')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          children: [
            Text(
              cards.isEmpty
                  ? 'This phone has no cards of its own yet. Cards on the TV come here now. New ones you add go to the TV too, unless you switch off Show on TV.'
                  : 'Only the cards you check go to the TV, answers included. The others stay on this phone. You can change this later on each card.',
            ),
            const SizedBox(height: 16),
            ...cardChecklist(
              cards,
              widget.sync.store,
              selected,
              (value) => setState(() => selected = value),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
            onPressed: saving ? null : _save,
            child: Text(
              cards.isEmpty
                  ? 'Continue'
                  : selected.isEmpty
                  ? 'Continue without cards'
                  : 'Show ${selected.length} ${selected.length == 1 ? 'card' : 'cards'}',
            ),
          ),
        ),
      ),
    ),
  );
}

class YourTv extends StatelessWidget {
  const YourTv(
    this.sync, {
    super.key,
    required this.update,
    required this.choose,
    required this.send,
    required this.onStatus,
  });
  final AutoSync sync;
  final VoidCallback update, choose, send, onStatus;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Your TV')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          ValueListenableBuilder(
            valueListenable: sync.status,
            builder: (_, status, _) => TvLine(status, onStatus),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: update,
            icon: const Icon(Icons.sync_rounded),
            label: const Text('Update now'),
          ),
          const SizedBox(height: 12),
          ListTile(
            leading: const Icon(Icons.checklist),
            title: const Text('Choose cards'),
            onTap: choose,
          ),
          ListTile(
            leading: const Icon(Icons.qr_code),
            title: const Text('Send with a code'),
            onTap: send,
          ),
          ListTile(
            leading: const Icon(Icons.link_off),
            title: const Text('Forget this TV'),
            onTap: () async {
              if (!await confirm(
                    context,
                    'Forget this TV?',
                    'This phone stops updating the TV. The cards on it stay there, and your board stays here.',
                    'Forget',
                  ) ||
                  !context.mounted) {
                return;
              }
              try {
                await sync.forget();
                if (context.mounted &&
                    ModalRoute.of(context)?.isCurrent == true) {
                  Navigator.pop(context);
                }
              } catch (_) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Check free storage on this phone, then try again.',
                      ),
                    ),
                  );
                }
              }
            },
          ),
        ],
      ),
    ),
  );
}

class PairPhone extends StatefulWidget {
  const PairPhone(
    this.host,
    this.phones, {
    super.key,
    this.allowLoopbackForTest = false,
  });
  final TvHost? host;
  final PairedPhones phones;
  final bool allowLoopbackForTest;
  @override
  State<PairPhone> createState() => _PairPhoneState();
}

class _PairPhoneState extends State<PairPhone> with WidgetsBindingObserver {
  PairCode? code;
  Timer? expiry;
  StreamSubscription<void>? changes;
  Set<String> known = {};
  String info = 'Starting a local connection…';
  bool again = false, finished = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    changes = widget.host?.changes.listen((_) => _changed());
    _offer();
  }

  void _withdraw() {
    expiry?.cancel();
    if (code != null) widget.host?.withdraw();
    code = null;
    unawaited(Awake.keep(this, false));
  }

  void _end(String message, {bool renew = false}) {
    if (!mounted || finished) return;
    _withdraw();
    setState(() {
      info = message;
      again = renew;
    });
  }

  Future<void> _changed() async {
    if (code == null) return;
    try {
      final phones = await widget.phones.read();
      final added = phones.where((p) => !known.contains(p.id)).firstOrNull;
      if (added != null) {
        _end('Paired with ${added.name}', renew: true);
      } else if (code != null && widget.host?.offering == false) {
        _end('This code no longer works', renew: true);
      }
    } on FileSystemException {
      // The offer still expires on its own.
    }
  }

  Future<void> _offer() async {
    setState(() => again = false);
    try {
      if (widget.host == null) {
        _end(
          'This TV could not prepare a secure connection. Free some storage, then choose Pair a phone again.',
        );
        return;
      }
      final phones = await widget.phones.read();
      if (phones.length >= 5) {
        _end(
          'This TV has five paired phones. Remove one in Manage → Paired phones.',
        );
        return;
      }
      known = phones.map((p) => p.id).toSet();
      final ip = widget.allowLoopbackForTest
          ? InternetAddress.loopbackIPv4
          : Receiver.pickAddress([
              for (final network in await NetworkInterface.list(
                type: InternetAddressType.IPv4,
              ))
                for (final address in network.addresses)
                  (network.name, address),
            ]);
      if (!mounted || finished) return;
      if (ip == null) {
        throw const SocketException('No private network');
      }
      code = widget.host!.offer(ip);
      unawaited(Awake.keep(this, true));
      void tick(int seconds) {
        if (seconds <= 0) {
          _end('This code has expired', renew: true);
          return;
        }
        setState(
          () => info =
              'Waiting for your phone · ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
        );
      }

      tick(120);
      expiry = Timer.periodic(
        const Duration(seconds: 1),
        (timer) => tick(120 - timer.tick),
      );
    } catch (_) {
      _end('Connect to a private Wi-Fi or Ethernet network, then try again.');
    }
  }

  void _close() {
    if (finished) return;
    finished = true;
    _withdraw();
    Navigator.pop(context);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.paused) {
      _close();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    changes?.cancel();
    _withdraw();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    onPopInvokedWithResult: (popped, _) {
      if (popped) {
        finished = true;
        _withdraw();
      }
    },
    child: Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final size = min(box.maxWidth * .35, box.maxHeight * .72);
            return Center(
              child: Padding(
                padding: EdgeInsets.all(box.maxWidth * .05),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Large text scrolls. The code, the time left and
                          // the buttons always stay in view.
                          Flexible(
                            child: SingleChildScrollView(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const FittedBox(child: Brand()),
                                  const SizedBox(height: 18),
                                  Text(
                                    'Pair a phone',
                                    style: display.copyWith(fontSize: 34),
                                  ),
                                  const SizedBox(height: 14),
                                  const Text(
                                    'On your phone open the board and choose Send to TV. If it says Your TV, choose that, then Send with a code. Scan this code.',
                                  ),
                                  const SizedBox(height: 10),
                                  const Text(
                                    'A paired phone keeps this TV up to date whenever both apps are open on the same Wi-Fi. It can see, change and remove every card here.',
                                    style: TextStyle(color: citrus),
                                  ),
                                ],
                              ),
                            ),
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
                              if (again)
                                OutlinedButton(
                                  onPressed: _offer,
                                  child: const Text('Show a new code'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (code != null) ...[
                      SizedBox(width: box.maxWidth * .06),
                      Semantics(
                        label: 'Pair a phone',
                        child: CustomPaint(
                          size: Size.square(size),
                          painter: QrPainter(code!.text),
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
