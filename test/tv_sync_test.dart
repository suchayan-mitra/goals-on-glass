import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:goals_on_glass/data/board.dart';
import 'package:goals_on_glass/data/drive.dart';
import 'package:goals_on_glass/data/folder.dart';
import 'package:goals_on_glass/data/local_share.dart';
import 'package:goals_on_glass/data/receiver.dart';
import 'package:goals_on_glass/data/store.dart';
import 'package:goals_on_glass/data/tv_sync.dart';

void main() {
  late BoardStore phone, tv;
  late Board display;
  late SharedTvBoard shared;
  late Receiver server;
  late TvSync sync;
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
  );
  const private = Slide(id: 'private', text: 'Unsent note');
  const local = Board([private]);
  Future<bool> allow(String _) async => true;
  setUp(() async {
    final tmp = await Directory.systemTemp.createTemp('gog-');
    addTearDown(() => tmp.delete(recursive: true));
    phone = BoardStore(Directory('${tmp.path}/phone'));
    tv = BoardStore(Directory('${tmp.path}/tv'));
    display = Board([
      Slide(
        id: 'upload',
        image: await tv.addPhoto(png),
        seconds: 3,
        category: 'House',
      ),
    ], seconds: 4);
    await tv.save(display);
    await phone.save(local);
    shared = SharedTvBoard(tv, () => display, (b) => display = b);
    server = await Receiver.open(
      '',
      (_, _) async => false,
      loopback: InternetAddress.loopbackIPv4,
    );
    addTearDown(server.close);
    expect(server.syncLink, isNull);
    server.share(shared.handle);
    sync = TvSync(
      TvLink.parse(server.syncLink!, allowLoopbackForTest: true)!,
      phone,
    );
  });

  test(
    'normal upload key cannot read TV content, a closed sync key immediately expires',
    () async {
      final link = Uri.parse(server.link);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final req = await client.postUrl(
        link.removeFragment().replace(path: '/sync/board'),
      );
      req.headers.set('Authorization', 'Bearer ${link.fragment}');
      final response = await req.close();
      expect(response.statusCode, 403);
      await response.drain<void>();
      expect(await shared.handle('/sync/${digest([4])}', Uint8List(0)), isNull);
      server.share(null);
      await expectLater(
        sync.run(local, approve: allow),
        throwsA(isA<HttpException>()),
      );
    },
  );

  test(
    'pull a QR photo, edit and delete it from the phone without sharing private drafts',
    () async {
      expect(await sync.run(local, approve: (_) async => false), isNull);
      expect((await phone.load())!.cards.single.id, 'private');
      var draft = (await sync.run(local, approve: allow))!;
      expect(draft.cards.last.seconds, 3);
      expect(draft.cards.last.category, 'House');
      expect(await phone.photo(draft.cards.last.image!).readAsBytes(), png);
      final edited = Slide.parse({
        ...draft.cards.last.toJson(),
        'text': 'Garden',
        'seconds': 4,
      });
      draft = (await sync.run(
        draft.withCards([private, edited]),
        approve: allow,
      ))!;
      expect(display.cards.single.text, 'Garden');
      expect(display.cards.single.seconds, 4);
      expect(draft.cards.first.id, 'private');
      final removed = await sync.run(
        local,
        approve: (description) async {
          expect(description, contains('TV · 0 updated, 1 removed'));
          return true;
        },
      );
      expect(removed!.cards.single.id, 'private');
      expect(display.cards, isEmpty);
      expect((await tv.load())!.cards, isEmpty);
    },
  );

  test(
    'the TV can add, edit and remove a linked card without removing phone-only cards',
    () async {
      var draft = (await sync.run(local, approve: allow))!;
      display = display.withCards([
        Slide.parse({
          ...display.cards.first.toJson(),
          'text': 'Changed on display',
        }),
        const Slide(id: 'web', text: 'New QR note'),
      ]);
      draft = (await sync.run(draft, approve: allow))!;
      expect(draft.cards.map((c) => c.text), [
        'Unsent note',
        'Changed on display',
        'New QR note',
      ]);
      display = display.withCards([]);
      draft = (await sync.run(draft, approve: allow))!;
      expect(draft.cards.single.id, 'private');
    },
  );

  test(
    'concurrent edits keep both versions and stale approvals never overwrite an upload',
    () async {
      display = const Board([Slide(id: 'one', text: 'Before')]);
      await sync.run(local, approve: allow);
      display = const Board([Slide(id: 'one', text: 'TV')]);
      final draft = (await sync.run(
        const Board([private, Slide(id: 'one', text: 'Phone')]),
        approve: allow,
      ))!;
      expect(
        draft.cards.map((c) => c.text),
        containsAll(['TV', 'Phone', 'Unsent note']),
      );
      expect(display.cards.single.text, 'TV');
      await expectLater(
        sync.run(
          draft,
          approve: (summary) async {
            display = display.withCards([
              ...display.cards,
              const Slide(id: 'late', text: 'Late upload'),
            ]);
            return true;
          },
        ),
        throwsA(isA<HttpException>()),
      );
      expect(display.cards.last.id, 'late');
      expect((await phone.load())!.encode(), draft.encode());
    },
  );

  test('two editors changing one photo keep both versions', () async {
    // Only the Drive listing and the photo bytes are simulated. No Google login.
    final second = BoardStore(Directory('${phone.dir.parent.path}/second'));
    Future<Board> refresh(BoardStore store, Uint8List data) async {
      final folder = PhotoFolder(store, 'test@example.invalid');
      return (await folder.refresh(
        board: await store.load() ?? const Board([]),
        folder: 'sample',
        photos: [RemoteFile('one-id', 'picture.png', '', digest(data))],
        read: (_, _) async => data,
        normalize: store.addPhoto,
        approve: (_, _, _) async => true,
      ))!;
    }

    // Model the two editors, for example a host app and the standalone app.
    display = const Board([]);
    await tv.save(display);
    final incoming = IncomingCards(tv, tv.addPhoto);
    final uploads = await Receiver.open(
      '',
      (_, _) async => false,
      loopback: InternetAddress.loopbackIPv4,
      receiveBoard: (route, bytes) async {
        if (route == '/asset') return incoming.stage(bytes);
        final update = await incoming.apply(display, bytes);
        if (update == null) return false;
        display = update;
        return true;
      },
      receipt: () => boardReceipt(tv, incoming),
    );
    addTearDown(uploads.close);
    Future<void> sendPhoto(BoardStore store, Board board) async {
      final sent = board.withCards(
        board.cards.where((c) => c.isUpload).toList(),
      );
      final link = TvLink.parse(uploads.link, allowLoopbackForTest: true)!;
      final receipt = await link.send(sent, store, applyPlayback: false);
      await linkSent(store, sent, receipt);
    }

    const icons = 'ios/Runner/Assets.xcassets';
    final b = await File(
      '$icons/AppIcon.appiconset/Icon-App-40x40@2x.png',
    ).readAsBytes();
    final c = await File(
      '$icons/LaunchImage.imageset/LaunchImage.png',
    ).readAsBytes();
    await sendPhoto(phone, await refresh(phone, png));
    final first = await refresh(phone, b);
    final other = await refresh(second, c);
    await sendPhoto(second, other);
    expect(first.cards.last.id, display.cards.single.id);
    expect(first.uploads.single, isNot(display.uploads.single));
    final result = (await sync.run(
      first,
      approve: (summary) async {
        expect(summary, contains('1 conflicting'));
        return true;
      },
    ))!;
    expect(await phone.photo(digest(b)).exists(), isTrue);
    expect(
      result.uploads,
      containsAll([digest(b), digest(c)]),
      reason: 'Preserve both versions of a photo changed independently.',
    );
    expect(result.cards, hasLength(first.cards.length + 1));
    // The choice is kept. Another sync finds nothing to do.
    final again = (await sync.run(
      result,
      approve: (summary) async {
        expect(summary, contains('Phone · 0 new, 0 updated, 0 removed'));
        expect(summary, contains('TV · 0 updated, 0 removed'));
        expect(summary, isNot(contains('conflicting')));
        return true;
      },
    ))!;
    expect(again.encode(), result.encode());
  });
  group('cards sent with the ordinary code', () {
    late Receiver uploads;
    late IncomingCards incoming;
    // A real TV re-encodes each photo, so its fingerprint differs.
    final encoded = Uint8List.fromList([...png, 0]);

    setUp(() async {
      display = const Board([Slide(id: 'other', text: 'Already on TV')]);
      await tv.save(display);
      incoming = IncomingCards(tv, (_) => tv.addPhoto(encoded));
      uploads = await Receiver.open(
        '',
        (_, _) async => false,
        loopback: InternetAddress.loopbackIPv4,
        receiveBoard: (route, data) async {
          if (route == '/asset') return incoming.stage(data);
          final next = await incoming.apply(display, data);
          if (next != null) display = next;
          return next != null;
        },
        receipt: () => boardReceipt(tv, incoming),
      );
      addTearDown(uploads.close);
    });

    Future<Board> send({bool link = true}) async {
      final sent = Board([
        Slide(
          id: 'photo',
          image: await phone.addPhoto(png),
          category: ' Home ',
        ),
        const Slide(id: 'note', text: 'First words'),
      ]);
      await phone.save(sent);
      final receipt = await TvLink.parse(
        uploads.link,
        allowLoopbackForTest: true,
      )!.send(sent, phone, applyPlayback: false);
      if (link) expect(await linkSent(phone, sent, receipt), isTrue);
      expect(display.cards, hasLength(3));
      return sent;
    }

    test('a phone that never saved a board can link the samples', () async {
      final fresh = BoardStore(Directory('${phone.dir.path}/not-yet'));
      final receipt = await TvLink.parse(
        uploads.link,
        allowLoopbackForTest: true,
      )!.send(Board.demo, fresh, applyPlayback: false);
      expect(await linkSent(fresh, Board.demo, receipt), isTrue);
      expect(await linkSent(fresh, Board.demo, receipt), isTrue);
    });

    test('a receipt names only what this sender delivered', () async {
      await tv.save(Board([Slide(id: 'x', image: await tv.addPhoto(png))]));
      final sent = await send(link: false);
      final reply =
          jsonDecode(utf8.decode(await boardReceipt(tv, incoming)))
              as Map<String, dynamic>;
      expect(reply.keys, ['display', 'photos']);
      expect(reply['photos'], {sent.uploads.single: digest(encoded)});
      expect(reply['display'], matches(RegExp(r'^[a-f0-9]{32}$')));
    });

    test('later edits on the phone update the same TV cards', () async {
      final sent = await send();
      final edited = sent.withCards([
        Slide.parse({...sent.cards.first.toJson(), 'text': 'Our garden'}),
        Slide.parse({...sent.cards.last.toJson(), 'text': 'Better words'}),
      ]);
      final result = (await sync.run(
        edited,
        approve: (summary) async {
          expect(summary, contains('TV · 2 updated, 0 removed'));
          expect(summary, isNot(contains('conflicting')));
          return true;
        },
      ))!;
      expect(display.cards.map((c) => c.id), ['other', 'photo', 'note']);
      expect(display.cards[1].text, 'Our garden');
      expect(display.cards[1].image, digest(encoded));
      expect(display.cards[2].text, 'Better words');
      // The phone keeps its own copy of the photo, and gains the other card.
      expect(result.cards.map((c) => c.id), ['photo', 'note', 'other']);
      expect(result.cards.first.image, sent.cards.first.image);
      // Nothing is left to do.
      await sync.run(
        result,
        approve: (summary) async {
          expect(summary, contains('Phone · 0 new, 0 updated, 0 removed'));
          expect(summary, contains('TV · 0 updated, 0 removed'));
          return true;
        },
      );
    });

    test('later edits on the TV update the same phone cards', () async {
      final sent = await send();
      display = display.withCards([
        for (final card in display.cards)
          Slide.parse({...card.toJson(), 'text': 'TV ${card.id}'}),
      ]);
      final result = (await sync.run(sent, approve: allow))!;
      expect(result.cards.map((c) => c.text), [
        'TV photo',
        'TV note',
        'TV other',
      ]);
      expect(result.cards.first.image, sent.cards.first.image);
    });

    test('a photo replaced from elsewhere reaches an untouched card', () async {
      final sent = await send();
      final other = await tv.addPhoto(Uint8List.fromList([...png, 1]));
      display = display.withCards([
        for (final card in display.cards)
          card.id == 'photo' ? card.withImage(other) : card,
      ]);
      final result = (await sync.run(
        sent,
        approve: (summary) async {
          expect(summary, contains('1 updated'));
          expect(summary, isNot(contains('conflicting')));
          return true;
        },
      ))!;
      expect(result.cards.map((c) => c.id), ['photo', 'note', 'other']);
      expect(result.cards.first.image, other);
    });

    test('a damaged display name is replaced and sync goes on', () async {
      final sent = await send();
      await File('${tv.dir.path}/display-id').writeAsBytes([0xff, 0xfe, 0]);
      expect(await displayId(tv), matches(RegExp(r'^[a-f0-9]{32}$')));
      expect(await sync.run(sent, approve: allow), isNotNull);
    });

    test('a card removed from the phone does not come back', () async {
      final sent = await send();
      final result = (await sync.run(
        sent.withCards([sent.cards.last]),
        removing: (side, count, of) async {
          expect((side, count, of), (SyncSide.tv, 1, 3));
          return true;
        },
        approve: allow,
      ))!;
      expect(display.cards.map((c) => c.id), ['other', 'note']);
      expect(result.cards.map((c) => c.id), ['note', 'other']);
    });

    test('an older TV sends no receipt and the send still counts', () async {
      final sent = await send(link: false);
      expect(await linkSent(phone, sent, Uint8List(0)), isFalse);
      expect(
        phone.dir.listSync().where((f) => f.path.contains('linked-')),
        isEmpty,
      );
    });
  });

  test('clearing the phone never empties the TV unless asked to', () async {
    final linked = (await sync.run(local, approve: allow))!;
    expect(linked.cards, hasLength(2));
    final before = display.encode();
    // Cancel changes nothing.
    expect(
      await sync.run(
        const Board([]),
        removing: (_, _, _) async => null,
        approve: (_) async => fail('Cancelled before the summary'),
      ),
      isNull,
    );
    expect(display.encode(), before);
    // Keep brings the card and its photo back to the phone.
    await phone.save(const Board([]));
    final kept = (await sync.run(
      const Board([]),
      removing: (side, count, of) async {
        expect((side, count, of), (SyncSide.tv, 1, 1));
        return false;
      },
      approve: (summary) async {
        expect(summary, contains('TV · 0 updated, 0 removed'));
        return true;
      },
    ))!;
    expect(display.encode(), before);
    expect(kept.cards.single.id, 'upload');
    expect(await phone.photo(kept.cards.single.image!).readAsBytes(), png);
    // Delete is still possible.
    await sync.run(
      const Board([]),
      removing: (_, _, _) async => true,
      approve: allow,
    );
    expect(display.cards, isEmpty);
  });

  test('a damaged link file never blocks a sync or loses a version', () async {
    final linked = (await sync.run(local, approve: allow))!;
    final links = phone.dir.listSync().whereType<File>().singleWhere(
      (f) => f.path.contains('linked-'),
    );
    await links.writeAsBytes([0xff, 0xfe]);
    final edited = linked.withCards([
      private,
      Slide.parse({...linked.cards.last.toJson(), 'text': 'Phone words'}),
    ]);
    final result = (await sync.run(
      edited,
      removing: (_, _, _) async => fail('Nothing to remove'),
      approve: allow,
    ))!;
    expect(result.cards, hasLength(3));
    expect(result.cards.map((c) => c.text), contains('Phone words'));
    expect(display.cards.single.text, isEmpty);
  });

  test('cards removed on the TV can stay on the phone', () async {
    final linked = (await sync.run(local, approve: allow))!;
    display = const Board([]);
    final kept = (await sync.run(
      linked,
      removing: (side, count, of) async {
        expect((side, count, of), (SyncSide.phone, 1, 2));
        return false;
      },
      approve: allow,
    ))!;
    expect(kept.encode(), linked.encode());
    // They are ordinary phone cards now, so nothing asks again.
    await sync.run(
      kept,
      removing: (_, _, _) async => fail('Asked twice'),
      approve: allow,
    );
  });

  test('a closed code is reported at once, not as missing Wi-Fi', () async {
    final link = TvLink.parse(server.link, allowLoopbackForTest: true)!;
    await link.reach();
    await server.close();
    await expectLater(
      link.reach(),
      throwsA(isA<TvUnreachable>().having((e) => e.expired, 'expired', true)),
    );
  });

  test('the home network is preferred to a TV hotspot or VPN', () {
    InternetAddress ip(String s) => InternetAddress(s);
    expect(
      Receiver.pickAddress([
        ('p2p-wlan0-0', ip('192.168.49.1')),
        ('tun0', ip('10.8.0.2')),
        ('wlan0', ip('192.168.1.40')),
      ])!.address,
      '192.168.1.40',
    );
    expect(
      Receiver.pickAddress([
        ('tun0', ip('10.8.0.2')),
        ('bridge0', ip('172.16.0.4')),
      ])!.address,
      '172.16.0.4',
    );
    expect(Receiver.pickAddress([('wlan0', ip('8.8.8.8'))]), isNull);
  });
}
