// Goals on Glass was created by Suchayan Mitra.
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'goals_on_glass.dart';
import 'ui/recover.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const forceTv = bool.fromEnvironment('TV_PREVIEW');
  final isTv =
      forceTv ||
      (Platform.isAndroid &&
          await const MethodChannel(
                'goals_on_glass/device',
              ).invokeMethod<bool>('isTV') ==
              true);
  final root = await getApplicationSupportDirectory();
  final store = BoardStore(
    Directory('${root.path}/${isTv ? 'display' : 'editor'}'),
  );
  Board? saved;
  try {
    saved = await store.load();
  } on FormatException {
    runApp(
      UnreadableBoard(
        store: store,
        open: () => runApp(GlassApp(store: store, tv: isTv)),
      ),
    );
    return;
  }
  runApp(GlassApp(store: store, initial: saved ?? Board.demo, tv: isTv));
}
