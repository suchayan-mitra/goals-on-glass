import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'board.dart';
import 'store.dart';

class SyncProblem implements Exception {
  const SyncProblem(this.message);
  final String message;
}

class RemoteFile {
  const RemoteFile(this.id, this.name, this.kind, [this.checksum]);
  final String? checksum;
  final String id, name, kind;
}

/// A deliberately small boundary so integrations do not need a Google SDK.
abstract interface class Cloud {
  Future<String?> folder({required bool create});
  Future<List<RemoteFile>> list(String folder);
  Future<Uint8List> read(String id, int limit);
  Future<void> create(String folder, String name, String kind, List<int> data);
  Future<void> replaceBoard(String id, List<int> content);
  Future<void> trash(String id);
}

class Drive implements Cloud {
  Drive(this._client, this._token);
  final http.Client _client;
  final String _token;
  static const _host = 'www.googleapis.com';
  static const _base = '/drive/v3/files';
  static const _tag = "appProperties has { key='gog' and value=";
  static const _timeout = Duration(seconds: 45);

  Future<Uint8List> _request(
    String method,
    String path, {
    Map<String, String>? params,
    List<int>? data,
    String type = 'application/json',
    int limit = maxBoardBytes,
  }) async {
    final request = http.Request(method, Uri.https(_host, path, params))
      ..followRedirects = false
      ..headers['Authorization'] = 'Bearer $_token';
    if (data != null) {
      request.headers['Content-Type'] = type;
      request.bodyBytes = data;
    }
    final response = await _client.send(request).timeout(_timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.stream.listen(null).cancel();
      throw SyncProblem(switch (response.statusCode) {
        401 => 'Sign in again to refresh Drive access.',
        403 => 'Drive denied access. Check permissions and API setup.',
        404 => 'A board file is missing. Publish again from the phone.',
        429 => 'Drive is busy. Try again later.',
        _ => 'Drive request failed (${response.statusCode}). Try again.',
      });
    }
    final out = BytesBuilder(copy: false);
    await for (final part in response.stream.timeout(_timeout)) {
      if (out.length + part.length > limit) {
        throw const SyncProblem('File exceeds the size limit.');
      }
      out.add(part);
    }
    return out.takeBytes();
  }

  Future<List<RemoteFile>> _find(String query, {bool source = false}) async {
    final files = <RemoteFile>[];
    String? next;
    do {
      final bytes = await _request(
        'GET',
        _base,
        params: {
          'q': 'trashed = false and $query',
          'spaces': 'drive',
          'pageSize': '200',
          'fields':
              'nextPageToken,incompleteSearch,files(id,name,appProperties,sha256Checksum)',
          if (source) 'orderBy': 'name_natural',
          'pageToken': ?next,
        },
      );
      final page = jsonDecode(utf8.decode(bytes));
      if (page['incompleteSearch'] == true) {
        throw const SyncProblem(
          'Drive returned partial results. Please retry.',
        );
      }
      for (final f in page['files']) {
        files.add(
          RemoteFile(
            f['id'],
            f['name'],
            f['appProperties']?['gog'] ?? '',
            f['sha256Checksum'],
          ),
        );
      }
      if (files.length > 1000) {
        throw const SyncProblem('Too many files in the board folder.');
      }
      next = page['nextPageToken'];
    } while (next != null);
    return files;
  }

  /// Deliberately separate from app-managed files. One folder, no shortcuts.
  Future<List<RemoteFile>> sourcePhotos(String id) async {
    if (!RegExp(r'^[a-zA-Z0-9_-]{1,160}$').hasMatch(id)) {
      throw const SyncProblem('Invalid Drive folder.');
    }
    final meta = jsonDecode(
      utf8.decode(
        await _request(
          'GET',
          '$_base/$id',
          params: {'fields': 'mimeType,trashed,appProperties'},
        ),
      ),
    );
    if (meta['mimeType'] != 'application/vnd.google-apps.folder' ||
        meta['trashed'] != false ||
        meta['appProperties']?['gog'] != null) {
      throw const SyncProblem('Choose your own photo folder in My Drive.');
    }
    final files = await _find(
      "'$id' in parents and (mimeType = 'image/jpeg' or mimeType = 'image/png' or mimeType = 'image/webp')",
      source: true,
    );
    return files.where((f) => f.kind.isEmpty).toList();
  }

  @override
  Future<String?> folder({required bool create}) async {
    final matches = await _find(
      "mimeType = 'application/vnd.google-apps.folder' and $_tag'root-v1' }",
    );
    if (matches.length > 1) {
      throw const SyncProblem(
        'Multiple board folders found. Keep only one active folder.',
      );
    }
    if (matches.isNotEmpty) return matches.single.id;
    if (!create) return null;
    final bytes = await _request(
      'POST',
      _base,
      data: utf8.encode(
        jsonEncode({
          'name': 'Goals on Glass',
          'mimeType': 'application/vnd.google-apps.folder',
          'appProperties': {'gog': 'root-v1'},
        }),
      ),
    );
    return jsonDecode(utf8.decode(bytes))['id'] as String;
  }

  @override
  Future<List<RemoteFile>> list(String folder) => _find(
    "'$folder' in parents and ($_tag'board-v1' } or $_tag'photo-v1' })",
  );

  @override
  Future<Uint8List> read(String id, int limit) =>
      _request('GET', '$_base/$id', params: {'alt': 'media'}, limit: limit);

  @override
  Future<void> create(
    String folder,
    String name,
    String kind,
    List<int> data,
  ) async {
    final boundary = 'gog-${newId()}';
    final mime = kind == 'photo-v1' ? 'image/png' : 'application/json';
    final meta = jsonEncode({
      'name': name,
      'parents': [folder],
      'mimeType': mime,
      'appProperties': {'gog': kind},
    });
    final body = BytesBuilder(copy: false)
      ..add(
        utf8.encode(
          '--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n$meta\r\n'
          '--$boundary\r\nContent-Type: $mime\r\n\r\n',
        ),
      )
      ..add(data)
      ..add(utf8.encode('\r\n--$boundary--\r\n'));
    await _request(
      'POST',
      '/upload$_base',
      params: {'uploadType': 'multipart'},
      data: body.takeBytes(),
      type: 'multipart/related; boundary=$boundary',
    );
  }

  @override
  Future<void> replaceBoard(String id, List<int> content) async {
    await _request(
      'PATCH',
      '/upload$_base/$id',
      params: {'uploadType': 'media'},
      data: content,
    );
  }

  @override
  Future<void> trash(String id) async {
    await _request(
      'PATCH',
      '$_base/$id',
      data: utf8.encode('{"trashed":true}'),
    );
  }
}

/// Single publisher, multiple readers. No remote data is executable or a URL.
class BoardSync {
  BoardSync(this.cloud, this.store);
  final Cloud cloud;
  final BoardStore store;

  RemoteFile? _manifest(List<RemoteFile> files) {
    final matches = files.where((f) => f.kind == 'board-v1');
    if (matches.length > 1) {
      throw const SyncProblem('Multiple board files found. Check Drive.');
    }
    return matches.firstOrNull;
  }

  Future<Board> pull() async {
    final folder = await cloud.folder(create: false);
    final files = folder == null ? <RemoteFile>[] : await cloud.list(folder);
    final manifest = _manifest(files);
    if (manifest == null) {
      throw const SyncProblem(
        'No board yet. Publish from the phone using the same account.',
      );
    }
    final previous = await store.load();
    final board =
        previous != null &&
            manifest.checksum == digest(utf8.encode(previous.encode()))
        ? previous
        : Board.decode(
            utf8.decode(await cloud.read(manifest.id, maxBoardBytes)),
          );
    for (final key in board.uploads) {
      if (await store.photo(key).exists()) continue;
      final remote = files
          .where((f) => f.kind == 'photo-v1' && f.name == '$key.png')
          .firstOrNull;
      if (remote == null) {
        throw const SyncProblem(
          'A photo is missing. Publish again from the phone.',
        );
      }
      final bytes = await cloud.read(remote.id, maxImageBytes);
      await store.addPhoto(bytes, expected: key);
    }
    if (previous?.encode() != board.encode()) await store.save(board);
    return board;
  }

  /// Returns false if publication succeeded but obsolete files could not be trashed.
  Future<bool> publish(Board board) async {
    final folder = (await cloud.folder(create: true))!;
    final files = await cloud.list(folder);
    final manifest = _manifest(files);
    final photos = files.where((f) => f.kind == 'photo-v1');
    final names = <String>{};
    for (final hash in board.uploads) {
      final name = '$hash.png';
      names.add(name);
      if (photos.any((f) => f.name == name)) continue;
      final data = await store.photo(hash).readAsBytes();
      if (digest(data) != hash) {
        throw const SyncProblem('Photo changed. Add it again.');
      }
      await cloud.create(folder, name, 'photo-v1', data);
    }
    final bytes = utf8.encode(board.encode());
    if (manifest == null) {
      await cloud.create(folder, 'board.json', 'board-v1', bytes);
    } else if (manifest.checksum != digest(bytes)) {
      await cloud.replaceBoard(manifest.id, bytes);
    }
    var clean = true;
    for (final entry in photos) {
      if (RegExp(r'^[0-9a-f]{64}\.png$').hasMatch(entry.name) &&
          !names.contains(entry.name)) {
        try {
          await cloud.trash(entry.id);
        } catch (_) {
          clean = false;
        }
      }
    }
    return clean;
  }
}
