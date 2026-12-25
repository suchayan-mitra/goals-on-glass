import 'package:flutter_test/flutter_test.dart';
import 'package:goals_on_glass/data/auto_rules.dart';
import 'package:goals_on_glass/data/board.dart';
import 'package:goals_on_glass/data/pairing.dart';
import 'package:goals_on_glass/data/store.dart';

Slide card(String id, [String? text, String? photo]) =>
    Slide(id: id, text: text ?? id, image: photo);
Board board(String ids) => Board(ids.split('').map(card).toList());
String ids(Board board) => board.cards.map((c) => c.id).join();
Agreement link(Slide c) => (phone: stamp(c), tv: stamp(c));
final base = PairedTv(
  display: newId(),
  phone: newId(),
  host: '10.0.0.1',
  port: 4040,
  fingerprint: digest([1]),
  paired: '2026-01-01',
);

void main() {
  AutoPlan plan(String phone, String tv, String order, {String? shown}) {
    final before = board(order);
    return compareBoards(
      phone: board(phone),
      tv: board(tv),
      names: {},
      agreed: base.copyWith(
        order: order.split(''),
        shown: (shown ?? phone).split('').toSet(),
        agreed: {for (final c in before.cards) c.id: link(c)},
      ),
    );
  }

  // Each letter stands for one version of the same card.
  for (final (linked, shown, p, t, local, remote, visible) in [
    (false, true, 'p', '', 'p', 'p', true),
    (false, false, 'p', '', 'p', '', false),
    (false, false, '', 't', 't', 't', true),
    (false, true, 'p', 'p', 'p', 'p', true),
    (false, true, 'p', 't', 'tp', 't', true),
    (false, false, 'p', 'p', 'p', '', false),
    (false, false, 'p', 't', 'tp', 't', true),
    (true, true, 'a', 'a', 'a', 'a', true),
    (true, true, 'p', 'a', 'p', 'p', true),
    (true, true, '', 'a', '', '', false),
    (true, false, 'p', 'a', 'p', '', false),
    (true, false, 'a', 'a', 'a', '', false),
    (true, true, 'a', 't', 't', 't', true),
    (true, true, 'a', '', 'a', '', false),
    (true, true, 'p', '', 'p', '', false),
    (true, true, 'p', 'p', 'p', 'p', true),
    (true, true, 'p', 't', 'tp', 't', true),
    (true, true, '', 't', 't', 't', true),
    (true, false, 'a', 't', 't', '', false),
    (true, false, 'p', 't', 'tp', '', false),
    (true, false, 'p', '', 'p', '', false),
    (true, true, '', '', '', '', false),
  ]) {
    AutoPlan compare(bool keep) => compareBoards(
      phone: Board([if (p != '') card('x', p)]),
      tv: Board([if (t != '') card('x', t)]),
      names: {},
      agreed: base.copyWith(
        shown: {if (shown) 'x'},
        agreed: {if (linked) 'x': link(card('x', 'a'))},
      ),
      keepOnTv: keep,
    );
    final label = 'linked=$linked shown=$shown phone=$p tv=$t';
    test(label, () {
      final result = compare(false);
      expect(result.phone.cards.map((c) => c.text).join(), local);
      expect(result.tv.cards.map((c) => c.text).join(), remote);
      expect(result.shown, {if (visible) 'x'});
      expect(result.conflicts, local.length == 2 ? 1 : 0);
      expect(compare(false).phone.encode(), result.phone.encode());
      expect(result.removedFromTv, t != '' && remote == '' ? 1 : 0);
      expect(result.afterTv.keys.toSet(), {if (visible) 'x'});
      expect(result.phoneChanges, p != local);
      expect(result.tvChanges, t != remote);
      expect(result.kept, {if (local.length == 2) result.phone.cards.last.id});
      if (local.length == 2) expect(result.kept, isNot(contains('x')));
      final again = compareBoards(
        phone: result.phone,
        tv: result.tv,
        names: {},
        agreed: base.copyWith(
          agreed: result.afterTv,
          shown: result.shown,
          kept: result.kept,
        ),
      );
      expect(again.phoneChanges || again.tvChanges, false);
      expect(again.kept, result.kept);
    });
    if (t != '' && remote == '') {
      test('keep $label', () {
        final result = compare(true);
        expect(result.shown, {'x'});
        expect(result.tv.cards.single.text, t);
        expect(result.removedFromTv, 0);
        expect(result.afterTv.keys, ['x']);
        expect(
          result.phone.cards.map((c) => c.text),
          contains(p == '' ? t : local[0]),
        );
      });
    }
  }

  test(
    'a hidden conflict keeps the private version next to its replacement',
    () {
      final result = compareBoards(
        phone: Board([card('a', 'mine'), card('b')]),
        tv: Board([card('a', 'theirs')]),
        names: {},
        agreed: base.copyWith(agreed: {'a': link(card('a'))}),
      );
      expect(result.phone.cards.map((c) => c.text), ['theirs', 'mine', 'b']);
      expect(result.kept.single, result.phone.cards[1].id);
      expect(result.tv.cards, isEmpty);
    },
  );

  test('reuse either name for a photo already present on the destination', () {
    final a = digest([1]), b = digest([2]), c = digest([3]), d = digest([4]);
    final result = compareBoards(
      phone: Board([card('x', 'x', a), card('s', 's', a), card('u', 'u', c)]),
      tv: Board([card('x', 'x', b), card('t', 't', b), card('v', 'v', d)]),
      names: {b: a},
      agreed: base.copyWith(shown: {'x', 's', 'u'}),
    );
    expect(result.uploads, {c});
    expect(result.downloads, {d});
    expect(result.tv.cards.firstWhere((x) => x.id == 's').image, b);
    expect(result.phone.cards.firstWhere((x) => x.id == 't').image, a);
    expect(result.conflicts, 0);
    expect(result.afterPhone.keys, unorderedEquals(['x', 't', 'v']));
    expect(result.afterTv['s'], (
      phone: stamp(card('s', 's', a)),
      tv: stamp(card('s', 's', b)),
    ));
    expect(result.afterTv['x'], (
      phone: stamp(card('x', 'x', a)),
      tv: stamp(card('x', 'x', b)),
    ));
    final same = compareBoards(
      phone: Board([card('a', 'a', a)]),
      tv: Board([card('b', 'b', a)]),
      names: {},
      agreed: base.copyWith(shown: {'a'}),
    );
    expect(same.uploads, isEmpty);
    expect(same.downloads, isEmpty);
  });

  test('a lost answer never lets another phone\'s older card win', () {
    // This phone switched the card off after taking the TV's newer version.
    // The TV removed it, the answer was lost, and another phone put back the
    // version it still had.
    AutoPlan after(Map<String, Agreement?> pending) => compareBoards(
      phone: Board([card('x', 'newer')]),
      tv: Board([card('x', 'older')]),
      names: {},
      agreed: base.copyWith(
        agreed: {'x': link(card('x', 'newer'))},
        pending: pending,
      ),
    );
    final result = after({'x': null});
    expect(result.phone.cards.map((c) => c.text), ['older', 'newer']);
    expect(result.conflicts, 1);
    // Without a lost answer, this is an edit on the TV to a card nobody else
    // changed, and it replaces the phone's version.
    expect(after({}).phone.cards.map((c) => c.text), ['older']);
  });

  test('settle only pending changes confirmed by the TV', () {
    final state = base.copyWith(
      shown: {'a', 'b', 'c'},
      agreed: {for (final c in board('abc').cards) c.id: link(c)},
      pending: {
        'a': link(card('a', 'sent')),
        'b': null,
        'c': link(card('c', 'lost')),
      },
    );
    final result = compareBoards(
      phone: Board([card('a', 'later'), card('b'), card('c', 'new')]),
      tv: Board([card('a', 'sent'), card('c')]),
      names: {},
      agreed: state,
    );
    expect(result.tv.cards.map((c) => c.text), ['later', 'b', 'new']);
    expect(result.conflicts, 0);
    expect(result.afterPhone, isEmpty);
  });

  test(
    'keeping a hidden edited card on the TV protects the unsent version from future edits',
    () {
      final result = compareBoards(
        phone: Board([card('a', 'private')]),
        tv: board('a'),
        names: {},
        keepOnTv: true,
        agreed: base.copyWith(agreed: {'a': link(card('a'))}),
      );
      final again = compareBoards(
        phone: result.phone,
        tv: Board([card('a', 'later')]),
        names: {},
        agreed: base.copyWith(
          shown: result.shown,
          agreed: result.afterTv,
          kept: result.kept,
        ),
      );
      expect(
        again.phone.cards.map((c) => c.text),
        containsAll(['private', 'later']),
      );
      expect(again.kept, hasLength(1));
    },
  );

  test('only a phone reorder moves existing shared slots', () {
    expect(ids(plan('abc', 'cxba', 'abc').tv), 'cxba');
    expect(ids(plan('bca', 'cxba', 'abc').tv), 'bxca');
    expect(ids(plan('pacqb', 'abxc', 'abc', shown: 'acb').tv), 'acxb');
    expect(ids(plan('abc', 'xaybz', 'ab').phone), 'abcxyz');
    expect(ids(plan('paqb', 'ba', 'ab', shown: 'ab').tv), 'ba');
  });
  test('new cards seek an earlier then a later neighbour', () {
    expect(ids(plan('nab', 'xab', 'ab').tv), 'xnab');
    expect(ids(plan('anmb', 'axb', 'ab').tv), 'anmxb');
    expect(ids(plan('abn', 'abx', 'ab').tv), 'abnx');
    expect(ids(plan('nm', 'xy', '').tv), 'xynm');
    expect(ids(plan('pnaqb', 'xab', 'ab', shown: 'nab').tv), 'xnab');
  });
  test('playback stays local and the untouched demo has no cards', () {
    final result = compareBoards(
      phone: Board([card('x')], seconds: 3, shuffle: true),
      tv: Board([card('y')], seconds: 10, fade: false),
      names: {},
      agreed: base.copyWith(shown: {'x'}),
    );
    expect(
      (result.phone.seconds, result.phone.shuffle, result.phone.fade),
      (3, true, true),
    );
    expect(
      (result.tv.seconds, result.tv.shuffle, result.tv.fade),
      (10, false, false),
    );
    expect(
      compareBoards(
        phone: Board.demo,
        tv: Board.demo,
        names: {},
        agreed: base,
      ).phone.cards,
      isEmpty,
    );
  });
  test('an edit to the last card in a category clears either filter', () {
    const old = Slide(id: 'a', text: 'first', category: 'work');
    const filtered = Board([old], category: 'work');
    for (final onTv in [true, false]) {
      final result = compareBoards(
        phone: onTv ? board('a') : filtered,
        tv: onTv ? filtered : board('a'),
        names: {},
        agreed: base.copyWith(shown: {'a'}, agreed: {'a': link(old)}),
      );
      expect(result.phone.category, isEmpty);
      expect(result.tv.category, isEmpty);
    }
  });

  test('either board can reach its own limit', () {
    final full = Board(List.generate(maxCards, (i) => card('n$i')));
    for (final onTv in [false, true]) {
      expect(
        () => compareBoards(
          phone: onTv ? board('a') : full,
          tv: onTv ? full : board('a'),
          names: {},
          agreed: base.copyWith(shown: {'a'}),
        ),
        throwsA(isA<BoardTooLarge>().having((e) => e.onTv, 'onTv', onTv)),
      );
    }
  });
  test('offline count includes additions, edits, hides and deletions', () {
    final record = base.copyWith(
      shown: {'a', 'c', 'd'},
      agreed: {for (final c in board('abce').cards) c.id: link(c)},
    );
    expect(
      waiting(
        Board([card('a'), card('b'), card('c', 'new'), card('d'), card('f')]),
        record,
      ),
      4,
    );
    expect(waiting(board('f'), base), 0);
  });
}
