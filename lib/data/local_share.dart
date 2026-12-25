import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'board.dart';
import 'pairing.dart';
import 'receiver.dart';
import 'store.dart';

/// Each staged photo must have arrived in this session. Never resolve a
/// sender-supplied hash to an existing, possibly private photo on the TV.
class IncomingCards {
  IncomingCards(this.store, this.normalize);
  final BoardStore store;
  final Future<String> Function(Uint8List) normalize;
  final _staged = <String, String>{};

  /// Photos of the last accepted board, from the sender's fingerprint to the
  /// one saved here. A display may re-encode what it receives.
  Map<String, String> delivered = const {};

  void reset() => _staged.clear();

  Future<bool> stage(Uint8List bytes) async {
    if (bytes.length > maxImageBytes || !Receiver.validPhoto(bytes)) {
      return false;
    }
    final hash = digest(bytes);
    if (_staged.containsKey(hash)) return true;
    if (_staged.length >= maxCards) return false;
    _staged[hash] = await normalize(bytes);
    return true;
  }

  Future<Board?> apply(Board previous, Uint8List bytes) async {
    final payload = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final settings = payload['applyPlayback'] as bool;
    final incoming = Board.decode(jsonEncode(payload['board']));
    if (incoming.cards.isEmpty ||
        !incoming.uploads.every(_staged.containsKey)) {
      return null;
    }
    final ids = incoming.cards.map((c) => c.id).toSet();
    final merged = [
      if (!identical(previous, Board.demo))
        ...previous.cards.where((c) => !ids.contains(c.id)),
      for (final card in incoming.cards)
        if (card.isUpload)
          Slide.parse({...card.toJson(), 'image': _staged[card.image]})
        else
          card,
    ];
    if (merged.length > maxCards) return null;
    final board = (settings ? incoming : previous).withCards(merged);
    await PhotoNames(
      store,
    ).add({for (final key in incoming.uploads) _staged[key]!: key});
    await store.save(board);
    delivered = {for (final key in incoming.uploads) key: _staged[key]!};
    reset();
    return board;
  }
}

/// The TV never answered. [expired] means that it answered but no longer
/// accepts this code, usually after Done or ten minutes.
class TvUnreachable implements IOException {
  const TvUnreachable({this.expired = false});
  final bool expired;
  @override
  String toString() => expired ? 'TV code expired' : 'TV not found';
}

class TvRefused extends HttpException {
  TvRefused(this.status) : super('Transfer rejected ($status)');
  final int status;
}

class TvLink {
  TvLink._(this._uri);
  final Uri _uri;
  String get address => _uri.authority;
  bool get canSync => _uri.fragment.startsWith('sync-');

  /// iOS blocks the first local connection while it asks for permission, and
  /// Apple advises trying again. Wait for the answer before sending anything.
  Future<void> reach({Duration patience = const Duration(seconds: 25)}) async {
    final waited = Stopwatch()..start();
    var refusals = 0;
    while (true) {
      try {
        final socket = await Socket.connect(
          _uri.host,
          _uri.port,
          timeout: const Duration(seconds: 5),
        );
        socket.destroy();
        return;
      } on SocketException catch (e) {
        // Connection refused, on Apple, Linux and Windows systems.
        if (const [61, 111, 10061].contains(e.osError?.errorCode) &&
            ++refusals > 1) {
          throw const TvUnreachable(expired: true);
        }
        if (waited.elapsed >= patience) throw const TvUnreachable();
        await Future<void>.delayed(const Duration(milliseconds: 700));
      }
    }
  }

  Future<Uint8List> exchange(String route, List<int> data, int limit) async {
    if (!canSync || !RegExp(r'^/sync/[a-z0-9]+$').hasMatch(route)) {
      throw const FormatException('Use a TV sync code.');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..findProxy = (_) => 'DIRECT';
    try {
      final request = await client.postUrl(
        _uri.removeFragment().replace(path: route),
      );
      request.followRedirects = false;
      request.headers.set('Authorization', 'Bearer ${_uri.fragment}');
      request.contentLength = data.length;
      request.add(data);
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode != 200) throw TvRefused(response.statusCode);
      final bytes = BytesBuilder(copy: false);
      await for (final part in response.timeout(const Duration(seconds: 20))) {
        if (bytes.length + part.length > limit) {
          throw const FormatException('Too large.');
        }
        bytes.add(part);
      }
      return bytes.takeBytes();
    } finally {
      client.close(force: true);
    }
  }

  static TvLink? parse(String text, {bool allowLoopbackForTest = false}) {
    final value = text.trim();
    if (!RegExp(
      r'^http://[0-9.]+:[0-9]{1,5}/#(?:sync-)?[a-f0-9]{32}$',
    ).hasMatch(value)) {
      return null;
    }
    final uri = Uri.tryParse(value);
    if (uri == null || uri.port < 1024 || uri.port > 65535) return null;
    final ip = InternetAddress.tryParse(uri.host);
    if (ip == null ||
        ip.address != uri.host ||
        !(Receiver.privateAddress(ip) ||
            allowLoopbackForTest && ip.isLoopback)) {
      return null;
    }
    return TvLink._(uri);
  }

  /// Returns the TV's receipt for the board. It is empty from versions before
  /// 0.4.1, which cannot link the cards for a later sync.
  Future<Uint8List> send(
    Board board,
    BoardStore store, {
    required bool applyPlayback,
    void Function(int sent, int total)? progress,
  }) async {
    if (canSync) throw const FormatException('Use an upload code.');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..findProxy = (_) => 'DIRECT';
    Future<Uint8List> post(String path, List<int> data) async {
      final target = _uri.removeFragment().replace(path: path);
      final request = await client.postUrl(target);
      request.followRedirects = false;
      request.headers.set('Authorization', 'Bearer ${_uri.fragment}');
      request.contentLength = data.length;
      request.add(data);
      final response = await request.close().timeout(
        const Duration(seconds: 45),
      );
      if (response.statusCode != 201) {
        throw TvRefused(response.statusCode);
      }
      final reply = BytesBuilder(copy: false);
      await for (final part in response.timeout(const Duration(seconds: 5))) {
        if (reply.length + part.length > 64 * 1024) {
          throw const FormatException('Too large.');
        }
        reply.add(part);
      }
      return reply.takeBytes();
    }

    try {
      final keys = board.uploads;
      var sent = 0;
      for (final key in keys) {
        progress?.call(sent++, keys.length);
        final bytes = await store.photo(key).readAsBytes();
        if (digest(bytes) != key) throw const FormatException('Damaged photo');
        await post('/asset', bytes);
      }
      final data = utf8.encode(
        jsonEncode({
          'board': jsonDecode(board.encode()),
          'applyPlayback': applyPlayback,
        }),
      );
      return await post('/board', data);
    } finally {
      client.close(force: true);
    }
  }
}
