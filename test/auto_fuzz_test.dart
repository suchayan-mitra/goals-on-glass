import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:goals_on_glass/data/auto_rules.dart';
import 'package:goals_on_glass/data/auto_sync.dart';
import 'package:goals_on_glass/data/board.dart';
import 'package:goals_on_glass/data/pairing.dart';
import 'package:goals_on_glass/data/store.dart';
import 'package:goals_on_glass/data/tv_channel.dart';
import 'package:goals_on_glass/data/tv_host.dart';

/// Stops a sync at a chosen step, or changes a board in the middle of it.
class _Cut {
  final history = <String>[];
  int? left;
  int hits = 0;
  void Function(String)? instead;
  bool Function()? mutate;
  void call(String where) {
    if (left == null) return;
    if (left == 0) {
      if (mutate!()) {
        left = null;
        hits++;
        instead!(where);
        return;
      }
      history.add('cut $where');
      left = null;
      hits++;
      throw Exception('Interrupted at $where');
    }
    left = left! - 1;
  }
}

class _File extends PairedTvFile {
  _File(super.store, this.cut);
  final _Cut cut;
  PairedTv? value = PairedTv(
    display: newId(),
    phone: newId(),
    host: '10.0.0.1',
    port: 2000,
    fingerprint: digest([1]),
    paired: '2026-01-01',
    ready: true,
  );
  @override
  Future<PairedTv?> read() async {
    cut('read');
    return value;
  }

  @override
  Future<PairedTv?> update(PairedTv? Function(PairedTv?) change) async {
    cut('before record');
    value = change(value);
    cut('after record');
    return value;
  }
}

class _Keys implements PairKeys {
  @override
  Future<String?> read(String display) async => 'key';
  @override
  Future<void> write(String display, String key) async {}
  @override
  Future<void> delete(String display) async {}
}

class _NoFinder implements TvFinder {
  @override
  Future<(String, int)?> find(String display, Duration limit) async => null;
}

class _Device implements BoardHolder {
  @override
  bool get busy => false;
  _Device(Directory root, String name, this.cut)
    : store = BoardStore(Directory('${root.path}/$name')) {
    store.dir.createSync();
    file = _File(store, cut);
  }
  late final _File file;
  final BoardStore store;
  final _Cut cut;
  @override
  Board board = const Board([]);
  final staged = <String, String>{};
  final exposed = <String>{};
  void expose() {
    for (final c in board.cards) {
      final v = file.value!;
      if (v.shown.contains(c.id) ||
          v.saving?.next.shown.contains(c.id) == true) {
        exposed.add('${c.text}/${c.image}');
      }
    }
  }

  void save(List<Slide> cards) {
    board = board.withCards(cards);
    final keep = board.uploads;
    for (final photo in store.dir.listSync()) {
      if (!keep.any((hash) => photo.path.endsWith('$hash.png'))) {
        photo.deleteSync();
      }
    }
  }

  @override
  Future<bool> replace(Board from, Board to) async {
    cut('before replace');
    if (from.encode() != board.encode()) return false;
    if (to.uploads.any((h) => !store.photo(h).existsSync())) {
      throw const FormatException('Missing photo.');
    }
    save(to.cards);
    cut('after replace');
    return true;
  }
}

class _Link implements TvChannel {
  _Link(this.tv, this.phone, this.names, this.encode);
  final _Device tv, phone;
  final Map<String, String> names;
  final bool encode;
  _Cut get cut => phone.cut;
  String get display => phone.file.value!.display;
  String get rev => digest(utf8.encode(tv.board.encode()));
  @override
  Future<TvState> state() async {
    cut('state');
    return (display: display, revision: rev, busy: false);
  }

  @override
  Future<
    ({String display, String revision, Board board, Map<String, String> names})
  >
  board() async {
    cut('board');
    return (
      display: display,
      revision: rev,
      board: tv.board,
      names: {
        for (final hash in tv.board.uploads)
          if (names.containsKey(hash)) hash: names[hash]!,
      },
    );
  }

  @override
  Future<Uint8List> photo(String hash) async {
    cut('photo');
    if (!tv.board.uploads.contains(hash)) throw const TvChanged();
    return tv.store.photo(hash).readAsBytesSync();
  }

  @override
  Future<String> asset(Uint8List data) async {
    final original = digest(data);
    expect(
      phone.exposed.any((v) => v.endsWith('/$original')),
      true,
      reason:
          'private photo sent ${original.substring(0, 6)} phone=${phone.board.cards.where((c) => c.image == original).map((c) => '${c.id}/${c.text}/${phone.file.value!.shown.contains(c.id)}')} tv=${tv.board.cards.where((c) => c.isUpload).map((c) => '${c.id}/${c.text}/${c.image!.substring(0, 6)}/${names[c.image]?.substring(0, 6)}')}',
    );
    cut('before asset');
    final saved = await tv.store.addPhoto(
      encode ? Uint8List.fromList([...data, 77]) : data,
    );
    phone.staged[saved] = original;
    cut('after asset');
    return saved;
  }

  @override
  Future<String> apply(String revision, Board board) async {
    final there = tv.board.cards.map((c) => '${c.text}/${c.image}').toSet();
    for (final c in board.cards) {
      final image = phone.staged[c.image] ?? c.image;
      final v = '${c.text}/$image';
      if (there.contains('${c.text}/${c.image}')) continue;
      final roots = {
        v,
        '${c.text}/${names[c.image] ?? c.image}',
        '${c.text}/${c.image}',
      };
      expect(
        roots.any(phone.exposed.contains),
        true,
        reason: 'private words sent: $v',
      );
    }
    cut('before apply');
    if (revision != rev) throw const TvChanged();
    for (final hash in board.uploads.difference(tv.board.uploads)) {
      final o = phone.staged[hash];
      if (o == null || !tv.store.photo(hash).existsSync()) {
        phone.staged.clear();
        throw const TvChanged();
      }
      names[hash] = o;
    }
    tv.save(board.cards);
    phone.staged.clear();
    cut('after apply');
    return rev;
  }

  @override
  Future<void> forget() async {}
  @override
  void close() {}
}

void main() {
  // Set SYNC_SEED and SYNC_HISTORIES to look further than the usual run does.
  final base = int.parse(Platform.environment['SYNC_SEED'] ?? '1');
  final count = int.parse(Platform.environment['SYNC_HISTORIES'] ?? '36');
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
  );
  for (var part = 0; part < 4; part++) {
    test(
      'two phones and a TV keep every card, part $part',
      () async {
        var cuts = 0, edits = 0;
        for (var run = 0; run < count; run++) {
          final seed = base * 1000000 + part * 100000 + run;
          final rand = Random(seed);
          final root = await Directory.systemTemp.createTemp('goals-history-');
          final cut = _Cut();
          final devices = [
            for (final n in ['a', 'b', 'tv']) _Device(root, n, cut),
          ];
          final tv = devices.last;
          final names = <String, String>{};
          final protected = <String>{}, retired = <String>{};
          var step = 0;
          String version(Slide card) {
            var image = card.image;
            while (names[image] != null && names[image] != image) {
              image = names[image];
            }
            return '${card.text}/$image';
          }

          void check(String why) {
            final found = <String>{};
            for (final d in devices) {
              d.expose();
              found.addAll(d.board.cards.map(version));
              for (final hash in d.board.uploads) {
                expect(d.store.photo(hash).existsSync(), true, reason: why);
              }
            }
            protected.removeAll(retired);
            expect(
              protected.difference(found),
              isEmpty,
              reason: 'lost a version: $why',
            );
            protected.addAll(found.difference(retired));
          }

          void edit(int index, [bool mid = false]) {
            step++;
            final d = devices[index];
            final cards = d.board.cards.toList();
            final n = cards.isEmpty ? 0 : rand.nextInt(cards.length);
            final action = cards.isEmpty ? 0 : rand.nextInt(7);
            cut.history.add(
              '${mid ? '  mid ' : ''}$step ${['a', 'b', 'tv'][index]} action $action ${cards.isEmpty ? '' : cards[n].id}',
            );
            switch (action) {
              case 0:
                cards.add(Slide(id: 'c$step', text: 'new$step'));
                if (index < 2 && rand.nextInt(4) > 0) {
                  // The board is saved first, then the switch.
                  d.save(cards);
                  final v = d.file.value!;
                  d.file.value = v.copyWith(
                    shown: {...v.shown, 'c$step'},
                    saving: v.saving == null
                        ? null
                        : PhoneSave(
                            v.saving!.changed,
                            v.saving!.next.copyWith(
                              shown: {...v.saving!.next.shown, 'c$step'},
                            ),
                          ),
                  );
                }
              case 1:
                retired.add(version(cards[n]));
                cards[n] = Slide(
                  id: cards[n].id,
                  text: 'edit$step',
                  image: cards[n].image,
                );
              case 2:
                retired.add(version(cards[n]));
                final data = Uint8List.fromList([
                  ...png,
                  seed % 251,
                  step % 251,
                  step ~/ 251,
                ]);
                final hash = digest(data);
                d.store.photo(hash).writeAsBytesSync(data);
                cards[n] = cards[n].withImage(hash);
              case 3:
                retired.add(version(cards.removeAt(n)));
              case 4:
                cards.insert(rand.nextInt(cards.length), cards.removeAt(n));
              case 5 || 6:
                if (index == 2) {
                  cards.add(Slide(id: 'web$step', text: 'browser$step'));
                } else {
                  final v = d.file.value!, id = cards[n].id;
                  Set<String> flip(Set<String> s) =>
                      v.shown.contains(id) ? s.difference({id}) : {...s, id};
                  final save = v.saving;
                  d.file.value = v.copyWith(
                    shown: flip(v.shown),
                    kept: v.kept.difference({id}),
                    saving: save == null
                        ? null
                        : PhoneSave(
                            save.changed,
                            save.next.copyWith(
                              shown: flip(save.next.shown),
                              kept: save.next.kept.difference({id}),
                            ),
                          ),
                  );
                }
            }
            d.save(cards);
            d.expose();
          }

          Future<TvMood> sync(
            int who, {
            bool trouble = false,
            bool? answer = true,
          }) async {
            final d = devices[who];
            AutoSync.holder = d;
            final gone = <String>{};
            final before = d.board.cards.map((c) => c.id).toSet();
            d.expose();
            if (trouble) {
              cut.left = rand.nextInt(16);
              final kill = rand.nextBool();
              cut.mutate = () => !kill;
              cut.instead = (where) {
                edits++;
                cut.history.add('  at $where');
                final keep = d.board.cards.map((c) => c.id).toSet();
                edit(rand.nextBool() ? 2 : who, true);
                gone.addAll(
                  keep.difference(d.board.cards.map((c) => c.id).toSet()),
                );
              };
            }
            final hits = cut.hits;
            cut.history.add('sync $who trouble $trouble answer $answer');
            final service = AutoSync(
              d.store,
              keys: _Keys(),
              finder: _NoFinder(),
              record: d.file,
              channel: (_, _) => _Link(tv, d, names, seed.isEven),
            );
            await service.run(
              ask: answer == null && !trouble ? null : (_, _) async => answer,
            );
            cut.left = null;
            if (cut.hits > hits) cuts++;
            final now = d.board.cards.map((c) => c.id).toSet();
            expect(
              before.difference(gone).difference(now),
              isEmpty,
              reason: 'phone lost a card',
            );
            check('sync');
            // With trouble, an edit during the sync can still be waiting.
            if (!trouble && service.status.value.mood == TvMood.upToDate) {
              expect(waiting(d.board, d.file.value!), 0, reason: 'line');
            }
            final mood = service.status.value.mood;
            service.dispose();
            return mood;
          }

          try {
            for (var i = 0; i < 60; i++) {
              final many = rand.nextInt(8) == 0 ? 6 : 1;
              for (var k = 0; k < many; k++) {
                edit(rand.nextInt(3));
                check('edit');
              }
              if (rand.nextInt(3) == 0) {
                await sync(
                  rand.nextInt(2),
                  trouble: rand.nextInt(3) > 0,
                  answer: [true, true, false, null][rand.nextInt(4)],
                );
              }
              if (rand.nextInt(6) == 0) {
                final who = rand.nextInt(2), d = devices[who];
                expect(await sync(who), TvMood.upToDate);
                final shown = d.board.cards
                    .where((c) => d.file.value!.shown.contains(c.id))
                    .toList();
                expect(
                  shown.map((c) => c.id).toSet(),
                  tv.board.cards.map((c) => c.id).toSet(),
                  reason: 'same cards on both',
                );
                expect(
                  shown.map(version).toSet(),
                  tv.board.cards.map(version).toSet(),
                  reason: 'same versions on both',
                );
                final done = jsonEncode([
                  tv.board.encode(),
                  d.board.encode(),
                  d.file.value!.toJson(),
                ]);
                expect(await sync(who), TvMood.upToDate);
                expect(
                  jsonEncode([
                    tv.board.encode(),
                    d.board.encode(),
                    d.file.value!.toJson(),
                  ]),
                  done,
                  reason: 'second sync changed something',
                );
              }
            }
          } catch (e, s) {
            fail(
              'Seed $seed\n${cut.history.join('\n')}\n$e\n${s.toString().split('\n').take(12).join('\n')}',
            );
          } finally {
            AutoSync.holder = null;
            await root.delete(recursive: true);
          }
        }
        // The test means nothing if the trouble never happened.
        expect(cuts, greaterThan(count));
        expect(edits, greaterThan(count));
      },
      timeout: const Timeout(Duration(minutes: 5)),
    );
  }
}
