import 'package:flutter/material.dart';
import '../data/board.dart';
import '../data/pairing.dart';
import '../data/store.dart';
import 'art.dart';
import 'editor.dart';

/// Local TV boards can be edited with just a D-pad and the on-screen keyboard.
class Manage extends StatefulWidget {
  const Manage(this.initial, this.store, {super.key, this.phonesChanged});
  final VoidCallback? phonesChanged;
  final Board initial;
  final BoardStore store;
  @override
  State<Manage> createState() => _ManageState();
}

class _ManageState extends State<Manage> {
  late Board board = widget.initial;
  bool saving = false;
  late final phones = PairedPhones(widget.store);
  List<PairedPhone> paired = [];

  @override
  void initState() {
    super.initState();
    _readPhones();
  }

  Future<void> _readPhones() async {
    try {
      final list = await phones.read();
      if (mounted) setState(() => paired = list);
    } catch (_) {
      // Local editing still works if the pairing file is unavailable.
    }
  }

  Future<void> _managePhones() async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => _Phones(phones, paired, widget.phonesChanged),
      ),
    );
    if (mounted) await _readPhones();
  }

  Future<void> save(Board updated) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await widget.store.save(updated);
      if (mounted) setState(() => board = updated);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save. Check free space.')),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> edit(int? index) async {
    final cards = [...board.cards];
    final next = await Navigator.push(
      context,
      MaterialPageRoute<Slide>(
        builder: (_) => CardEditor(
          index == null ? Slide(id: newId()) : cards[index],
          widget.store,
          isNew: index == null,
        ),
      ),
    );
    if (next == null || !mounted) return;
    if (index == null) {
      if (identical(board, Board.demo)) cards.clear();
      cards.add(next);
    } else {
      cards[index] = next;
    }
    await save(board.withCards(cards));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Manage TV board')),
    body: SafeArea(
      child: IgnorePointer(
        ignoring: saving,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(38, 12, 38, 32),
          children: [
            Wrap(
              spacing: 16,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  autofocus: true,
                  onPressed: board.cards.length == maxCards
                      ? null
                      : () => edit(null),
                  icon: const Icon(Icons.add),
                  label: const Text('New text card'),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final result = await showModalBottomSheet<Board>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => PlaySettings(board),
                    );
                    if (result != null && mounted) await save(result);
                  },
                  icon: const Icon(Icons.tune),
                  label: const Text('Playback'),
                ),
                if (paired.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: _managePhones,
                    icon: const Icon(Icons.phonelink),
                    label: const Text('Paired phones'),
                  ),
                if (board.cards.isNotEmpty)
                  TextButton(
                    onPressed: () async {
                      if (await confirm(
                            context,
                            'Clear TV board?',
                            'This removes all ${board.cards.length} cards saved on this TV. ${paired.isEmpty ? 'Copies already on your phone stay there. The next sync asks before removing those.' : 'Paired phones keep their cards, with Show on TV off.'}',
                            'Clear board',
                          ) &&
                          mounted) {
                        await save(board.withCards([]));
                      }
                    },
                    child: const Text('Clear board'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            for (final (i, slide) in board.cards.indexed)
              ListTile(
                leading: SizedBox(
                  width: 86,
                  height: 50,
                  child: Artwork(slide, widget.store, thumbnail: true),
                ),
                title: Text(
                  slide.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${slide.description} · ${slide.period.label}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => edit(i),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (i > 0)
                      IconButton(
                        tooltip: 'Move earlier',
                        icon: const Icon(Icons.arrow_upward),
                        onPressed: () {
                          final cards = [...board.cards];
                          cards.insert(i - 1, cards.removeAt(i));
                          save(board.withCards(cards));
                        },
                      ),
                    IconButton(
                      tooltip: 'Remove',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        if (await confirm(
                              context,
                              'Remove card?',
                              'Remove this card from the TV board?',
                              'Remove',
                            ) &&
                            mounted) {
                          await save(
                            board.withCards([...board.cards]..removeAt(i)),
                          );
                        }
                      },
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class _Phones extends StatefulWidget {
  const _Phones(this.phones, this.initial, this.changed);
  final VoidCallback? changed;
  final PairedPhones phones;
  final List<PairedPhone> initial;
  @override
  State<_Phones> createState() => _PhonesState();
}

class _PhonesState extends State<_Phones> {
  late List<PairedPhone> list = widget.initial;
  String _date(String added) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final day = DateTime.parse(added);
    return '${day.day} ${months[day.month - 1]} ${day.year}';
  }

  Future<void> _remove(PairedPhone phone) async {
    if (!await confirm(
      context,
      'Remove ${phone.name}?',
      'It can no longer see or change this TV. Cards stay on both.',
      'Remove',
    )) {
      return;
    }
    try {
      await widget.phones.remove(phone.id);
      widget.changed?.call();
      final next = await widget.phones.read();
      if (!mounted) return;
      if (next.isEmpty) {
        Navigator.pop(context);
      } else {
        setState(() => list = next);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save. Check free space.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Paired phones')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(38, 12, 38, 32),
        children: [
          for (final phone in list)
            ListTile(
              key: ValueKey(phone.id),
              title: Text(phone.name),
              subtitle: Text('Paired ${_date(phone.added)}'),
              trailing: TextButton(
                autofocus: phone == list.first,
                onPressed: () => _remove(phone),
                child: const Text('Remove'),
              ),
            ),
        ],
      ),
    ),
  );
}
