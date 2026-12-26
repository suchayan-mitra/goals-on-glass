import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/auto_sync.dart';
import '../data/board.dart';
import '../data/local_share.dart';
import '../data/pairing.dart';
import '../data/store.dart';
import '../data/tv_sync.dart';
import '../data/unfinished.dart';
import 'art.dart';
import 'awake.dart';
import 'editor.dart';
import 'pair.dart';

/// What went wrong, and the next thing to try.
String deliveryProblem(Object error, {bool syncing = false}) => switch (error) {
  TvUnreachable(expired: true) || TvRefused(status: 403 || 410) =>
    syncing
        ? 'The TV stopped sharing. Choose Sync with phone on the TV and scan the new code.'
        : 'The TV is no longer waiting. Choose Add from phone on the TV and scan the new code.',
  AlreadyPaired() =>
    'This phone already keeps this TV up to date by itself. Choose Done on the TV.',
  TvUnreachable() =>
    'Could not find the TV. Keep the code open there and use the same Wi-Fi.$localNetworkHelp',
  TvRefused(status: 400 || 404) =>
    'The TV could not read this. Update Goals on Glass on the TV to version 0.4 or later.',
  TvRefused(status: 409) =>
    syncing
        ? 'The TV board changed during the review. Review it again.'
        : 'The TV did not accept the cards. It holds up to $maxCards cards and may be out of space.',
  FileSystemException(message: 'Board full') =>
    'There is no room for all the cards. A board holds up to $maxCards.',
  FileSystemException() => 'Check free storage on this phone, then try again.',
  FormatException(message: 'Updated photo needs an explicit send.') =>
    'A linked card has a new photo. Send that card with the Add from phone code first.',
  FormatException() =>
    'The board or a photo could not be read. Update both apps and try again.',
  _ =>
    syncing
        ? 'The connection dropped before the sync finished. Review it again.'
        : 'The connection dropped before the TV confirmed. Send again. Repeats update the same cards.',
};

class SendCards extends StatefulWidget {
  const SendCards(
    this.board,
    this.store, {
    super.key,
    this.parse = TvLink.parse,
    this.sync,
  });
  final AutoSync? sync;
  final Board board;
  final BoardStore store;

  /// Replaced in tests, which connect to this computer.
  final TvLink? Function(String text) parse;
  @override
  State<SendCards> createState() => SendCardsState();
}

@visibleForTesting
class SendCardsState extends State<SendCards> {
  var selected = <String>{};
  bool settings = false, busy = false, scanning = false;
  String? status;
  TvLink? link;
  PairCode? code;
  late final sync = widget.sync ?? AutoSync(widget.store);

  void _parse(String value) {
    link = widget.parse(value);
    code = PairCode.parse(
      value,
      allowLoopbackForTest: sync.allowLoopbackForTest,
    );
    status = null;
  }

  Future<void> _pair() async {
    final target = code;
    if (busy || target == null) return;
    FocusScope.of(context).unfocus();
    if (widget.sync == null) await sync.refresh();
    if (!mounted ||
        !await confirmPair(context, sync.tv.value != null) ||
        !mounted) {
      return;
    }
    _working('Looking for the TV…');
    try {
      final ids = await sync.pair(
        target,
        name: Platform.isIOS ? 'iPhone' : 'Phone',
      );
      if (!mounted) return;
      unawaited(Awake.keep(this, false));
      await Navigator.push(
        context,
        MaterialPageRoute<bool>(
          builder: (_) => Theme(
            data: appTheme(),
            child: ChooseCards(widget.board, sync, ids),
          ),
        ),
      );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      _stopped(pairingProblem(e));
    }
  }

  final linkText = TextEditingController();

  @override
  void dispose() {
    unawaited(Awake.keep(this, false));
    if (widget.sync == null) sync.dispose();
    linkText.dispose();
    super.dispose();
  }

  void _working(String message) {
    unawaited(Awake.keep(this, true));
    setState(() {
      busy = true;
      status = message;
    });
  }

  void _stopped(String message) {
    unawaited(Awake.keep(this, false));
    if (!mounted) return;
    setState(() {
      busy = false;
      status = message;
    });
  }

  /// Say what is about to be deleted on its own, before the full summary.
  Future<bool?> _askRemoval(SyncSide side, int count, int of) async {
    if (!mounted) return null;
    final onTv = side == SyncSide.tv;
    final device = onTv ? 'TV' : 'phone';
    final gone = onTv ? 'this phone' : 'the TV';
    final cards = count == 1 ? 'card' : 'cards';
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(
          count == of && of > 1
              ? 'Delete every card on the $device?'
              : 'Delete $count $cards from the $device?',
        ),
        content: Text(
          '$count of $of ${of == 1 ? 'card' : 'cards'} on the $device ${count == 1 ? 'is' : 'are'} no longer on $gone. Deleting ${count == 1 ? 'it' : 'them'} cannot be undone.\n\n${onTv ? 'Keep them to bring them back to this phone.' : 'Keep them to leave them on this phone only.'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel sync'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('Delete $count'),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: Text(count == 1 ? 'Keep it' : 'Keep them'),
          ),
        ],
      ),
    );
  }

  /// Android scans with Google Play Services, which may first have to download
  /// its scanner and has a camera permission of its own.
  bool get _android => defaultTargetPlatform == TargetPlatform.android;

  Future<void> scan() async {
    if (scanning) return;
    scanning = true;
    FocusScope.of(context).unfocus();
    if (_android) {
      setState(
        () => status =
            'Opening the scanner… The first time can take up to a minute.',
      );
    }
    try {
      final value = await const MethodChannel(
        'goals_on_glass/qr',
      ).invokeMethod<String>('scan');
      // The first download takes a while. By now a pasted code may be in use.
      if (!mounted || busy) return;
      if (value == null) {
        if (_android) {
          setState(
            () => status = 'Scan cancelled. Scan again or paste the TV link.',
          );
        }
        return;
      }
      setState(() {
        _parse(value);
        final invalid = link == null && code == null;
        linkText.text = invalid ? '' : value;
        status = invalid
            ? 'Scan the code on the TV’s Pair a phone or Add from phone screen.'
            : null;
      });
    } catch (e) {
      if (!mounted || busy) return;
      setState(
        () => status = switch (e) {
          PlatformException(code: 'denied') =>
            _android
                ? 'Google Play services has no camera access. Allow it in Settings → Apps → Google Play services → Permissions, or paste the TV link.'
                : 'Camera access is off for this app. Turn it on in the Settings app, or open the code with Camera and copy the TV link.',
          _ =>
            _android
                ? 'Scanner unavailable. It needs Google Play services, and internet the first time. Try again, or paste the TV link.'
                : 'Scanner unavailable. Open the code with Camera and copy the TV link.',
        },
      );
    } finally {
      scanning = false;
    }
  }

  Future<void> _sync() async {
    final target = link;
    if (busy || target == null || !target.canSync) return;
    FocusScope.of(context).unfocus();
    _working('Looking for the TV…');
    try {
      await target.reach();
      if (!mounted) return;
      setState(() => status = 'Checking the TV board…');
      final result = await Unfinished.track(
        TvSync(target, widget.store, paired: sync.tv.value?.display).run(
          widget.board,
          removing: _askRemoval,
          approve: (summary) async =>
              mounted &&
              await confirm(context, 'Sync shared cards?', summary, 'Sync now'),
          progress: (i, total) {
            if (mounted) {
              setState(() => status = 'Receiving photo $i of $total…');
            }
          },
        ),
      );
      if (!mounted) return;
      if (result != null) {
        Navigator.pop(context, false);
      } else {
        _stopped('Sync cancelled. Nothing changed.');
      }
    } catch (e) {
      _stopped(deliveryProblem(e, syncing: true));
    }
  }

  /// The cards are on the TV already, so a failure here is not a failed send.
  /// Without the link a later sync keeps an edited card twice.
  Future<bool> _link(Board sent, Uint8List receipt) async {
    try {
      final linked = await linkSent(widget.store, sent, receipt);
      final display = jsonDecode(utf8.decode(receipt))['display'];
      if (display == sync.tv.value?.display) {
        // Otherwise the next automatic sync takes these cards off again.
        await sync.setShown(selected, true);
      }
      return linked;
    } catch (_) {
      return false;
    }
  }

  Future<void> _send() async {
    final target = link;
    if (busy || target == null || selected.isEmpty) return;
    FocusScope.of(context).unfocus();
    _working('Looking for the TV…');
    try {
      await target.reach();
      if (!mounted) return;
      setState(() => status = 'Sending cards…');
      final board = widget.board.withCards(
        widget.board.cards.where((c) => selected.contains(c.id)).toList(),
      );
      final receipt = await target.send(
        board,
        widget.store,
        applyPlayback: settings,
        progress: (index, total) {
          if (mounted) {
            setState(() => status = 'Sending photo ${index + 1} of $total…');
          }
        },
      );
      if (!await _link(board, receipt)) {
        _stopped(
          'The TV has your cards, but they are not linked for sync. Send them again to link them. If you see this twice, update Goals on Glass on the TV. Until they are linked, syncing an edited card keeps both versions.',
        );
        return;
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _stopped(deliveryProblem(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cards = widget.board.cards;

    final syncing = link?.canSync == true;
    return PopScope<bool>(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Send or sync')),
        bottomNavigationBar: SafeArea(
          child: Padding(
            // Stay above the keyboard, which is open after pasting a code.
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              16 + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (status != null)
                  // Long advice in large text must not push the rest away.
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * .25,
                    ),
                    child: SingleChildScrollView(
                      child: Text(status!, textAlign: TextAlign.center),
                    ),
                  ),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: code != null
                        ? (busy ? null : _pair)
                        : syncing
                        ? (busy ? null : _sync)
                        : busy || link == null || selected.isEmpty
                        ? null
                        : _send,
                    child: Text(
                      code != null
                          ? 'Pair with this TV'
                          : syncing
                          ? 'Review TV sync'
                          : 'Send ${selected.length} ${selected.length == 1 ? 'card' : 'cards'}',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        body: SafeArea(
          child: IgnorePointer(
            ignoring: busy,
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              children: [
                const Text(
                  'Pair once: on the TV choose Pair a phone and scan the code. This phone then keeps the TV up to date by itself.\n\nOr send once: on the TV choose Add from phone. To bring TV photos back and sync edits or deletions, choose Sync with phone on that screen first. Use trusted Wi-Fi. Transfers are unencrypted. Your phone may ask to find devices on your network. Allow it.',
                ),
                if (_android ||
                    defaultTargetPlatform == TargetPlatform.iOS) ...[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: scan,
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Scan TV code'),
                  ),
                ],
                const SizedBox(height: 8),
                const Text(
                  'To paste a link, scan with Camera, open “Send a board from the app” and copy the TV link.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: linkText,
                  autocorrect: false,
                  enableSuggestions: false,
                  obscureText: true,
                  maxLength: 160,
                  onChanged: (s) => setState(() => _parse(s)),
                  decoration: InputDecoration(
                    labelText: 'Paste TV link',
                    helperText:
                        code?.host ??
                        link?.address ??
                        'The code works for a few minutes.',
                    helperMaxLines: 2,
                  ),
                ),
                const SizedBox(height: 12),
                if (code == null)
                  if (syncing)
                    const Text(
                      'Review additions, changes and removals before syncing. New phone-only cards stay private. To send those, use the regular Add from phone code.',
                    )
                  else if (cards.isEmpty)
                    const Text(
                      'Your phone board is empty. Choose Sync with phone on the TV and scan the new code to import its cards.',
                    )
                  else ...[
                    const Text(
                      'Send only the cards you check, including answers. Sending again updates matching cards. Other TV cards stay in place.',
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: settings,
                      title: const Text('Use phone playback settings on TV'),
                      subtitle: const Text(
                        'Includes the category filter and default timing.',
                      ),
                      onChanged: (v) => setState(() => settings = v),
                    ),
                    ...cardChecklist(
                      cards,
                      widget.store,
                      selected,
                      (ids) => setState(() => selected = ids),
                    ),
                  ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
