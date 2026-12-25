import 'dart:async';

import 'package:flutter/material.dart';

import '../data/music.dart';
import 'art.dart';
import 'editor.dart';

/// Choose the music with the TV remote. Each choice plays at once, so that it
/// is picked by ear. Pops with true to add music from a phone.
class MusicScreen extends StatefulWidget {
  const MusicScreen(this.store, {super.key, this.canAdd = true});
  final MusicStore store;
  final bool canAdd;
  @override
  State<MusicScreen> createState() => _MusicScreenState();
}

class _MusicScreenState extends State<MusicScreen> {
  Music? music;
  final _tiles = <String, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    _change(widget.store.read, hear: false);
  }

  @override
  void dispose() {
    unawaited(widget.store.player.stop());
    super.dispose();
  }

  Future<void> _change(
    Future<Music> Function() work, {
    bool hear = true,
  }) async {
    try {
      final next = await work();
      if (!mounted) return;
      final first = music == null;
      setState(() => music = next);
      if (first) _showChosen();
      if (hear) await widget.store.play(next);
    } catch (_) {
      if (!mounted) return;
      setState(() => music ??= const Music());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save. Check free space.')),
      );
    }
  }

  /// A long list opens at the music that plays now.
  void _showChosen() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final tile = _tiles[music?.choice]?.currentContext;
    if (tile != null) Scrollable.ensureVisible(tile, alignment: .5);
  });

  Future<void> _remove(Track track) async {
    if (await confirm(
          context,
          'Remove ${track.name}?',
          'It is deleted from this TV. A copy on your phone stays there.',
          'Remove',
        ) &&
        mounted) {
      await _change(() => widget.store.remove(track.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = music;
    Widget option(
      String choice,
      String title, {
      String? note,
      IconData icon = Icons.music_note,
      Widget? trailing,
    }) {
      final chosen = now!.choice == choice;
      final tile = ListTile(
        key: ValueKey('music-$choice'),
        autofocus: chosen,
        selected: chosen,
        leading: Icon(chosen ? Icons.check_circle : icon),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: note == null ? null : Text(note),
        trailing: trailing,
        onTap: () => _change(() => widget.store.choose(choice)),
      );
      // The same key either way, so that a choice keeps the remote's place.
      return KeyedSubtree(
        key: _tiles.putIfAbsent(choice, GlobalKey.new),
        child: tile,
      );
    }

    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 4),
      child: Text(text, style: display.copyWith(fontSize: 25)),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Background music')),
      body: SafeArea(
        child: now == null
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(38, 4, 38, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Plays during the slideshow and pauses with it. Choose one to hear it.',
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        for (final level in MusicLevel.values)
                          ChoiceChip(
                            label: Text(level.label),
                            avatar: Icon(switch (level) {
                              MusicLevel.quiet => Icons.volume_mute,
                              MusicLevel.medium => Icons.volume_down,
                              MusicLevel.full => Icons.volume_up,
                            }),
                            showCheckmark: false,
                            selected: now.level == level,
                            onSelected: (_) =>
                                _change(() => widget.store.setLevel(level)),
                          ),
                        if (widget.canAdd)
                          FilledButton.tonalIcon(
                            onPressed: () => Navigator.pop(context, true),
                            icon: const Icon(Icons.qr_code_2),
                            label: const Text('Add from phone'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    option('', 'No music', icon: Icons.music_off),
                    if (now.tracks.isNotEmpty) ...[
                      heading('Yours'),
                      if (now.tracks.length > 1)
                        option(
                          allMine,
                          'All of yours in turn',
                          icon: Icons.queue_music,
                        ),
                      for (final track in now.tracks)
                        option(
                          track.id,
                          track.name,
                          trailing: IconButton(
                            tooltip: 'Remove ${track.name}',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => _remove(track),
                          ),
                        ),
                      heading('Built in'),
                    ],
                    for (final MapEntry(:key, :value) in builtInTracks.entries)
                      option(key, value, note: builtInNotes[key]),
                    option(
                      allBuiltIn,
                      'All three in turn',
                      icon: Icons.queue_music,
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
