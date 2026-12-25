import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'board.dart';
import 'drive.dart';
import 'store.dart';

String? driveFolderId(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != 'drive.google.com' ||
      uri.userInfo.isNotEmpty ||
      uri.hasPort) {
    return null;
  }
  return RegExp(
    r'^/drive/(?:u/[0-9]+/)?folders/([A-Za-z0-9_-]{1,160})/?$',
  ).firstMatch(uri.path)?.group(1);
}

/// The source link and checksum index stay in phone storage, outside board.json.
/// A refresh can only replace cards owned by this account and source folder.
class PhotoFolder {
  PhotoFolder(this.store, String account)
    : accountKey = digest(utf8.encode(account.toLowerCase()));
  final BoardStore store;
  final String accountKey;
  File get _file => File('${store.dir.path}/source-$accountKey.json');

  Future<Map<String, dynamic>> _index() async {
    if (!await _file.exists()) return {};
    try {
      return jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
    } on FormatException {
      return {};
    }
  }

  Future<String> get lastLink async {
    final folder = (await _index())['folder'];
    return folder is String
        ? 'https://drive.google.com/drive/folders/$folder'
        : '';
  }

  Future<void> forget() async {
    if (await _file.exists()) await _file.delete();
  }

  Future<Board?> refresh({
    required Board board,
    required String folder,
    required List<RemoteFile> photos,
    required Future<Uint8List> Function(String id, int limit) read,
    required Future<String> Function(Uint8List bytes) normalize,
    required Future<bool> Function(int added, int changed, int removed) approve,
  }) async {
    final index = await _index();
    final prefix =
        'src_${digest(utf8.encode('$accountKey:$folder')).substring(0, 24)}_';
    final existing = {
      for (final c in board.cards)
        if (c.id.startsWith(prefix)) c.id: c,
    };
    final sources = {
      for (final photo in photos)
        '$prefix${digest(utf8.encode(photo.id)).substring(0, 28)}': photo,
    };
    final draft = identical(board, Board.demo) && photos.isNotEmpty
        ? const Board([])
        : board;
    final remaining = draft.cards.length - existing.length;
    if (remaining + sources.length > maxCards) {
      throw SyncProblem(
        'Choose a smaller folder. There is room for ${maxCards - remaining} source photos.',
      );
    }
    final changes = <String>{};
    for (final entry in sources.entries) {
      final old = existing[entry.key];
      final fingerprint = entry.value.checksum;
      if (old == null ||
          !old.isUpload ||
          fingerprint == null ||
          index[entry.key] != '$fingerprint:${old.image}' ||
          !await store.photo(old.image!).exists()) {
        changes.add(entry.key);
      }
    }
    final added = sources.keys.where((id) => !existing.containsKey(id)).length;
    final removed = existing.keys
        .where((id) => !sources.containsKey(id))
        .length;
    if (changes.isEmpty && removed == 0) {
      throw SyncProblem(
        photos.isEmpty
            ? 'No JPEG, PNG or WebP photos found in this folder.'
            : 'Your folder is up to date.',
      );
    }
    if (!await approve(added, changes.length - added, removed)) return null;
    final ready = <String, Slide>{};
    final nextIndex = <String, String>{'folder': folder};
    try {
      for (final entry in sources.entries) {
        final id = entry.key;
        final photo = entry.value;
        final old = existing[id];
        final checksum = photo.checksum;
        if (changes.contains(id)) {
          final data = await read(photo.id, maxImageBytes);
          if (checksum != null && digest(data) != checksum) {
            throw const SyncProblem(
              'A photo changed during the refresh. Please retry.',
            );
          }
          final image = await normalize(data);
          ready[id] = old == null
              ? Slide(id: id, image: image, fit: true)
              : Slide.parse({...old.toJson(), 'image': image});
        } else {
          ready[id] = old!;
        }
        if (checksum != null) nextIndex[id] = '$checksum:${ready[id]!.image}';
      }
      final updated = draft.withCards([
        for (final card in draft.cards)
          if (!existing.containsKey(card.id))
            card
          else if (ready.containsKey(card.id))
            ready[card.id]!,
        for (final entry in ready.entries)
          if (!existing.containsKey(entry.key)) entry.value,
      ]);
      await store.save(updated);
      try {
        await _file.writeAsString(jsonEncode(nextIndex), flush: true);
      } on FileSystemException {
        // The board is durable. A future refresh can rebuild this optimization.
      }
      return updated;
    } catch (_) {
      await store.prune(board);
      rethrow;
    }
  }
}
