import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'auto_rules.dart';
import 'board.dart';
import 'pairing.dart';
import 'receiver.dart';
import 'store.dart';
import 'tv_sync.dart';

abstract interface class BoardHolder {
  Board get board;

  /// Someone is changing this board by hand, so [replace] would refuse.
  bool get busy;
  Future<bool> replace(Board from, Board to);
}

class _Reject implements Exception {
  const _Reject(this.status);
  final int status;
}

class TvHost {
  TvHost._(
    this._server,
    this._identity,
    this._phones,
    this._store,
    this._holder,
    this._normalize,
    this._loopback,
    this._elapsed,
    this._display,
  ) {
    _server.idleTimeout = const Duration(seconds: 15);
    _server.listen(_handle, onError: (_) {});
  }
  final HttpServer _server;
  final TvIdentity _identity;
  final PairedPhones _phones;
  final BoardStore _store;
  final BoardHolder _holder;
  final Future<String> Function(Uint8List) _normalize;
  final bool _loopback;
  final Duration Function() _elapsed;
  final String _display;
  final _changes = StreamController<void>.broadcast();
  final _staged = <String, Map<String, String>>{};
  Stream<void> get changes => _changes.stream;
  int get port => _server.port;
  String? _code;
  late Duration _expires;
  int _tries = 0, _waiting = 0;
  Completer<void>? _active;
  bool _closed = false;

  static Future<TvHost> open({
    required TvIdentity identity,
    required PairedPhones phones,
    required BoardStore store,
    required BoardHolder holder,
    required Future<String> Function(Uint8List) normalize,
    bool allowLoopbackForTest = false,
    // Not the time of day. A TV often corrects its clock after it starts.
    Duration Function()? elapsed,
  }) async {
    final ip = allowLoopbackForTest
        ? InternetAddress.loopbackIPv4
        : InternetAddress.anyIPv4;
    final context = identity.context();
    final display = await displayId(store);
    final clock = Stopwatch()..start();
    HttpServer server;
    try {
      server = await HttpServer.bindSecure(ip, identity.port, context);
    } on SocketException {
      if (identity.port == 0) rethrow;
      server = await HttpServer.bindSecure(ip, 0, context);
    }
    try {
      if (server.port != identity.port) await identity.savePort(server.port);
      return TvHost._(
        server,
        identity,
        phones,
        store,
        holder,
        normalize,
        allowLoopbackForTest,
        elapsed ?? () => clock.elapsed,
        display,
      );
    } catch (_) {
      await server.close(force: true);
      rethrow;
    }
  }

  Future<void> close() async {
    _closed = true;
    withdraw();
    await _server.close(force: true);
    await _active?.future;
    await _changes.close();
  }

  PairCode offer(InternetAddress ip) {
    if (_closed ||
        !PairCode.validAddress(
          ip.address,
          port,
          allowLoopbackForTest: _loopback,
        )) {
      throw StateError('TV is unavailable.');
    }
    _code = newId();
    _expires = _elapsed() + const Duration(minutes: 2);
    _tries = 0;
    return PairCode(ip.address, port, _code!, _identity.fingerprint);
  }

  bool get offering => _code != null;
  void withdraw() => _code = null;

  Future<String> _authenticate(HttpRequest request) async {
    final auth = request.headers['authorization'];
    final match = auth != null && auth.length == 1
        ? RegExp(
            r'^Bearer ([0-9a-f]{32})\.([a-zA-Z0-9_-]{43})$',
          ).firstMatch(auth.single)
        : null;
    if (match != null && await _phones.verify(match[1]!, match[2]!)) {
      return match[1]!;
    }
    if (_waiting < 4) {
      _waiting++;
      await Future<void>.delayed(const Duration(seconds: 1));
      _waiting--;
    }
    throw const _Reject(401);
  }

  Future<Uint8List> _body(HttpRequest request, int limit) async {
    if (request.contentLength > limit) throw const _Reject(413);
    final bytes = BytesBuilder(copy: false);
    await for (final part in request) {
      if (bytes.length + part.length > limit) throw const _Reject(413);
      bytes.add(part);
    }
    return bytes.takeBytes();
  }

  Future<void> _handle(HttpRequest request) async {
    final res = request.response;
    var writing = false;
    try {
      res.headers.set('Cache-Control', 'no-store');
      final ip = request.connectionInfo?.remoteAddress;
      if (_closed ||
          ip == null ||
          !(Receiver.privateAddress(ip) || _loopback && ip.isLoopback) ||
          request.method != 'POST' ||
          request.headers['origin'] != null) {
        throw const _Reject(403);
      }
      final path = request.uri.path;
      final id = path == '/v1/pair' ? null : await _authenticate(request);
      if (_closed) throw const _Reject(410);
      final limit = path == '/v1/asset'
          ? maxImageBytes
          : path == '/v1/apply'
          ? maxBoardBytes
          : 1024;
      Future<Uint8List> readBody() =>
          _body(request, limit).timeout(const Duration(seconds: 20));
      // An unknown device must finish sending its code before it can take
      // the writer. Keep large, authenticated uploads serialized.
      final pairing = path == '/v1/pair' ? await readBody() : null;
      if (_closed) throw const _Reject(410);
      if (const [
        '/v1/pair',
        '/v1/asset',
        '/v1/apply',
        '/v1/forget',
      ].contains(path)) {
        if (_active != null) throw const _Reject(423);
        writing = true;
        _active = Completer<void>();
      }
      final data = pairing ?? await readBody();
      if (_closed) throw const _Reject(410);
      final result = await _reply(path, id, data);
      final photo = result is Uint8List;
      final bytes = photo ? result : utf8.encode(jsonEncode(result));
      res.headers.contentType = photo ? ContentType.binary : ContentType.json;
      res.contentLength = bytes.length;
      res.add(bytes);
    } on _Reject catch (e) {
      res.statusCode = e.status;
    } on FileSystemException catch (e) {
      res.statusCode = e.osError?.errorCode == 28
          ? 507
          : request.uri.path == '/v1/pair'
          ? 500
          : 409;
    } on TimeoutException {
      res.statusCode = 408;
      res.persistentConnection = false;
    } on SocketException {
      res.statusCode = 500;
    } catch (_) {
      res.statusCode = 400;
    } finally {
      if (writing) {
        _active!.complete();
        _active = null;
      }
      try {
        await res.close();
      } catch (_) {
        // The sender may already have left.
      }
    }
  }

  Future<Object> _reply(String path, String? id, Uint8List data) async {
    if (path == '/v1/pair') {
      final body = jsonDecode(utf8.decode(data));
      if (_code == null || _elapsed() >= _expires || body['code'] != _code) {
        if (++_tries >= 5 && _code != null) {
          withdraw();
          _changes.add(null);
        }
        throw const _Reject(403);
      }
      withdraw();
      try {
        final (phone, key) = await _phones.add(body['name']);
        _changes.add(null);
        return {'phone': phone, 'key': key, 'display': _display};
      } on StateError {
        throw const _Reject(409);
      } on FileSystemException {
        // The code is used up, so the screen has to offer a new one.
        _changes.add(null);
        rethrow;
      }
    }
    final raw = _holder.board;
    final current = actualBoard(raw);
    switch (path) {
      case '/v1/state':
      case '/v1/board':
        return {
          'display': _display,
          'revision': revision(current),
          'busy': _holder.busy,
          if (path == '/v1/board') ...{
            'board': jsonDecode(current.encode()),
            'names': await PhotoNames(_store).read(current),
          },
        };
      case '/v1/asset':
        if (_holder.busy) throw const _Reject(423);
        if (!Receiver.validPhoto(data)) throw const _Reject(400);
        final staged = _staged.putIfAbsent(id!, () => {});
        final original = digest(data);
        if (!staged.containsKey(original) && staged.length >= maxCards) {
          staged.clear();
          throw const _Reject(413);
        }
        final hash = await _normalize(data);
        if (!hashPattern.hasMatch(hash)) throw const _Reject(400);
        staged[original] = hash;
        return {'photo': hash};
      case '/v1/apply':
        return _apply(id!, raw, current, data);
      case '/v1/forget':
        await _phones.remove(id!);
        _staged.remove(id);
        _changes.add(null);
        return {};
    }
    if (path.startsWith('/v1/photo/')) {
      final hash = path.substring('/v1/photo/'.length);
      if (!current.uploads.contains(hash)) throw const _Reject(409);
      final photo = _store.photo(hash);
      if (await photo.length() > maxImageBytes) throw const _Reject(413);
      return photo.readAsBytes();
    }
    throw const _Reject(404);
  }

  Future<Map<String, String>> _apply(
    String id,
    Board raw,
    Board current,
    Uint8List data,
  ) async {
    final body = jsonDecode(utf8.decode(data));
    if (body['revision'] != revision(current)) throw const _Reject(409);
    final cards = body['board']['cards'] as List;
    if (cards.length > maxCards) throw const _Reject(413);
    final decoded = Board.decode(
      jsonEncode({
        ...jsonDecode(current.encode()) as Map,
        'version': body['board']['version'],
        'cards': cards,
      }),
    );
    final next = current.withCards(decoded.cards);
    final staged = _staged[id] ?? {};
    final uploads = next.uploads;
    if (!uploads.difference(current.uploads).every(staged.containsValue)) {
      throw const _Reject(409);
    }
    await PhotoNames(_store).add({
      for (final e in staged.entries)
        if (uploads.contains(e.value)) e.value: e.key,
    });
    try {
      if (!await _holder.replace(raw, next)) throw const _Reject(423);
    } on FormatException catch (e) {
      if (e.message != 'Missing photo.') rethrow;
      _staged.remove(id);
      throw const _Reject(409);
    }
    _staged.remove(id);
    _changes.add(null);
    return {'revision': revision(next)};
  }
}
