import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'art.dart';
import 'editor.dart';

const tvDevice = MethodChannel('goals_on_glass/device');

/// The launcher is an independent, opt-in Android setting. Keep its recovery
/// controls available even when Autoplay is switched off.
class TvStartup extends StatefulWidget {
  const TvStartup({super.key, required this.autoplay});
  final bool autoplay;

  @override
  State<TvStartup> createState() => _TvStartupState();
}

class _TvStartupState extends State<TvStartup> with WidgetsBindingObserver {
  String state = 'loading';
  String? note;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _read();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _read();
  }

  Future<void> _read() async {
    var next = 'unavailable';
    try {
      next = await tvDevice.invokeMethod<String>('homeState') ?? next;
    } on PlatformException {
      // Some TV firmware restricts access to the Home role.
    } on MissingPluginException {
      // Preview mode on a non-Android platform.
    }
    if (mounted) setState(() => state = next);
  }

  Future<void> _action(String action) async {
    if (busy) return;
    if (action == 'chooseHome') {
      final approved = await confirm(
        context,
        'Use this as your Home screen?',
        'Android will offer a choice. Selecting Goals on Glass changes what the Home button opens. To undo it, press Down, open TV startup and select Remove Home option.',
        'Continue',
      );
      if (!mounted || !approved) return;
    }
    setState(() => busy = true);
    bool success = false;
    try {
      success = await tvDevice.invokeMethod<bool>(action) ?? false;
    } on PlatformException {
      // Fall back to opening the app from the normal TV launcher.
    } on MissingPluginException {
      // No platform Home settings available in a preview.
    }
    if (!mounted) return;
    setState(() {
      busy = false;
      note = !success && action == 'dreamSettings'
          ? 'No screensaver picker opened. Check System → Ambient mode. Some TVs only offer Google’s choices.'
          : !success
          ? 'This TV could not open that option. Use the TV settings on your remote.'
          : action == 'removeHome'
          ? 'Removed. Press Home and select your normal launcher if prompted.'
          : null;
    });
    await _read();
  }

  @override
  Widget build(BuildContext context) {
    final registered = state == 'selected' || state == 'offered';
    final info = switch (state) {
      'selected' =>
        'Goals on Glass is your Home app. Press Down during playback to return here.',
      'offered' =>
        'Android has this app as a Home option. The TV has not confirmed it as the default.',
      'available' =>
        'For a dedicated display, you can ask Android to open this app when Home starts. Some TVs keep their own launcher.',
      'loading' => 'Checking Home options…',
      _ =>
        'This device does not offer Home selection here. On a TV with an external box, you can use the last HDMI input.',
    };
    return AlertDialog(
      title: Text('TV startup', style: display.copyWith(fontSize: 32)),
      scrollable: true,
      content: SizedBox(
        width: 540,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.autoplay
                  ? 'Autoplay is on. Opening this app starts your slideshow.'
                  : 'Turn on Autoplay in the TV menu to skip the menu on launch.',
            ),
            const SizedBox(height: 12),
            Text(info),
            const SizedBox(height: 16),
            Text(
              'When the TV is idle',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            const Text(
              'Choose Goals on Glass in Android’s screensaver list if available. Anyone nearby can see photos from this TV’s local board. Home stays unchanged.',
            ),
            TextButton.icon(
              icon: const Icon(Icons.photo_library_outlined),
              onPressed: busy ? null : () => _action('dreamSettings'),
              label: const Text('Screensaver settings'),
            ),
            if (note != null) ...[const SizedBox(height: 12), Text(note!)],
          ],
        ),
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
        if (registered) ...[
          TextButton(
            onPressed: busy ? null : () => _action('tvSettings'),
            child: const Text('Android settings'),
          ),
          TextButton(
            onPressed: busy ? null : () => _action('removeHome'),
            child: const Text('Remove Home option'),
          ),
        ],
        if (widget.autoplay && (state == 'available' || state == 'offered'))
          FilledButton(
            onPressed: busy ? null : () => _action('chooseHome'),
            child: const Text('Choose Home app'),
          ),
      ],
    );
  }
}
