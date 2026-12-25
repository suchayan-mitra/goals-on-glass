import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'board.dart';

const maxImageBytes = 16 * 1024 * 1024;
const maxBoardBytes = 1024 * 1024;
String digest(List<int> data) => sha256.convert(data).toString();

/// Images are immutable. Commit the manifest only after every image is durable.
class BoardStore {
  BoardStore(this.dir, {this.package});
  final String? package;
  final Directory dir;
  File get _manifest => File('${dir.path}/board.json');
  File get _playback => File('${dir.path}/playback.json');
  Future<Board?> playback() async {
    if (!await _playback.exists()) return null;
    try {
      return Board.decode(await _playback.readAsString());
    } on FormatException {
      return null;
    }
  }

  Future<void> savePlayback(Board? value) async {
    if (value == null) {
      if (await _playback.exists()) await _playback.delete();
    } else {
      await _atomic(
        _playback,
        utf8.encode(const Board([]).withPlayback(value).encode()),
      );
    }
  }

  File photo(String hash) {
    if (!hashPattern.hasMatch(hash)) {
      throw const FormatException('Bad image key');
    }
    return File('${dir.path}/$hash.png');
  }

  // Someone can leave a screen while its board is still being written. The
  // next one must open that board, not the one it replaces.
  static final _saving = <String, Future<void>>{};

  Future<T> _inTurn<T>(Future<T> Function() work) async {
    final path = _manifest.absolute.uri.normalizePath().toFilePath();
    final before = _saving[path];
    final done = Completer<void>();
    _saving[path] = done.future;
    try {
      await before;
      return await work();
    } finally {
      done.complete();
      if (identical(_saving[path], done.future)) _saving.remove(path);
    }
  }

  Future<Board?> load() => _inTurn(_load);

  Future<Board?> _load() async {
    if (!await _manifest.exists()) return null;
    // Decode here so damaged text is a format problem, not a storage problem.
    return Board.decode(utf8.decode(await _manifest.readAsBytes()));
  }

  /// Move an unreadable board and its photos out of the way. Nothing is
  /// deleted, and the next save starts a new folder.
  Future<void> setAside() async {
    if (!await dir.exists()) return;
    for (var n = 1; ; n++) {
      final kept = Directory('${dir.path}-unreadable-$n');
      if (await kept.exists()) continue;
      await dir.rename(kept.path);
      return;
    }
  }

  Future<void> _atomic(File file, List<int> data) async {
    await dir.create(recursive: true);
    final staging = File('${file.path}.part');
    try {
      await staging.writeAsBytes(data, flush: true);
      await staging.rename(file.path);
    } on FileSystemException {
      // A partial file on a full disk would keep the last free space.
      try {
        await staging.delete();
      } on FileSystemException {
        // Nothing was written, or the disk is unavailable.
      }
      rethrow;
    }
  }

  Future<String> addPhoto(Uint8List bytes, {String? expected}) async {
    final key = digest(bytes);
    if (bytes.length > maxImageBytes ||
        bytes.isEmpty ||
        (expected != null && key != expected)) {
      throw const FormatException('Image is incomplete or too large.');
    }
    await _atomic(photo(key), bytes);
    return key;
  }

  Future<void> save(Board board) => _inTurn(() => _save(board));

  Future<void> _save(Board board) async {
    final data = utf8.encode(board.encode());
    if (data.length > maxBoardBytes) {
      throw const FormatException('Board too large.');
    }
    // Never replace a good board with one that cannot be opened again.
    Board.decode(utf8.decode(data));
    for (final hash in board.uploads) {
      if (!await photo(hash).exists()) {
        throw const FormatException('Missing photo.');
      }
    }
    await _atomic(_manifest, data);
    await prune(board);
  }

  Future<void> prune(Board board) async {
    final keep = board.uploads;
    if (!await dir.exists()) return;
    await for (final entity in dir.list(followLinks: false)) {
      final name = entity.uri.pathSegments.last;
      if (entity is File &&
          RegExp(r'^[a-f0-9]{64}\.png$').hasMatch(name) &&
          !keep.contains(name.substring(0, 64))) {
        try {
          await entity.delete();
        } on FileSystemException {
          /* Retry on next save. */
        }
      } else if (entity is File && name.endsWith('.part')) {
        // Left behind if the app stopped during a write. Recent ones may
        // still be in use.
        try {
          final age = DateTime.now().difference(await entity.lastModified());
          if (age > const Duration(hours: 1)) await entity.delete();
        } on FileSystemException {
          /* Already renamed or removed. */
        }
      }
    }
  }

  Future<void> clear() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}
