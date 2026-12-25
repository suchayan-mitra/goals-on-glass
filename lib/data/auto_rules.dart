import 'dart:convert';
import 'board.dart';
import 'pairing.dart';
import 'store.dart';

String stamp(Slide card) => digest(utf8.encode(jsonEncode(card.toJson())));
String revision(Board board) => digest(utf8.encode(board.encode()));
Board actualBoard(Board board) =>
    identical(board, Board.demo) ? const Board([]) : board;
Map<String, Slide> _cards(Board b) => {for (final c in b.cards) c.id: c};

class BoardTooLarge implements Exception {
  const BoardTooLarge({required this.onTv});
  final bool onTv;
}

class AutoPlan {
  AutoPlan(
    this.phone,
    this.tv,
    this.shown,
    this.kept,
    this.uploads,
    this.downloads,
    this.afterPhone,
    this.afterTv,
    this.sent,
    this.removed,
    this.beforeApply,
    this.conflicts,
    this.phoneChanges,
    this.tvChanges,
  );
  final Board phone, tv;
  final Set<String> shown, kept, uploads, downloads, sent, removed;
  final Map<String, Agreement> afterPhone, afterTv, beforeApply;
  final int conflicts;
  int get removedFromTv => removed.length;
  final bool phoneChanges, tvChanges;
  List<String> get order => [
    for (final c in phone.cards)
      if (shown.contains(c.id)) c.id,
  ];
}

Map<String, Agreement> _settled(PairedTv record, Map<String, Slide> tv) {
  final last = {...record.agreed};
  for (final MapEntry(:key, :value) in record.pending.entries) {
    final card = tv[key];
    if (value == null) {
      final old = last[key];
      if (card == null) {
        last.remove(key);
      } else if (old != null && stamp(card) != old.tv) {
        // Edited there, or removed and put back by another phone. Nobody can
        // tell, so this phone's version counts as changed and is kept.
        last[key] = (phone: null, tv: old.tv);
      }
    } else if (card != null && value.tv == stamp(card)) {
      last[key] = value;
    }
  }
  return last;
}

/// Whether the phone put the cards both devices show in a new order.
bool _moved(PairedTv record, Iterable<String> local) {
  final old = record.order.toSet();
  final common = local
      .where((id) => old.contains(id) && record.shown.contains(id))
      .toSet();
  return record.order.where(common.contains).join(',') != common.join(',');
}

List<String> _order(
  PairedTv record,
  Iterable<String> local,
  Iterable<String> remote,
  Set<String> next,
) {
  final shared = local.where(next.contains).toList();
  final order = remote.where(next.contains).toList();
  final existing = order.toSet();
  if (_moved(record, local)) {
    final sorted = shared.where(existing.contains).iterator;
    final movable = shared.toSet();
    for (var i = 0; i < order.length; i++) {
      if (movable.contains(order[i])) {
        sorted.moveNext();
        order[i] = sorted.current;
      }
    }
  }
  for (var i = 0; i < shared.length; i++) {
    final id = shared[i];
    if (existing.contains(id)) continue;
    if (i > 0) {
      order.insert(order.indexOf(shared[i - 1]) + 1, id);
    } else {
      final later = shared.where(existing.contains).firstOrNull;
      order.insert(later == null ? order.length : order.indexOf(later), id);
    }
  }
  return order;
}

AutoPlan compareBoards({
  required Board phone,
  required Board tv,
  required Map<String, String> names,
  required PairedTv agreed,
  bool keepOnTv = false,
}) {
  phone = actualBoard(phone);
  tv = actualBoard(tv);
  final local = _cards(phone), remote = _cards(tv);
  final last = _settled(agreed, remote);
  final own = {...local}, display = {...remote}, copies = <String, Slide>{};
  final shown = agreed.shown.where(local.containsKey).toSet();
  final kept = agreed.kept.where(local.containsKey).toSet();
  final sent = <String>{}, removed = <String>{};
  final here = phone.uploads, there = tv.uploads;
  final saved = {
    for (final hash in there)
      if (names.containsKey(hash)) names[hash]!: hash,
  };
  Slide onPhone(Slide t) {
    final original = names[t.image];
    return t.isUpload && !here.contains(t.image) && here.contains(original)
        ? t.withImage(original)
        : t;
  }

  Slide onTv(Slide p) {
    final photo = saved[p.image];
    return p.isUpload && !there.contains(p.image) && photo != null
        ? p.withImage(photo)
        : p;
  }

  final used = {...local.keys, ...remote.keys, ...last.keys, ...agreed.shown};
  void conflict(Slide p, Slide t) {
    // Replanning the same conflict must produce the same private copy.
    final versions = '${agreed.phone}:${stamp(p)}:${stamp(t)}';
    var attempt = 0;
    String id;
    do {
      id = digest(utf8.encode('$versions:${attempt++}')).substring(0, 32);
    } while (!used.add(id));
    final copy = Slide.parse({...p.toJson(), 'id': id});
    copies[p.id] = copy;
    kept.add(copy.id);
    own[p.id] = onPhone(t);
    shown.add(p.id);
  }

  for (final id in {...remote.keys, ...local.keys}) {
    final p = local[id], t = remote[id], l = last[id];
    if (t == null) {
      if (l != null) {
        shown.remove(id);
      } else if (p != null && shown.contains(id)) {
        display[id] = onTv(p);
        sent.add(id);
      }
      continue;
    }
    final tvChanged = l == null || stamp(t) != l.tv;
    final phoneChanged = p != null && (l == null || stamp(p) != l.phone);
    final equal =
        p != null &&
        (t.image == p.image || p.isUpload && names[t.image] == p.image) &&
        stamp(t) == stamp(p.withImage(t.image));
    var remove = false;
    if (p == null) {
      if (tvChanged || keepOnTv) {
        own[id] = onPhone(t);
        shown.add(id);
      } else {
        remove = true;
      }
    } else if (!shown.contains(id)) {
      if (l == null && !equal) {
        conflict(p, t);
      } else {
        // Keeping the TV version must not mark an unsent private edit as
        // agreed. The next TV edit would overwrite the only copy.
        if (l != null && (tvChanged || keepOnTv)) {
          if (phoneChanged && !equal) {
            conflict(p, t);
          } else if (tvChanged && !phoneChanged) {
            own[id] = onPhone(t);
          }
        }
        remove = !keepOnTv;
        if (keepOnTv) shown.add(id);
      }
    } else if (tvChanged && phoneChanged) {
      if (!equal) conflict(p, t);
    } else if (tvChanged) {
      own[id] = onPhone(t);
    } else if (phoneChanged) {
      display[id] = onTv(p);
      sent.add(id);
    }
    if (remove) {
      shown.remove(id);
      display.remove(id);
      removed.add(id);
    }
  }

  if (display.length > maxCards) throw const BoardTooLarge(onTv: true);
  if (own.length + copies.length > maxCards) {
    throw const BoardTooLarge(onTv: false);
  }
  final nextPhone = phone.withCards([
    for (final card in own.values) ...[card, ?copies[card.id]],
  ]);
  final order = _order(agreed, local.keys, remote.keys, display.keys.toSet());
  final nextTv = tv.withCards([for (final id in order) display[id]!]);
  final afterTv = {
    for (final id in order)
      id: (phone: stamp(own[id]!), tv: stamp(display[id]!)),
  };
  final afterPhone = {...afterTv}..removeWhere((k, _) => sent.contains(k));
  // Keep the previous baseline for outstanding edits and removals. An
  // interrupted upload must not turn a retry into a new unlinked conflict.
  final beforeApply = <String, Agreement>{
    ...afterPhone,
    for (final id in sent)
      if (last.containsKey(id)) id: last[id]!,
    for (final id in removed)
      id: last[id]?.tv == stamp(remote[id]!)
          ? last[id]!
          : (phone: stamp(own[id]!), tv: stamp(remote[id]!)),
  };
  return AutoPlan(
    nextPhone,
    nextTv,
    shown,
    kept,
    nextTv.uploads.difference(there),
    nextPhone.uploads.difference(here),
    afterPhone,
    afterTv,
    sent,
    removed,
    beforeApply,
    copies.length,
    nextPhone.encode() != phone.encode(),
    nextTv.encode() != tv.encode(),
  );
}

int waiting(Board phone, PairedTv agreed) {
  final local = _cards(actualBoard(phone));
  var count = 0;
  for (final id in {
    ...agreed.agreed.keys,
    ...agreed.shown,
    ...agreed.pending.keys,
  }) {
    final p = local[id], last = agreed.agreed[id];
    if (p == null || !agreed.shown.contains(id)) {
      if (last != null || agreed.pending[id] != null) count++;
    } else if (stamp(p) != last?.phone || agreed.pending.containsKey(id)) {
      count++;
    }
  }
  if (count == 0 && _moved(agreed, local.keys)) return 1;
  return count;
}
