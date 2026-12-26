import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'board.dart';
import 'local_share.dart';
import 'receiver.dart';
import 'store.dart';

String _revision(Board board) => digest(utf8.encode(board.encode()));
String? _stamp(Slide? card) =>
    card == null ? null : digest(utf8.encode(jsonEncode(card.toJson())));
Map<String, Slide> _cards(Board board) => {
  for (final c in board.cards) c.id: c,
};
final _validId = RegExp(r'^[a-f0-9]{32}$');

/// A random name for this display, so a phone can link cards to several TVs.
/// It is created here and says nothing about the device or its content.
Future<String> displayId(BoardStore store) async {
  final file = File('${store.dir.path}/display-id');
  if (await file.exists()) {
    // A damaged name is replaced. Failing here would stop every later sync.
    final id = String.fromCharCodes(await file.readAsBytes());
    if (_validId.hasMatch(id)) return id;
  }
  await store.dir.create(recursive: true);
  final id = newId();
  await file.writeAsString(id, flush: true);
  return id;
}

/// What a TV replies after accepting a board: its random name, and the saved
/// fingerprint of each photo that the same sender has just delivered.
Future<Uint8List> boardReceipt(BoardStore store, IncomingCards incoming) async {
  return utf8.encode(
    jsonEncode({
      'display': await displayId(store),
      'photos': incoming.delivered,
    }),
  );
}

/// What this phone and one TV last agreed on: a fingerprint per card. An entry
/// under '@' and a TV photo's key names the phone's own copy of that photo.
class _Links {
  _Links(this._file, this.stamps);
  final File _file;
  final Map<String, String> stamps;

  static Future<_Links> open(BoardStore store, String display) async {
    final file = File('${store.dir.path}/linked-$display.json');
    if (!await file.exists()) return _Links(file, {});
    try {
      final saved = jsonDecode(utf8.decode(await file.readAsBytes()));
      return _Links(file, {
        for (final MapEntry(:key, :value) in (saved as Map).entries)
          '$key': '$value',
      });
    } catch (_) {
      // Without a baseline, cards that differ are kept as two versions.
      return _Links(file, {});
    }
  }

  Iterable<String> get cards => stamps.keys.where((k) => !k.startsWith('@'));

  /// The phone's card as the TV stores it. Only a photo that was sent under
  /// another fingerprint differs.
  Slide? asOnTv(Slide? phone, Slide? tv) {
    if (phone == null || !phone.isUpload || phone.image == tv?.image) {
      return phone;
    }
    for (final MapEntry(:key, :value) in stamps.entries) {
      if (key.startsWith('@') &&
          value == phone.image &&
          (tv == null || key == '@${tv.image}')) {
        return phone.withImage(key.substring(1));
      }
    }
    return phone;
  }

  /// Whether the phone still has the card as both devices last agreed on it,
  /// whatever the TV shows now.
  bool untouched(String id, Slide? phone) {
    final last = stamps[id];
    if (last == null || phone == null) return false;
    return _stamp(phone) == last ||
        stamps.entries.any(
          (e) =>
              e.key.startsWith('@') &&
              e.value == phone.image &&
              _stamp(phone.withImage(e.key.substring(1))) == last,
        );
  }

  /// The TV's card with the phone's own copy of the photo, when it has one.
  Slide asOnPhone(Slide tv, Slide? phone) =>
      phone != null && stamps['@${tv.image}'] == phone.image
      ? tv.withImage(phone.image)
      : tv;

  Future<void> save() async {
    // A phone that only has the samples has not saved anything yet.
    await _file.parent.create(recursive: true);
    final staging = File('${_file.path}.part');
    await staging.writeAsString(jsonEncode(stamps), flush: true);
    await staging.rename(_file.path);
  }
}

/// Remember the cards a TV has just accepted, so that a later edit or removal
/// on this phone is recognised as a change to them. False means that at least
/// one card is on the TV without a link. Sending it again repairs that.
Future<bool> linkSent(BoardStore store, Board sent, Uint8List receipt) async {
  if (receipt.isEmpty) return false;
  final reply = jsonDecode(utf8.decode(receipt)) as Map<String, dynamic>;
  final display = reply['display'] as String;
  if (!_validId.hasMatch(display)) throw const FormatException('Bad display.');
  final photos = Map<String, String>.from(reply['photos'] as Map);
  final links = await _Links.open(store, display);
  var complete = true;
  for (final card in Board.decode(sent.encode()).cards) {
    var stored = card;
    if (card.isUpload) {
      final key = photos[card.image];
      if (key == null) {
        complete = false;
        continue;
      }
      stored = card.withImage(key);
      if (key != card.image) links.stamps['@$key'] = card.image!;
    }
    links.stamps[card.id] = _stamp(stored)!;
  }
  await links.save();
  return complete;
}

/// Called under the receiver's exclusive request lock. The richer code can
/// access only images in the current board and cannot refer to other files.
class SharedTvBoard {
  SharedTvBoard(this.store, this.current, this.changed);
  final BoardStore store;
  final Board Function() current;
  final void Function(Board) changed;

  Future<Uint8List?> handle(String route, Uint8List data) async {
    final board = current();
    if (route == '/sync/board') {
      return utf8.encode('${await displayId(store)}\n${board.encode()}');
    }
    if (route == '/sync/apply') {
      if (data.length < 64 ||
          utf8.decode(data.sublist(0, 64)) != _revision(board)) {
        return null;
      }
      final next = Board.decode(utf8.decode(Uint8List.sublistView(data, 64)));
      final existing = _cards(board);
      for (final c in next.cards) {
        if (!existing.containsKey(c.id) || existing[c.id]!.image != c.image) {
          return null;
        }
      }
      final updated = board.withCards(next.cards);
      if (updated.encode() != board.encode()) {
        await store.save(updated);
        changed(updated);
      }
      return utf8.encode(_revision(updated));
    }
    final key = route.split('/').last;
    if (route != '/sync/$key' || !board.uploads.contains(key)) return null;
    final photo = store.photo(key);
    if (await photo.length() > maxImageBytes) return null;
    return photo.readAsBytes();
  }
}

enum SyncSide { tv, phone }

/// Asked before a sync deletes cards that are gone from the other device.
/// True deletes them, false keeps them and null cancels the whole sync.
typedef AskRemoval = Future<bool?> Function(SyncSide side, int count, int of);

class _Plan {
  final toPhone = <String, Slide>{}, toTv = <String, Slide>{};
  int added = 0,
      pulled = 0,
      sent = 0,
      removedPhone = 0,
      removedTv = 0,
      conflicts = 0;

  String get summary => [
    'Phone · $added new, $pulled updated, $removedPhone removed',
    'TV · $sent updated, $removedTv removed',
    if (conflicts > 0)
      '$conflicts conflicting changes. Both available versions will stay on the phone. Review them before sending.',
    'Only shared cards sync. New phone cards stay private until you select and send them. Playback defaults stay separate.',
  ].join('\n\n');
}

class AlreadyPaired implements Exception {
  const AlreadyPaired();
}

/// Sync only previously linked cards. New phone drafts require explicit Send.
/// The local baseline contains fingerprints, never a copy of the TV token.
class TvSync {
  TvSync(this.link, this.store, {this.paired});

  /// The TV this phone already keeps up to date by itself. Two kinds of sync
  /// for one TV would ignore each other's Show on TV switch and removals.
  final String? paired;
  final TvLink link;
  final BoardStore store;

  static _Plan _compare(
    Board local,
    Board tv,
    _Links links, {
    required bool keepOnTv,
    required bool keepOnPhone,
  }) {
    final plan = _Plan();
    final onPhone = _cards(local), onTv = _cards(tv);
    final toPhone = plan.toPhone..addAll(onPhone);
    final toTv = plan.toTv..addAll(onTv);
    for (final id in {...onTv.keys, ...links.cards}) {
      final right = onTv[id], own = onPhone[id];
      final left = links.asOnTv(own, right);
      final a = _stamp(left), b = _stamp(right), last = links.stamps[id];
      if (a == b) continue;
      if (last != null && last == b) {
        // Only the phone changed. Never send a new photo via a sync request.
        if (left == null) {
          if (keepOnTv) {
            plan.added++;
            toPhone[id] = right!;
          } else {
            plan.removedTv++;
            toTv.remove(id);
          }
        } else if (left.image == right!.image) {
          plan.sent++;
          toTv[id] = left;
        } else {
          // The source image was replaced. A selected send is required.
          throw const FormatException('Updated photo needs an explicit send.');
        }
      } else if (left == null && last == null) {
        plan.added++;
        toPhone[id] = right!;
      } else if (links.untouched(id, own)) {
        if (right != null) {
          plan.pulled++;
          toPhone[id] = links.asOnPhone(right, own);
        } else if (!keepOnPhone) {
          plan.removedPhone++;
          toPhone.remove(id);
        }
      } else {
        // Never choose a winner for simultaneous edits. Preserve both
        // versions on the phone, keeping the TV's version linked. Only a
        // receipt shows that two different files are the same photo, so a
        // photo without one counts as a different version too.
        plan.conflicts++;
        if (own != null && right != null) {
          final copy = Slide.parse({...own.toJson(), 'id': newId()});
          toPhone[copy.id] = copy;
        }
        if (right != null) toPhone[id] = links.asOnPhone(right, own);
      }
    }
    return plan;
  }

  Future<Board?> run(
    Board phone, {
    required Future<bool> Function(String summary) approve,
    AskRemoval? removing,
    void Function(int done, int total)? progress,
  }) async {
    final response = await link.exchange('/sync/board', [], maxBoardBytes + 33);
    final raw = utf8.decode(response);
    if (raw.length < 34 ||
        raw[32] != '\n' ||
        !_validId.hasMatch(raw.substring(0, 32))) {
      throw const FormatException('Invalid display.');
    }
    if (raw.substring(0, 32) == paired) throw const AlreadyPaired();
    final tv = Board.decode(raw.substring(33));
    final links = await _Links.open(store, raw.substring(0, 32));
    final local = phone.own;
    var keepOnTv = false, keepOnPhone = false;
    _Plan compare() => _compare(
      local,
      tv,
      links,
      keepOnTv: keepOnTv,
      keepOnPhone: keepOnPhone,
    );
    var plan = compare();
    if (removing != null) {
      final gone = plan;
      if (gone.removedTv > 0) {
        final delete = await removing(
          SyncSide.tv,
          gone.removedTv,
          tv.cards.length,
        );
        if (delete == null) return null;
        keepOnTv = !delete;
      }
      if (gone.removedPhone > 0) {
        final delete = await removing(
          SyncSide.phone,
          gone.removedPhone,
          local.cards.length,
        );
        if (delete == null) return null;
        keepOnPhone = !delete;
      }
      if (keepOnTv || keepOnPhone) plan = compare();
    }
    if (plan.toPhone.length > maxCards) {
      throw const FileSystemException('Board full');
    }
    final nextPhone = local.withCards(plan.toPhone.values.toList());
    final nextTv = tv.withCards(plan.toTv.values.toList());
    if (!await approve(plan.summary)) return null;
    final keys = nextPhone.uploads.difference(local.uploads);
    var done = 0;
    for (final key in keys) {
      progress?.call(++done, keys.length);
      final bytes = await link.exchange('/sync/$key', [], maxImageBytes);
      if (!Receiver.validPhoto(bytes)) {
        throw const FormatException('Invalid photo.');
      }
      await store.addPhoto(bytes, expected: key);
    }
    // A browser upload between review and commit invalidates the snapshot.
    final accepted = await link.exchange(
      '/sync/apply',
      utf8.encode('${_revision(tv)}${nextTv.encode()}'),
      64,
    );
    if (utf8.decode(accepted) != _revision(nextTv)) {
      throw const FormatException('Board changed. Review again.');
    }
    await store.save(nextPhone);
    final photos = {
      for (final MapEntry(:key, :value) in links.stamps.entries)
        if (key.startsWith('@') &&
            nextTv.uploads.contains(key.substring(1)) &&
            nextPhone.uploads.contains(value))
          key: value,
    };
    links.stamps
      ..clear()
      ..addAll(photos)
      ..addAll({for (final card in nextTv.cards) card.id: _stamp(card)!});
    await links.save();
    return nextPhone;
  }
}
