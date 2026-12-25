import 'package:flutter/material.dart';
import '../data/auth.dart';
import '../data/board.dart';
import '../data/store.dart';
import 'art.dart';
import 'startup.dart';

class Television extends StatelessWidget {
  const Television({
    super.key,
    required this.board,
    required this.store,
    required this.status,
    required this.prompt,
    required this.connected,
    required this.play,
    required this.connect,
    required this.refresh,
    required this.disconnect,
    required this.cancel,
    required this.busy,
    required this.receive,
    required this.pair,
    required this.manage,
    required this.music,
    required this.playback,
    required this.toggle,
    required this.auto,
    required this.driveEnabled,
  });
  final Board board;
  final BoardStore store;
  final bool connected, busy, auto, driveEnabled;
  final VoidCallback receive, pair, manage, music, toggle, playback;
  final DevicePrompt? prompt;
  final String status;
  final VoidCallback play, connect, refresh, disconnect, cancel;
  @override
  Widget build(BuildContext context) {
    final first = board.active(DateTime.now()).firstOrNull;
    final code = prompt;
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final pad = box.maxWidth * .055;
            return SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: pad,
                    vertical: box.maxHeight * .07,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Brand(),
                      const SizedBox(height: 23),
                      if (code != null) ...[
                        Text(
                          'Connect your TV',
                          style: display.copyWith(fontSize: 38),
                        ),
                        const SizedBox(height: 22),
                        Text(
                          'On your phone, open ${code.url} and enter',
                          style: const TextStyle(fontSize: 20),
                        ),
                        SelectableText(
                          code.code,
                          style: const TextStyle(
                            fontSize: 42,
                            fontWeight: FontWeight.bold,
                            color: citrus,
                            letterSpacing: 3,
                          ),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Choose the Google account you used to publish this board.',
                        ),
                        const SizedBox(height: 24),
                        FilledButton(
                          autofocus: true,
                          onPressed: cancel,
                          child: const Text('Cancel'),
                        ),
                      ] else ...[
                        Row(
                          children: [
                            Expanded(
                              flex: 1,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    connected
                                        ? 'Your board'
                                        : 'Your goals,\nin sight.',
                                    style: display.copyWith(
                                      fontSize: (box.maxWidth * .055).clamp(
                                        30,
                                        82,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    status,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      color: Color(0xffc9d8d0),
                                    ),
                                  ),
                                  const SizedBox(height: 19),
                                  if (busy)
                                    const LinearProgressIndicator()
                                  else
                                    Wrap(
                                      spacing: 10,
                                      runSpacing: 12,
                                      children: [
                                        if (first != null)
                                          _TvButton(
                                            identical(board, Board.demo)
                                                ? 'Play demo'
                                                : 'Play',
                                            Icons.play_arrow,
                                            play,
                                            autofocus: true,
                                          ),
                                        _TvButton(
                                          'Music',
                                          Icons.music_note,
                                          music,
                                        ),
                                        if (!connected) ...[
                                          _TvButton(
                                            'Manage',
                                            Icons.edit_outlined,
                                            manage,
                                          ),
                                          _TvButton(
                                            'Add from phone',
                                            Icons.qr_code_2,
                                            receive,
                                            autofocus: first == null,
                                          ),
                                          _TvButton(
                                            'Pair a phone',
                                            Icons.phonelink,
                                            pair,
                                          ),
                                        ],
                                        if (connected) ...[
                                          _TvButton(
                                            'Playback',
                                            Icons.tune,
                                            playback,
                                          ),
                                          _TvButton(
                                            'Refresh',
                                            Icons.sync,
                                            refresh,
                                            autofocus: first == null,
                                          ),
                                          _TvButton(
                                            'Disconnect',
                                            Icons.link_off,
                                            disconnect,
                                          ),
                                        ] else if (driveEnabled)
                                          _TvButton(
                                            'Connect Drive',
                                            Icons.link,
                                            connect,
                                          ),
                                        _TvButton(
                                          auto ? 'Autoplay on' : 'Autoplay off',
                                          auto
                                              ? Icons.toggle_on
                                              : Icons.toggle_off,
                                          toggle,
                                        ),
                                        _TvButton(
                                          'TV startup',
                                          Icons.tv,
                                          () => showDialog<void>(
                                            context: context,
                                            builder: (_) =>
                                                TvStartup(autoplay: auto),
                                          ),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                            ),
                            SizedBox(width: pad * .6),
                            Expanded(
                              flex: 1,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(16),
                                child: AspectRatio(
                                  aspectRatio: 16 / 9,
                                  child: first == null
                                      ? const ColoredBox(
                                          color: ink,
                                          child: Icon(
                                            Icons.wb_twilight,
                                            size: 72,
                                            color: citrus,
                                          ),
                                        )
                                      : Artwork(first, store),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),
                        Text(
                          '← →   Change card       OK   Pause / play       ${connected ? '↑   Refresh       ' : ''}↓   Exit',
                          style: const TextStyle(
                            color: Color(0xffc9d8d0),
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _TvButton extends StatelessWidget {
  _TvButton(this.label, this.icon, this.press, {this.autofocus = false})
    : super(key: ValueKey(icon));
  final String label;
  final IconData icon;
  final VoidCallback press;
  final bool autofocus;
  @override
  Widget build(BuildContext context) => FilledButton.icon(
    autofocus: autofocus,
    onPressed: press,
    icon: Icon(icon),
    label: Text(label),
    style: ButtonStyle(
      backgroundColor: WidgetStateProperty.resolveWith(
        (s) =>
            s.contains(WidgetState.focused) ? citrus : const Color(0xff294641),
      ),
      foregroundColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.focused) ? ink : paper,
      ),
    ),
  );
}
