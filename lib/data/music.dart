import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import 'board.dart';

const maxTracks = 30;
const maxTrackBytes = 60 * 1024 * 1024;
const maxMusicBytes = 500 * 1024 * 1024;

/// Tracks inside the TV app. `tool/make_music.dart` composes them.
const builtInTracks = {
  'first_light': 'First light',
  'still_water': 'Still water',
  'evening_glow': 'Evening glow',
};
const builtInNotes = {
  'first_light': 'Piano',
  'still_water': 'Slow strings, bells and waves',
  'evening_glow': 'Electric piano',
};

/// Choices that play more than one track.
const allBuiltIn = 'built-in', allMine = 'mine';

enum MusicLevel {
  quiet('Quiet', .16),
  medium('Medium', .42),
  full('Full', 1);

  const MusicLevel(this.label, this.volume);
  final String label;
  final double volume;
}

typedef Track = ({String id, String type, String name});

class Music {
  const Music({
    this.choice = '',
    this.level = MusicLevel.medium,
    this.tracks = const [],
  });

  /// Empty for no music, a built-in track, one of [tracks], [allBuiltIn] or
  /// [allMine].
  final String choice;
  final MusicLevel level;
  final List<Track> tracks;
  bool get on => choice.isNotEmpty;

  Music copyWith({String? choice, MusicLevel? level, List<Track>? tracks}) =>
      Music(
        choice: choice ?? this.choice,
        level: level ?? this.level,
        tracks: tracks ?? this.tracks,
      )._settled();

  /// A choice can outlive its track. Play nothing then.
  Music _settled() {
    final known =
        choice.isEmpty ||
        choice == allBuiltIn ||
        builtInTracks.containsKey(choice) ||
        choice == allMine && tracks.isNotEmpty ||
        tracks.any((t) => t.id == choice);
    return known ? this : Music(level: level, tracks: tracks);
  }
}

/// Why a file did not become a track.
enum MusicRefusal { full, noSpace, tooLarge, unreadable }

class MusicRefused implements Exception {
  const MusicRefused(this.reason);
  final MusicRefusal reason;
}

/// Music stays on the TV that plays it. It is not part of the board, so phones
/// that pair with this TV neither see it nor change it.
class MusicStore {
  MusicStore(this.dir, {this.player = const MusicPlayer()});
  final Directory dir;
  final MusicPlayer player;
  File get _index => File('${dir.path}/music.json');
  File file(Track t) => File('${dir.path}/${t.id}.${t.type}');

  Future<void> _turn = Future.value();
  Future<T> _inTurn<T>(Future<T> Function() work) {
    final result = _turn.then((_) => work());
    _turn = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<Music> read() => _inTurn(_read);

  Future<Music> _read() async {
    if (!await _index.exists()) return const Music();
    try {
      final v = jsonDecode(await _index.readAsString()) as Map<String, dynamic>;
      final tracks = <Track>[];
      for (final t in v['tracks'] as List) {
        final track = (
          id: t['id'] as String,
          type: t['type'] as String,
          name: t['name'] as String,
        );
        if (hashPattern.hasMatch(track.id) &&
            _types.contains(track.type) &&
            await file(track).exists()) {
          tracks.add(track);
        }
      }
      return Music(
        choice: v['choice'] as String,
        level: MusicLevel.values.asNameMap()[v['level']] ?? MusicLevel.medium,
        tracks: List.unmodifiable(tracks),
      )._settled();
    } on FormatException {
      return const Music();
    } on TypeError {
      return const Music();
    }
  }

  Future<Music> _write(Music music) async {
    await dir.create(recursive: true);
    final part = File('${_index.path}.part');
    await part.writeAsString(
      jsonEncode({
        'version': 1,
        'choice': music.choice,
        'level': music.level.name,
        'tracks': [
          for (final t in music.tracks)
            {'id': t.id, 'type': t.type, 'name': t.name},
        ],
      }),
      flush: true,
    );
    await part.rename(_index.path);
    return music;
  }

  Future<Music> choose(String choice) =>
      _inTurn(() async => _write((await _read()).copyWith(choice: choice)));

  Future<Music> setLevel(MusicLevel level) =>
      _inTurn(() async => _write((await _read()).copyWith(level: level)));

  Future<Music> remove(String id) => _inTurn(() async {
    final before = await _read();
    final next = await _write(
      before.copyWith(
        tracks: [
          for (final t in before.tracks)
            if (t.id != id) t,
        ],
      ),
    );
    await _prune(next);
    return next;
  });

  /// Keep a file that a phone sends, and play it from now on. Nothing changes
  /// unless this TV can play it.
  Future<Track> add(String name, Stream<List<int>> data) => _inTurn(() async {
    final before = await _read();
    if (before.tracks.length >= maxTracks) {
      throw const MusicRefused(MusicRefusal.full);
    }
    var room = maxMusicBytes;
    for (final t in before.tracks) {
      room -= await file(t).length();
    }
    await dir.create(recursive: true);
    final part = File('${dir.path}/incoming.part');
    try {
      final (id, type) = await _receive(part, data, room);
      final track = (id: id, type: type, name: trackName(name));
      final known = before.tracks.any((t) => t.id == id);
      if (!known) {
        if (!await player.canPlay(part.path)) {
          throw const MusicRefused(MusicRefusal.unreadable);
        }
        await part.rename(file(track).path);
      }
      final tracks = [
        for (final t in before.tracks)
          if (t.id != id) t,
        track,
      ];
      await _prune(
        await _write(
          before.copyWith(
            tracks: tracks,
            choice: tracks.length == 1 ? id : allMine,
          ),
        ),
      );
      return track;
    } on FileSystemException {
      throw const MusicRefused(MusicRefusal.noSpace);
    } finally {
      try {
        if (await part.exists()) await part.delete();
      } on FileSystemException {
        // The next song replaces it.
      }
    }
  });

  Future<(String, String)> _receive(
    File part,
    Stream<List<int>> data,
    int room,
  ) async {
    final hash = _Hash();
    final head = <int>[];
    final out = await part.open(mode: FileMode.write);
    var size = 0;
    MusicRefusal? refused;
    try {
      // Read to the end even after a refusal. A phone that is cut off cannot
      // tell a bad file from a lost connection.
      await for (final bytes in data) {
        size += bytes.length;
        if (refused != null) continue;
        if (size > maxTrackBytes) {
          refused = MusicRefusal.tooLarge;
        } else if (size > room) {
          refused = MusicRefusal.full;
        } else {
          if (head.length < 12) head.addAll(bytes.take(12 - head.length));
          hash.input.add(bytes);
          try {
            await out.writeFrom(bytes);
          } on FileSystemException {
            refused = MusicRefusal.noSpace;
          }
        }
      }
      if (refused == null) await out.flush();
    } finally {
      await out.close();
    }
    final type = musicType(head);
    if (refused == null && type == null) refused = MusicRefusal.unreadable;
    if (refused != null) throw MusicRefused(refused);
    hash.input.close();
    return (hash.value, type!);
  }

  Future<void> _prune(Music music) async {
    final keep = {for (final t in music.tracks) '${t.id}.${t.type}'};
    await for (final entity in dir.list(followLinks: false)) {
      final name = entity.uri.pathSegments.last;
      if (entity is! File ||
          !_trackFile.hasMatch(name) ||
          keep.contains(name)) {
        continue;
      }
      try {
        await entity.delete();
      } on FileSystemException {
        // Removed with the next change.
      }
    }
  }

  /// What the TV's player opens for this choice, in order.
  List<String> sources(Music music) => switch (music.choice) {
    '' => const [],
    allBuiltIn => [for (final id in builtInTracks.keys) 'builtin:$id'],
    allMine => [for (final t in music.tracks) file(t).path],
    final id when builtInTracks.containsKey(id) => ['builtin:$id'],
    final id => [
      for (final t in music.tracks)
        if (t.id == id) file(t).path,
    ],
  };

  Future<void> play(Music music) => music.on
      ? player.play(sources(music), music.level.volume)
      : player.stop();
}

class _Hash {
  _Hash() {
    input = sha256.startChunkedConversion(
      ChunkedConversionSink.withCallback((all) => value = '${all.single}'),
    );
  }
  late final ByteConversionSink input;
  late final String value;
}

const _types = {'mp3', 'm4a', 'aac', 'wav', 'flac', 'ogg'};
final _trackFile = RegExp(r'^[a-f0-9]{64}\.[a-z0-9]{3,4}$');

/// The kind of music file these first bytes belong to. The name of a file is
/// only what someone called it.
String? musicType(List<int> head) {
  if (head.length < 12) return null;
  final text = String.fromCharCodes(head);
  if (text.startsWith('ID3')) return 'mp3';
  if (text.startsWith('fLaC')) return 'flac';
  if (text.startsWith('OggS')) return 'ogg';
  if (text.startsWith('RIFF') && text.startsWith('WAVE', 8)) return 'wav';
  if (text.startsWith('ftyp', 4)) {
    // An old store purchase, locked to one account.
    return text.startsWith('M4P', 8) ? null : 'm4a';
  }
  if (head[0] == 0xff && head[1] & 0xf6 == 0xf0) return 'aac';
  if (head[0] == 0xff && head[1] & 0xe0 == 0xe0 && head[1] & 0x06 != 0) {
    return 'mp3';
  }
  return null;
}

String trackName(String name) {
  final clean = name
      .split(RegExp(r'[/\\]'))
      .last
      .replaceFirst(RegExp(r'\.[A-Za-z0-9]{2,4}$'), '')
      .replaceAll(
        RegExp(r'[\x00-\x1f\x7f\u200b-\u200f\u202a-\u202e\u2066-\u2069]'),
        ' ',
      )
      .replaceAll(RegExp(r'[\s_]+'), ' ')
      .trim();
  final runes = clean.runes;
  return clean.isEmpty
      ? 'My music'
      : String.fromCharCodes(runes.take(min(runes.length, 80)));
}

/// Android's own player, reached only on a TV.
class MusicPlayer {
  const MusicPlayer();
  static const channel = MethodChannel('goals_on_glass/music');

  Future<T?> _ask<T>(String method, [Object? arguments]) async {
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null; // This device shows the board without music.
    } on PlatformException {
      return null;
    }
  }

  /// Play these in turn, for ever. Asking again for the same ones carries on
  /// from where they paused.
  Future<void> play(List<String> sources, double volume) =>
      _ask<void>('play', {'sources': sources, 'volume': volume});
  Future<void> pause() => _ask<void>('pause');
  Future<void> stop() => _ask<void>('stop');
  Future<bool> canPlay(String path) async =>
      await _ask<bool>('check', path) ?? false;
}
