import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'auto_rules.dart';
import 'board.dart';
import 'pairing.dart';
import 'receiver.dart';
import 'store.dart';
import 'tv_channel.dart';
import 'tv_host.dart';
import 'unfinished.dart';

enum TvMood {
  unpaired,
  choose,
  upToDate,
  updating,
  waiting,
  needsYou,
  forgotten,
  full,
  phoneFull,
  noSpace,
  problem,
}

enum TvMiss { notFound, busy, changing }

class TvStatus {
  const TvStatus(
    this.mood, {
    this.waiting = 0,
    this.removals = 0,
    this.kept = 0,
    this.at,
    this.miss,
  });
  final TvMood mood;
  final TvMiss? miss;
  final int waiting, removals, kept;
  final DateTime? at;
}

typedef AskTvRemoval = Future<bool?> Function(int count, int of);
typedef SyncProgress = void Function(int done, int total);
typedef TvChannelFactory = TvChannel Function(PairedTv tv, String key);

abstract interface class TvFinder {
  Future<(String, int)?> find(String display, Duration limit);
}

class ChannelTvFinder implements TvFinder {
  const ChannelTvFinder();
  static const _channel = MethodChannel('goals_on_glass/find');
  @override
  Future<(String, int)?> find(String display, Duration limit) async {
    try {
      final result = await _channel.invokeMethod<Object?>('find', {
        'name': display,
        'seconds': limit.inSeconds,
      });
      if (result case {'host': final String host, 'port': final int port}) {
        if (PairCode.validAddress(host, port)) return (host, port);
      }
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
    return null;
  }
}

class _Run {
  _Run(this.interactive);
  final bool interactive;
  late final Future<void> done;
  _Run? next;
}

class _Retry implements Exception {
  const _Retry();
}

typedef _Connection = ({
  TvChannel channel,
  PairedTv tv,
  String revision,
  bool busy,
});
typedef _Finished = ({
  String phone,
  String local,
  String remote,
  Set<String> shown,
  DateTime at,
});

class AutoSync {
  AutoSync(
    this.store, {
    this.keys = const SecurePairKeys(),
    this.finder = const ChannelTvFinder(),
    PairedTvFile? record,
    TvChannelFactory? channel,
    this.allowLoopbackForTest = false,
  }) : _record = record ?? PairedTvFile(store),
       _channel = channel ?? TvChannel.new {
    _open.add(this);
  }

  // A check that starts before the editor opens can finish behind it. Both
  // watch one board, so whatever one learns, the other shows too.
  static final _open = <AutoSync>{};
  Iterable<AutoSync> get _watching => _open.where((s) => s._path == _path);

  static BoardHolder? holder;
  static bool Function()? opening;
  static final _runs = <String, _Run>{};
  static final _searched = <String, DateTime>{};
  static final _finished = <String, _Finished>{};

  // A TV that could not take the photos is not sent them again every ten
  // seconds. A tap or another change tries at once.
  static final _failed = <String, (String, Stopwatch)>{};
  final BoardStore store;
  final PairKeys keys;
  final TvFinder finder;
  final PairedTvFile _record;
  final TvChannelFactory _channel;
  final bool allowLoopbackForTest;
  final status = ValueNotifier<TvStatus>(const TvStatus(TvMood.unpaired));
  String get _path => store.dir.absolute.uri.normalizePath().toFilePath();
  _Finished? get _last => _finished[_path];

  final tv = ValueNotifier<PairedTv?>(null);
  PairedTv? _tv;
  int _waiting = 0;

  void dispose() {
    _open.remove(this);
    status.dispose();
    tv.dispose();
  }

  void _remember(PairedTv? value) {
    _tv = value;
    for (final screen in _watching) {
      screen
        .._tv = value
        ..tv.value = value;
    }
  }

  void _report(TvMood mood, {int removals = 0, TvMiss? miss}) {
    final next = TvStatus(
      mood,
      waiting: _waiting,
      removals: removals,
      kept: _tv?.kept.length ?? 0,
      at: _last?.at,
      miss: miss,
    );
    for (final screen in _watching) {
      screen
        .._waiting = _waiting
        ..status.value = next;
    }
  }

  Future<Board> _board() async =>
      holder?.board ?? await store.load() ?? const Board([]);

  Future<Map<String, Agreement>> _legacy(String display, Board board) async {
    final file = File('${store.dir.path}/linked-$display.json');
    if (!await file.exists()) return {};
    final bytes = await file.readAsBytes();
    try {
      final links = Map<String, String>.from(jsonDecode(utf8.decode(bytes)));
      final result = <String, Agreement>{};
      for (final card in board.cards) {
        final old = links[card.id];
        if (old == null || !hashPattern.hasMatch(old)) continue;
        final own = stamp(card);
        final same =
            own == old ||
            card.isUpload &&
                links.entries.any(
                  (e) =>
                      e.key.startsWith('@') &&
                      e.value == card.image &&
                      hashPattern.hasMatch(e.key.substring(1)) &&
                      stamp(card.withImage(e.key.substring(1))) == old,
                );
        result[card.id] = (phone: same ? own : null, tv: old);
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  Future<Set<String>> pair(PairCode code, {String name = 'Phone'}) async {
    if (PairCode.parse(code.text, allowLoopbackForTest: allowLoopbackForTest) ==
        null) {
      throw const FormatException('Invalid TV code.');
    }
    final old = await _record.read();
    String? oldKey;
    if (old != null) {
      try {
        oldKey = await keys.read(old.display);
      } catch (_) {
        // Pairing again can also replace an inaccessible key.
      }
    }
    final reply = await TvChannel.pair(code, name);
    var tv = PairedTv(
      display: reply.display,
      phone: reply.phone,
      host: code.host,
      port: code.port,
      fingerprint: code.fingerprint,
      paired: dayKey(DateTime.now()),
    );
    try {
      final local = actualBoard(await _board());
      tv = tv.copyWith(agreed: await _legacy(reply.display, local));
      await keys.write(tv.display, reply.key);
      await _record.update((_) => tv);
    } catch (_) {
      // Nothing here remembers this pairing, so the TV should not either. An
      // earlier pairing with the same TV goes on with its own key.
      try {
        if (old?.display == tv.display && oldKey != null) {
          await keys.write(tv.display, oldKey);
        } else {
          await keys.delete(tv.display);
        }
      } catch (_) {
        // The key store is what failed.
      }
      await _leave(tv, reply.key);
      rethrow;
    }
    _finished.remove(_path);
    _remember(tv);
    _waiting = 0;
    _report(TvMood.choose);
    if (old != null) unawaited(_retire(old, oldKey, tv.display));
    return suggested();
  }

  Future<void> _retire(PairedTv old, String? key, String display) async {
    if (old.display != display) {
      unawaited(Future.sync(() => keys.delete(old.display)).catchError((_) {}));
    }
    if (key != null) await _leave(old, key);
  }

  /// Tell a TV to forget a pairing that this phone no longer uses.
  Future<void> _leave(PairedTv tv, String key) async {
    try {
      final client = _channel(tv, key);
      try {
        await client.forget().timeout(const Duration(seconds: 3));
      } finally {
        client.close();
      }
    } catch (_) {
      // It can also be removed on the TV.
    }
  }

  Future<Set<String>> suggested() async {
    final (record, raw) = await _read();
    if (record == null) return {};
    final ids = actualBoard(raw).cards.map((c) => c.id).toSet();
    try {
      final found = await _connect(record, true);
      if (found != null) {
        try {
          final snapshot = await found.channel.board();
          if (snapshot.display != record.display) throw const TvStranger();
          final there = snapshot.board.cards.map((c) => c.id).toSet();
          // The TV once had these from a code and removed them since. If the
          // user picks one now, it goes there again.
          final next = found.tv.copyWith(
            agreed: {
              for (final e in found.tv.agreed.entries)
                if (there.contains(e.key)) e.key: e.value,
            },
          );
          await _change(record, next);
          return ids.intersection(there);
        } finally {
          found.channel.close();
        }
      }
    } catch (_) {
      // The TV can go away before the user finishes choosing cards.
    }
    return ids.intersection(record.agreed.keys.toSet());
  }

  Future<void> choose(Set<String> ids) => _selection(
    (v) => v.copyWith(shown: ids, ready: true, kept: v.kept.difference(ids)),
  );

  Future<void> _selection(PairedTv Function(PairedTv) edit) async {
    final next = await _record.update((v) {
      if (v == null) return null;
      final save = v.saving;
      final value = edit(v);
      return save == null
          ? value
          : value.copyWith(saving: PhoneSave(save.changed, edit(save.next)));
    });
    final local = actualBoard(await _board());
    _localStatus(next == null ? null : _settled(next, local), local);
  }

  Future<void> setShown(Iterable<String> ids, bool show) {
    final chosen = ids.toSet();
    return _selection(
      (v) => v.copyWith(
        shown: show ? v.shown.union(chosen) : v.shown.difference(chosen),
        kept: v.kept.difference(chosen),
      ),
    );
  }

  Future<void> acknowledge() => _selection((v) => v.copyWith(kept: {}));

  Future<void> forget() async {
    final tv = await _record.read();
    if (tv == null) return;
    TvChannel? active;
    var stopped = false;
    Future<void> tell() async {
      final found = await _connect(tv, true);
      if (found == null) return;
      active = found.channel;
      if (stopped) {
        found.channel.close();
        return;
      }
      await found.channel.forget();
    }

    try {
      await tell().timeout(const Duration(seconds: 3));
    } on Exception {
      // Unpair locally even when the TV is off.
    } finally {
      stopped = true;
      active?.close();
      try {
        await keys.delete(tv.display);
      } finally {
        await _record.update((v) => v?.phone == tv.phone ? null : v);
        _finished.remove(_path);
        _remember(null);
        _waiting = 0;
        _report(TvMood.unpaired);
      }
    }
  }

  Future<_Connection?> _connect(PairedTv tv, bool search) async {
    final key = await keys.read(tv.display);
    if (key == null) throw const TvForgotMe();
    Future<_Connection> tryAt(PairedTv target) async {
      final client = _channel(target, key);
      try {
        final state = await client.state();
        if (state.display != target.display) throw const TvStranger();
        return (
          channel: client,
          tv: target,
          revision: state.revision,
          busy: state.busy,
        );
      } catch (_) {
        client.close();
        rethrow;
      }
    }

    try {
      return await tryAt(tv);
    } on TvGone {
      // A router may have given the TV a different address.
    } on TvStranger {
      // Another device now occupies the old address.
    }
    final now = DateTime.now();
    final last = _searched[_path];
    if (!search &&
        last != null &&
        now.difference(last).abs() < const Duration(minutes: 1)) {
      return null;
    }
    _searched[_path] = now;
    const limit = Duration(seconds: 8);
    final result = await finder
        .find(tv.display, limit)
        .timeout(limit, onTimeout: () => null);
    if (result == null) return null;
    final (host, port) = result;
    if (!PairCode.validAddress(
      host,
      port,
      allowLoopbackForTest: allowLoopbackForTest,
    )) {
      return null;
    }
    try {
      return await tryAt(tv.copyWith(host: host, port: port));
    } on TvGone {
      return null;
    } on TvStranger {
      return null;
    }
  }

  Future<void> run({
    AskTvRemoval? ask,
    SyncProgress? progress,
    bool search = false,
  }) {
    final current = _runs[_path];
    if (current != null) {
      if (ask == null || current.interactive) return current.done;
      if (current.next != null) return current.next!.done;
    }
    final job = _Run(ask != null);
    if (current == null) {
      _runs[_path] = job;
    } else {
      current.next = job;
    }
    job.done = (current?.done ?? Future<void>.value())
        .then((_) => _run(ask, progress, search || ask != null))
        .whenComplete(() {
          if (job.next != null) {
            _runs[_path] = job.next!;
          } else {
            _runs.remove(_path);
          }
        });
    return job.done;
  }

  Future<void> _run(
    AskTvRemoval? ask,
    SyncProgress? progress,
    bool search,
  ) async {
    try {
      if (ask != null) _report(TvMood.updating);
      for (var i = 0; i < 3; i++) {
        try {
          await _attempt(ask, progress, search);
          return;
        } on _Retry {
          continue;
        } on TvChanged {
          continue;
        }
      }
      _report(TvMood.waiting, miss: TvMiss.changing);
    } on TvForgotMe {
      _report(TvMood.forgotten);
    } on TvGone {
      _report(TvMood.waiting, miss: TvMiss.notFound);
    } on TvBusy {
      _report(TvMood.waiting, miss: TvMiss.busy);
    } on BoardTooLarge catch (e) {
      _report(e.onTv ? TvMood.full : TvMood.phoneFull);
    } on TvFull {
      _report(TvMood.full);
    } on TvNoSpace {
      await _pause();
      _report(TvMood.noSpace);
    } on FileSystemException catch (e) {
      await _pause();
      _report(e.osError?.errorCode == 28 ? TvMood.noSpace : TvMood.problem);
    } catch (_) {
      await _pause();
      _report(TvMood.problem);
    }
  }

  Future<void> _change(PairedTv from, PairedTv to) async {
    await _record.update((value) {
      if (jsonEncode(value) != jsonEncode(from)) throw const _Retry();
      return jsonEncode(from) == jsonEncode(to) ? value : to;
    });
    if (to.saving == null) _remember(to);
  }

  Future<bool> _replace(BoardHolder? owner, Board from, Board to) async {
    if (holder != owner) return false;
    try {
      if (owner != null) return await owner.replace(from, to);
      if (opening?.call() == true || Unfinished.any) return false;
      return await Unfinished.track(_save(from, to));
    } on FormatException catch (e) {
      if (e.message == 'Missing photo.') return false;
      rethrow;
    }
  }

  Future<bool> _save(Board from, Board to) async {
    final current = await store.load() ?? const Board([]);
    if (holder != null ||
        opening?.call() == true ||
        current.encode() != from.encode()) {
      return false;
    }
    await store.save(to);
    return true;
  }

  void _finish(PairedTv tv, Board local, String remote) {
    _finished[_path] = (
      phone: tv.phone,
      local: revision(local),
      remote: remote,
      shown: tv.shown,
      at: DateTime.now(),
    );
    _waiting = 0;
    _report(TvMood.upToDate);
  }

  PairedTv _settled(PairedTv record, Board local) {
    final save = record.saving;
    if (save == null) return record;
    // The manifest changes atomically. One changed card is enough to
    // recognize the save even after an unrelated edit.
    final committed = local.cards.any((c) => save.changed[c.id] == stamp(c));
    return committed ? save.next : record.copyWith(clearSaving: true);
  }

  Future<(PairedTv?, Board)> _read({bool attempting = false}) async {
    final record = await _record.read();
    if (record == null) {
      _finished.remove(_path);
      _remember(null);
      return (null, const Board([]));
    }
    final raw = await _board();
    final next = _settled(record, actualBoard(raw));
    // A refresh can see an active save between its intent and the manifest.
    // It can display the settled view without consuming that intent.
    if (next != record && (attempting || !_runs.containsKey(_path))) {
      await _change(record, next);
    } else {
      _remember(next);
    }
    return (next, raw);
  }

  void _localStatus(PairedTv? record, Board local) {
    _remember(record);
    _waiting = 0;
    if (record == null) {
      _report(TvMood.unpaired);
    } else if (!record.ready) {
      _report(TvMood.choose);
    } else {
      _waiting = waiting(local, record);
      _report(
        _waiting == 0 ? TvMood.upToDate : TvMood.waiting,
        miss: TvMiss.notFound,
      );
    }
  }

  Future<void> refresh() async {
    final (record, raw) = await _read();
    _localStatus(record, actualBoard(raw));
  }

  String _content(PairedTv? record, Board local) =>
      '${revision(local)} ${[...?record?.shown]..sort()}';

  Future<void> _pause() async {
    try {
      final (record, raw) = await _read();
      final content = _content(record, actualBoard(raw));
      _failed[_path] = (content, Stopwatch()..start());
    } catch (_) {
      // The next check can fail in the same way.
    }
  }

  Future<void> _attempt(
    AskTvRemoval? ask,
    SyncProgress? progress,
    bool search,
  ) async {
    final owner = holder;
    final (record, raw) = await _read(attempting: true);
    final local = actualBoard(raw);
    if (record == null || !record.ready) {
      _localStatus(record, local);
      return;
    }
    if (_failed[_path] case (final content, final since)
        when ask == null &&
            content == _content(record, local) &&
            since.elapsed < const Duration(minutes: 1)) {
      return;
    }
    _failed.remove(_path);
    _waiting = waiting(local, record);
    final connection = await _connect(record, search);
    if (connection == null) {
      final ids = local.cards.map((c) => c.id).toSet();
      final trimmed = record.copyWith(
        shown: record.shown.intersection(ids),
        kept: record.kept.intersection(ids),
      );
      await _change(record, trimmed);
      _localStatus(trimmed, local);
      return;
    }
    final client = connection.channel;
    final tv = connection.tv;
    try {
      final last = _last;
      if (last != null &&
          last.phone == tv.phone &&
          last.remote == connection.revision &&
          last.local == revision(local) &&
          setEquals(last.shown, tv.shown) &&
          tv.pending.isEmpty) {
        if (record != tv) await _change(record, tv);
        _finish(tv, local, connection.revision);
        return;
      }
      final snapshot = await client.board();
      if (snapshot.display != tv.display) throw const TvStranger();
      AutoPlan compare(bool keep) => compareBoards(
        phone: local,
        tv: snapshot.board,
        names: snapshot.names,
        agreed: tv,
        keepOnTv: keep,
      );
      var plan = compare(false);
      final of = snapshot.board.cards.length, n = plan.removedFromTv;
      if (n > 3 || of > 1 && n == of) {
        final answer = await ask?.call(n, of);
        if (answer == null) {
          _report(TvMood.needsYou, removals: n);
          return;
        }
        if (!answer) plan = compare(true);
      }
      if (record != tv) await _change(record, tv);
      final busy = plan.tvChanges && connection.busy;
      if (ask == null && (plan.phoneChanges || plan.tvChanges && !busy)) {
        _report(TvMood.updating);
      }
      final total = plan.downloads.length + plan.uploads.length;
      var done = 0;
      void advance() => progress?.call(++done, total);
      for (final hash in plan.downloads) {
        final data = await client.photo(hash);
        if (!Receiver.validPhoto(data) || digest(data) != hash) {
          throw const FormatException('Invalid TV photo.');
        }
        await store.addPhoto(data, expected: hash);
        advance();
      }
      final saved = await _commitPhone(owner, raw, tv, plan);
      if (busy) throw const TvBusy();
      await _apply(client, snapshot.revision, saved, plan, advance);
    } finally {
      client.close();
    }
  }

  Future<PairedTv> _commitPhone(
    BoardHolder? owner,
    Board raw,
    PairedTv record,
    AutoPlan plan,
  ) async {
    final local = actualBoard(raw);
    final saved = record.copyWith(
      shown: plan.shown,
      kept: plan.kept,
      agreed: plan.beforeApply,
      pending: {},
    );
    if (plan.phoneChanges) {
      final before = {for (final c in local.cards) c.id: stamp(c)};
      final changed = {
        for (final c in plan.phone.cards)
          if (before[c.id] != stamp(c)) c.id: stamp(c),
      };
      // A category fallback alone has no changed card to recover.
      final intent = changed.isEmpty
          ? record
          : record.copyWith(saving: PhoneSave(changed, saved));
      if (intent != record) await _change(record, intent);
      try {
        if (!await _replace(owner, raw, plan.phone)) {
          if (intent != record) await _change(intent, record);
          throw const _Retry();
        }
        if (identical(_tv, record)) _remember(saved);
        await _change(intent, saved);
      } on _Retry {
        rethrow;
      } catch (_) {
        // The manifest may have reached disk before the holder failed.
        await _read();
        rethrow;
      }
    } else {
      if (holder != owner ||
          actualBoard(await _board()).encode() != local.encode()) {
        throw const _Retry();
      }
      await _change(record, saved);
    }
    return saved;
  }

  Future<void> _apply(
    TvChannel client,
    String previous,
    PairedTv saved,
    AutoPlan plan,
    void Function() advance,
  ) async {
    var remote = previous;
    var current = saved;
    final agreements = {...plan.afterTv};
    if (plan.tvChanges) {
      final uploaded = <String, String>{};
      for (final hash in plan.uploads) {
        final data = await store.photo(hash).readAsBytes();
        if (digest(data) != hash) {
          throw const FormatException('Damaged photo.');
        }
        if (!setEquals((await _record.read())?.shown, saved.shown)) {
          throw const _Retry();
        }
        uploaded[hash] = await client.asset(data);
        advance();
      }
      final outgoing = Board([
        for (final card in plan.tv.cards)
          if (uploaded.containsKey(card.image))
            card.withImage(uploaded[card.image])
          else
            card,
      ]).withPlayback(plan.tv);
      final pending = <String, Agreement?>{
        for (final id in plan.removed) id: null,
      };
      for (final c in outgoing.cards) {
        if (!plan.sent.contains(c.id)) continue;
        pending[c.id] = agreements[c.id] = (
          phone: agreements[c.id]!.phone,
          tv: stamp(c),
        );
      }
      current = saved.copyWith(pending: pending);
      await _change(saved, current);
      remote = await client.apply(previous, outgoing);
      if (remote != revision(outgoing)) throw const TvChanged();
    }
    final finished = current.copyWith(
      agreed: agreements,
      pending: {},
      order: plan.order,
    );
    await _change(current, finished);
    _finish(finished, plan.phone, remote);
  }
}
