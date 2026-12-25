import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'board.dart';
import 'music.dart';
import 'store.dart';

typedef ReceiveCard = Future<bool> Function(String? text, Uint8List? png);

/// Keeps a song from a phone. The answer is an HTTP status.
typedef ReceiveMusic =
    Future<int> Function(String name, Stream<List<int>> data);

typedef SyncRequest = Future<Uint8List?> Function(String path, Uint8List input);

/// The upload key never grants read access. Sync needs a separate, temporary
/// key issued only after the TV user consents to share the local board.
class Receiver {
  Receiver._(
    this._server,
    this._html,
    this._accept,
    this._receiveBoard,
    this._receipt,
    this._receiveMusic,
  ) {
    _server.idleTimeout = const Duration(seconds: 15);
    _server.listen(_handle, onError: (_) {});
  }
  final HttpServer _server;
  final String _html;
  final ReceiveCard _accept;
  final Future<bool> Function(String route, Uint8List data)? _receiveBoard;
  final Future<List<int>> Function()? _receipt;
  final ReceiveMusic? _receiveMusic;
  final String _key = newId();
  String? _syncKey;
  SyncRequest? _sync;
  String? get syncLink =>
      _syncKey == null ? null : 'http://$address/#$_syncKey';

  void share(SyncRequest? handler) {
    _sync = handler;
    _syncKey = handler == null ? null : 'sync-${newId()}';
  }

  bool _closed = false, _writing = false;
  Completer<void>? _active;
  String get address => '${_server.address.address}:${_server.port}';
  String get link => 'http://$address/#$_key';
  static bool privateAddress(InternetAddress ip) {
    final a = ip.rawAddress;
    return a.length == 4 &&
        (a[0] == 10 ||
            a[0] == 192 && a[1] == 168 ||
            a[0] == 172 && a[1] >= 16 && a[1] <= 31);
  }

  /// A TV can hold several private addresses. Prefer the home network over a
  /// Wi-Fi Direct group, hotspot or VPN that the phone is not on.
  static InternetAddress? pickAddress(
    Iterable<(String name, InternetAddress ip)> found,
  ) {
    final home = RegExp(r'^(wlan|wifi|eth|en)\d');
    final other = RegExp(r'^(p2p|ap|swlan|tun|tap|ppp|wg|ipsec|rndis|usb)');
    int rank(String name) => home.hasMatch(name)
        ? 0
        : other.hasMatch(name)
        ? 2
        : 1;
    InternetAddress? best;
    var lowest = 3;
    for (final (name, ip) in found) {
      if (privateAddress(ip) && rank(name) < lowest) {
        lowest = rank(name);
        best = ip;
      }
    }
    return best;
  }

  /// [receipt] is the reply to an accepted board. It must describe only what
  /// this sender just delivered, because the upload key grants no read access.
  static Future<Receiver> open(
    String html,
    ReceiveCard accept, {
    InternetAddress? loopback,
    Future<bool> Function(String route, Uint8List data)? receiveBoard,
    Future<List<int>> Function()? receipt,
    ReceiveMusic? receiveMusic,
  }) async {
    final ip =
        loopback ??
        pickAddress([
          for (final network in await NetworkInterface.list(
            type: InternetAddressType.IPv4,
          ))
            for (final address in network.addresses) (network.name, address),
        ]);
    if (ip == null || (!privateAddress(ip) && !ip.isLoopback)) {
      throw const SocketException('No private network');
    }
    return Receiver._(
      await HttpServer.bind(ip, 0),
      html,
      accept,
      receiveBoard,
      receipt,
      receiveMusic,
    );
  }

  Future<void> close() async {
    _closed = true;
    share(null);
    await _server.close(force: true);
    await _active?.future;
  }

  Future<void> _handle(HttpRequest request) async {
    final res = request.response;
    try {
      res.headers.set('Cache-Control', 'no-store');
      res.headers.set('Referrer-Policy', 'no-referrer');
      res.headers.set('X-Content-Type-Options', 'nosniff');
      res.headers.set(
        'Content-Security-Policy',
        "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src blob:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'",
      );
      if (_closed || request.headers.value('host') != address) {
        res.statusCode = 403;
        return;
      }
      if (request.method == 'GET' && request.uri.path == '/') {
        res.headers.contentType = ContentType.html;
        res.write(_html);
        return;
      }
      final origin = request.headers.value('origin');
      final sync = _sync;
      final route = request.uri.path;
      final sharing = route.startsWith('/sync/');
      final expected = sharing ? _syncKey : _key;
      if (request.method != 'POST' ||
          expected == null ||
          request.headers.value('authorization') != 'Bearer $expected' ||
          (origin != null && origin != 'http://$address')) {
        res.statusCode = 403;
        return;
      }
      final photo = request.uri.path == '/photo';
      final rich =
          _receiveBoard != null && (route == '/asset' || route == '/board');
      final music = _receiveMusic != null && route == '/music';
      if (!sharing && !photo && route != '/text' && !rich && !music) {
        res.statusCode = 404;
        return;
      }
      if (_writing) {
        res.statusCode = 409;
        return;
      }
      final limit = music
          ? maxTrackBytes
          : photo || route == '/asset'
          ? maxImageBytes
          : rich || sharing
          ? maxBoardBytes
          : 1024;
      if (request.contentLength > limit) {
        res.statusCode = 413;
        return;
      }
      _writing = true;
      _active = Completer<void>();
      try {
        final arriving = request.timeout(const Duration(seconds: 20));
        if (music) {
          // Straight to storage. A long song would not fit a TV's memory.
          res.statusCode = await _receiveMusic(
            _songName(request.headers.value('x-name')),
            arriving,
          );
          return;
        }
        final data = BytesBuilder(copy: false);
        await for (final part in arriving) {
          if (data.length + part.length > limit) {
            res.statusCode = 413;
            return;
          }
          data.add(part);
        }
        if (_closed) {
          res.statusCode = 410;
          return;
        }
        final bytes = data.takeBytes();
        if (sharing) {
          if (sync == null || expected != _syncKey) {
            res.statusCode = 403;
            return;
          }
          final reply = await sync(route, bytes);
          if (reply == null) {
            res.statusCode = 409;
          } else {
            res.headers.contentType = ContentType.binary;
            res.contentLength = reply.length;
            res.add(reply);
          }
          return;
        }
        if (rich) {
          if (route == '/asset' && !validPhoto(bytes)) {
            res.statusCode = 400;
            return;
          }
          final accepted = await _receiveBoard(route, bytes);
          res.statusCode = accepted ? 201 : 409;
          if (accepted && route == '/board' && _receipt != null) {
            try {
              final reply = await _receipt();
              res.headers.contentType = ContentType.binary;
              res.contentLength = reply.length;
              res.add(reply);
            } on Exception {
              // The cards are saved. A missing receipt only delays linking.
            }
          }
          return;
        }
        final text = photo ? null : utf8.decode(bytes).trim();
        if ((photo && !validPhoto(bytes)) ||
            (text != null && (text.isEmpty || text.length > 240))) {
          res.statusCode = 400;
          return;
        }
        res.statusCode = await _accept(text, photo ? bytes : null) ? 201 : 409;
      } finally {
        _writing = false;
        _active?.complete();
      }
    } catch (_) {
      res.statusCode = 400;
    } finally {
      try {
        await res.close();
      } catch (_) {
        /* A sender may have disconnected. */
      }
    }
  }

  static String _songName(String? header) {
    try {
      return Uri.decodeComponent(header ?? '');
    } catch (_) {
      return '';
    }
  }

  static bool validPhoto(Uint8List bytes) {
    if (bytes.length < 33 ||
        base64.encode(bytes.sublist(0, 8)) != 'iVBORw0KGgo=') {
      return false;
    }
    final header = ByteData.sublistView(bytes);
    final w = header.getUint32(16), h = header.getUint32(20);
    return w > 0 && h > 0 && w <= 1920 && h <= 1920;
  }
}
