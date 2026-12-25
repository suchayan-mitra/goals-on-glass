import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/services.dart';

import '../data/pairing.dart';
import '../data/store.dart';
import '../data/tv_host.dart';
import '../data/tv_sync.dart';
import 'editor.dart';

/// One queue owns both the listening socket and the service announcement.
class TvListener {
  TvListener(this.store, this.holder, {this.allowLoopbackForTest = false});
  final BoardStore store;
  final BoardHolder holder;
  final bool allowLoopbackForTest;
  late final phones = PairedPhones(store);
  static const _channel = MethodChannel('goals_on_glass/host');
  TvHost? host;
  StreamSubscription<void>? _changes;
  Future<void> _queue = Future.value();
  bool _enabled = false, _offering = false;

  Future<void> update({required bool enabled, required bool offering}) {
    _enabled = enabled;
    _offering = offering;
    if (!enabled) host?.withdraw();
    return _queue = _queue.then((_) async {
      try {
        if (!enabled || !offering && (await phones.read()).isEmpty) {
          await _stop();
        } else if (host == null && _enabled) {
          await _start();
        }
      } catch (_) {
        // Retry when the app is shown again.
      }
    });
  }

  Future<void> _start() async {
    final identity = await TvIdentity.load(store, () async {
      final pem = await _channel.invokeMapMethod<String, String>('identity');
      return (certificate: pem!['certificate']!, key: pem['key']!);
    });
    if (!_enabled || !_offering && (await phones.read()).isEmpty) return;
    final name = await displayId(store);
    final opened = await TvHost.open(
      identity: identity,
      phones: phones,
      store: store,
      holder: holder,
      normalize: (data) async =>
          normalizePhoto(await ui.ImmutableBuffer.fromUint8List(data), store),
      allowLoopbackForTest: allowLoopbackForTest,
    );
    host = opened;
    _changes = opened.changes.listen((_) {
      unawaited(update(enabled: _enabled, offering: _offering));
    });
    try {
      await _channel.invokeMethod<void>('announce', {
        'name': name,
        'port': opened.port,
      });
    } catch (_) {
      // A paired phone can still reach the saved address.
    }
  }

  Future<void> _stop() async {
    final previous = host;
    if (previous == null) return;
    host = null;
    await _changes?.cancel();
    try {
      await _channel.invokeMethod<void>('withdraw');
    } catch (_) {
      // Discovery is optional.
    } finally {
      await previous.close();
    }
  }
}
