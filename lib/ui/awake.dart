import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Keep the display on while a slideshow plays or cards are on their way.
/// Nothing is released that this app did not ask for.
class Awake {
  static final _holders = <Object>{};

  static Future<void> keep(Object holder, bool on) async {
    final held = _holders.isNotEmpty;
    on ? _holders.add(holder) : _holders.remove(holder);
    if (!held && _holders.isEmpty) return;
    try {
      await WakelockPlus.toggle(enable: _holders.isNotEmpty);
    } on MissingPluginException {
      // Everything else works without the native plug-in.
    } on PlatformException {
      // The device controls its own sleep policy.
    }
  }
}
