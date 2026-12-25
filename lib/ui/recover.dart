import 'package:flutter/material.dart';

import '../data/board.dart';
import '../data/store.dart';
import 'art.dart';
import 'editor.dart';

const _unreadable =
    'It may come from a newer version of this app, or its file may be damaged. Updating the app may open it again.';
const _fresh =
    'You can start a new board instead. The old board and its photos stay in this app’s storage, but this version cannot show them. If a TV or phone was paired, pair it again.';

/// The saved board, or an empty one if there is none. When the file cannot be
/// read, nothing changes unless the user asks for a new board. Null means that
/// they chose to leave it alone.
Future<Board?> openBoard(BuildContext context, BoardStore store) async {
  try {
    return await store.load() ?? const Board([]);
  } on FormatException {
    if (!context.mounted) return null;
    if (!await confirm(
      context,
      'This board cannot be opened',
      '$_unreadable\n\n$_fresh',
      'Start a new board',
    )) {
      return null;
    }
    await store.setAside();
    return const Board([]);
  }
}

/// The same choice when the app itself starts with an unreadable board.
class UnreadableBoard extends StatefulWidget {
  const UnreadableBoard({super.key, required this.store, required this.open});
  final BoardStore store;
  final VoidCallback open;

  @override
  State<UnreadableBoard> createState() => _UnreadableBoardState();
}

class _UnreadableBoardState extends State<UnreadableBoard> {
  bool busy = false;
  String? problem;

  Future<void> _start() async {
    setState(() => busy = true);
    try {
      await widget.store.setAside();
      widget.open();
    } on Exception {
      if (!mounted) return;
      setState(() {
        busy = false;
        problem = 'Could not start a new board. Check free storage.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Goals on Glass',
    debugShowCheckedModeBanner: false,
    theme: appTheme(),
    home: Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Brand(),
                  const SizedBox(height: 24),
                  Text(
                    'This board cannot be opened',
                    style: display.copyWith(fontSize: 32),
                  ),
                  const SizedBox(height: 12),
                  const Text('$_unreadable\n\n$_fresh'),
                  const SizedBox(height: 24),
                  FilledButton(
                    autofocus: true,
                    onPressed: busy ? null : _start,
                    child: const Text('Start a new board'),
                  ),
                  if (problem != null) ...[
                    const SizedBox(height: 12),
                    Text(problem!),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
