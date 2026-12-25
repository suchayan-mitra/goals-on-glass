import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'auto_rules.dart';
import 'board.dart';
import 'pairing.dart';
import 'store.dart';

class TvGone implements Exception {
  const TvGone();
}

class TvForgotMe implements Exception {
  const TvForgotMe();
}

class TvBusy implements Exception {
  const TvBusy();
}

class TvChanged implements Exception {
  const TvChanged();
}

class TvFull implements Exception {
  const TvFull();
}

/// The TV answered, but it cannot use what was sent.
class TvRejected implements Exception {
  const TvRejected();
}

class TvNoSpace implements Exception {
  const TvNoSpace();
}

class TvStranger implements Exception {
  const TvStranger();
}

class TvDenied implements Exception {
  const TvDenied();
}

typedef TvState = ({String display, String revision, bool busy});
typedef TvBoard = ({
  String display,
  String revision,
  Board board,
  Map<String, String> names,
});
typedef PairReply = ({String display, String phone, String key});

class TvChannel {
  TvChannel(PairedTv tv, String key)
    : this._(tv.host, tv.port, tv.fingerprint, 'Bearer ${tv.phone}.$key');

  TvChannel._(this._host, this._port, String fingerprint, this._auth) {
    final context = SecurityContext(withTrustedRoots: false)
      ..minimumTlsProtocolVersion = TlsProtocolVersion.tls1_3;
    _client = HttpClient(context: context)
      ..connectionTimeout = const Duration(seconds: 5)
      ..findProxy = ((_) => 'DIRECT')
      ..badCertificateCallback = (certificate, host, port) {
        _stranger =
            host != _host ||
            port != _port ||
            digest(certificate.der) != fingerprint;
        return !_stranger;
      };
  }

  final String _host;
  final int _port;
  final String? _auth;
  late final HttpClient _client;
  bool _stranger = false;
  void close() => _client.close(force: true);

  static Future<PairReply> pair(PairCode code, String name) async {
    final channel = TvChannel._(code.host, code.port, code.fingerprint, null);
    try {
      final reply = await channel._json('pair', {
        'code': code.code,
        'name': name,
      });
      final phone = reply['phone'], key = reply['key'];
      if (phone is! String ||
          key is! String ||
          !RegExp(r'^[0-9a-f]{32}$').hasMatch(phone) ||
          !RegExp(r'^[a-zA-Z0-9_-]{43}=?$').hasMatch(key)) {
        throw const FormatException('Invalid pairing reply.');
      }
      return (display: _display(reply), phone: phone, key: key);
    } finally {
      channel.close();
    }
  }

  Future<HttpClientRequest> _connect(String path) async {
    final uri = Uri(
      scheme: 'https',
      host: _host,
      port: _port,
      path: '/v1/$path',
    );
    final elapsed = Stopwatch()..start();
    var refused = 0;
    while (true) {
      try {
        return await _client.postUrl(uri);
      } on SocketException catch (e) {
        // iOS may reject the first connection while asking for permission.
        if (_stranger) throw const TvStranger();
        if (path != 'pair' ||
            elapsed.elapsed >= const Duration(seconds: 25) ||
            const [61, 111, 10061].contains(e.osError?.errorCode) &&
                ++refused > 1) {
          rethrow;
        }
        await Future<void>.delayed(const Duration(milliseconds: 700));
      }
    }
  }

  Future<Uint8List> _post(String path, List<int> data, int limit) async {
    try {
      final request = await _connect(path);
      request.followRedirects = false;
      if (_auth != null) request.headers.set('Authorization', _auth);
      request.headers.contentType = path == 'asset'
          ? ContentType('image', 'png')
          : ContentType.json;
      request.contentLength = data.length;
      request.add(data);
      return await _response(
        request,
        limit,
      ).timeout(const Duration(seconds: 30));
    } on TimeoutException {
      close();
      throw const TvGone();
    } on IOException {
      if (_stranger) throw const TvStranger();
      throw const TvGone();
    }
  }

  Future<Uint8List> _response(HttpClientRequest request, int limit) async {
    final response = await request.close();
    if (response.contentLength > limit) {
      throw const FormatException('Oversize response.');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (bytes.length + chunk.length > limit) {
        throw const FormatException('Oversize response.');
      }
      bytes.add(chunk);
    }
    return switch (response.statusCode) {
      200 => bytes.takeBytes(),
      401 => throw const TvForgotMe(),
      403 => throw const TvDenied(),
      409 => throw const TvChanged(),
      413 => throw const TvFull(),
      423 => throw const TvBusy(),
      507 => throw const TvNoSpace(),
      408 || 410 => throw const TvGone(),
      _ => throw const TvRejected(),
    };
  }

  Future<Map<String, dynamic>> _json(String path, [Object? body]) async {
    final bytes = body is Uint8List
        ? body
        : body == null
        ? <int>[]
        : utf8.encode(jsonEncode(body));
    final result = await _post(
      path,
      bytes,
      path == 'board' ? maxBoardBytes + 32768 : 1024,
    );
    final value = jsonDecode(utf8.decode(result));
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid TV reply.');
    }
    return value;
  }

  static String _display(Map<String, dynamic> reply) {
    final display = reply['display'];
    if (display is! String || !RegExp(r'^[0-9a-f]{32}$').hasMatch(display)) {
      throw const FormatException('Invalid display.');
    }
    return display;
  }

  static String _hash(Object? value) {
    if (value is! String || !hashPattern.hasMatch(value)) {
      throw const FormatException('Invalid hash.');
    }
    return value;
  }

  Future<TvState> state() async {
    final reply = await _json('state');
    return (
      display: _display(reply),
      revision: _hash(reply['revision']),
      busy: reply['busy'] == true,
    );
  }

  Future<TvBoard> board() async {
    final reply = await _json('board');
    final board = Board.decode(jsonEncode(reply['board']));
    final photos = reply['names'];
    final rev = revision(board);
    if (reply['revision'] != rev ||
        photos is! Map<String, dynamic> ||
        !photos.keys.every(board.uploads.contains)) {
      throw const FormatException('Invalid TV board.');
    }
    final names = photos.map((key, value) => MapEntry(key, _hash(value)));
    return (
      display: _display(reply),
      revision: rev,
      board: board,
      names: names,
    );
  }

  Future<Uint8List> photo(String hash) =>
      _post('photo/${_hash(hash)}', [], maxImageBytes);
  Future<String> asset(Uint8List bytes) async =>
      _hash((await _json('asset', bytes))['photo']);
  Future<String> apply(String revision, Board board) async {
    final reply = await _json('apply', {
      'revision': revision,
      'board': jsonDecode(board.encode()),
    });
    return _hash(reply['revision']);
  }

  Future<void> forget() async {
    await _json('forget');
  }
}
