import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import '../data/board.dart';
import '../data/store.dart';
import 'art.dart';

/// Re-encode a single frame to avoid carrying location metadata to Drive.
Future<String> importPhoto(XFile picked, BoardStore store) async {
  return normalizePhoto(
    await ui.ImmutableBuffer.fromFilePath(picked.path),
    store,
  );
}

Future<String> normalizePhoto(
  ui.ImmutableBuffer buffer,
  BoardStore store,
) async {
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      final scale = math.min(
        1.0,
        1920 / math.max(descriptor.width, descriptor.height),
      );
      final codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).round()),
        targetHeight: math.max(1, (descriptor.height * scale).round()),
      );
      try {
        final frame = await codec.getNextFrame();
        try {
          final data = await frame.image.toByteData(
            format: ui.ImageByteFormat.png,
          );
          if (data == null) {
            throw const FormatException('Failed to encode image.');
          }
          return await store.addPhoto(data.buffer.asUint8List());
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

Future<bool> confirm(
  BuildContext context,
  String heading,
  String details,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(heading),
        content: Text(details),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// Stop at the size a board file accepts. Complex emoji use many units each,
/// so a field can be within its character count and still be too large.
class UnitLimit extends TextInputFormatter {
  const UnitLimit(this.max);
  final int max;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.length <= max) return newValue;
    final kept = StringBuffer();
    for (final character in newValue.text.characters) {
      if (kept.length + character.length > max) break;
      kept.write(character);
    }
    final text = kept.toString();
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(
        offset: math.min(
          text.length,
          math.max(0, newValue.selection.extentOffset),
        ),
      ),
    );
  }
}

/// A TV remote has no Tab key, and a text field keeps the arrow keys for its
/// cursor. At the start of the text Up leaves the field, at its end Down does.
class RemoteField extends StatelessWidget {
  const RemoteField({super.key, required this.controller, required this.child});
  final TextEditingController controller;
  final Widget child;

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final up = event.logicalKey == LogicalKeyboardKey.arrowUp;
    if (!up && event.logicalKey != LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.ignored;
    }
    final cursor = controller.selection;
    final edge = up ? 0 : controller.text.length;
    if (cursor.isValid && (!cursor.isCollapsed || cursor.baseOffset != edge)) {
      return KeyEventResult.ignored;
    }
    final focus = FocusManager.instance.primaryFocus;
    final moved = up
        ? focus?.previousFocus() ?? false
        : focus?.nextFocus() ?? false;
    return moved ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: _key,
    child: child,
  );
}

String durationLabel(int s) => s < 60 ? '$s seconds' : '${s ~/ 60} min';

class CardEditor extends StatefulWidget {
  const CardEditor(
    this.draft,
    this.store, {
    super.key,
    this.isNew = false,
    this.onTv,
  });
  final ValueNotifier<bool>? onTv;
  final Slide draft;
  final BoardStore store;
  final bool isNew;
  @override
  State<CardEditor> createState() => _CardEditorState();
}

class _CardEditorState extends State<CardEditor> {
  late final text = TextEditingController(text: widget.draft.text);
  late final answer = TextEditingController(text: widget.draft.answer);
  late final category = TextEditingController(text: widget.draft.category);
  late bool? completed = widget.draft.completed;
  late var lettering = widget.draft.lettering;
  bool reveal = false;
  late var tone = widget.draft.palette;
  late var period = widget.draft.period;
  late var until = widget.draft.until;
  late var fit = widget.draft.fit;
  late int seconds = widget.draft.seconds ?? 0;
  bool get photo => widget.draft.image != null;
  Slide get slide => Slide(
    id: widget.draft.id,
    image: widget.draft.image,
    text: text.text.trim(),
    period: period,
    category: category.text.trim(),
    answer: answer.text.trim(),
    lettering: lettering,
    completed: completed,
    until: until,
    palette: tone,
    fit: fit,
    seconds: seconds == 0 ? null : seconds,
  );

  @override
  void dispose() {
    text.dispose();
    answer.dispose();
    category.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(photo ? 'Photo' : 'Text card'),
      actions: [
        TextButton(
          onPressed: photo || text.text.trim().isNotEmpty
              ? () => Navigator.pop(context, slide)
              : null,
          child: Text(
            widget.isNew ? 'Add' : 'Save',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
        ),
        const SizedBox(width: 8),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Artwork(slide, widget.store, reveal: reveal),
                ),
              ),
              if (widget.onTv case final onTv?)
                ValueListenableBuilder(
                  valueListenable: onTv,
                  builder: (_, shown, _) => SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Show on TV'),
                    subtitle: const Text('Off keeps this card off your TV.'),
                    value: shown,
                    onChanged: (value) => onTv.value = value,
                  ),
                ),
              const SizedBox(height: 18),
              RemoteField(
                controller: text,
                child: TextField(
                  controller: text,
                  onChanged: (_) => setState(() => reveal = false),
                  autofocus: widget.isNew && !photo,
                  minLines: 2,
                  maxLines: 5,
                  maxLength: 240,
                  inputFormatters: const [UnitLimit(maxTextUnits)],
                  decoration: InputDecoration(
                    labelText: photo ? 'Caption (optional)' : 'Your words',
                    hintText: 'A goal, a reminder, a question…',
                  ),
                ),
              ),
              DropdownButtonFormField<int>(
                isExpanded: true,
                initialValue: seconds,
                decoration: const InputDecoration(labelText: 'Show for'),
                items: [
                  const DropdownMenuItem(
                    value: 0,
                    child: Text('Board default'),
                  ),
                  for (final s in intervals)
                    DropdownMenuItem(value: s, child: Text(durationLabel(s))),
                ],
                onChanged: (s) => setState(() => seconds = s!),
              ),
              const SizedBox(height: 14),
              if (!photo)
                Wrap(
                  spacing: 10,
                  children: [
                    for (final p in Palette.values)
                      IconButton.filled(
                        key: ValueKey(p),
                        tooltip: p.name,
                        style: IconButton.styleFrom(
                          minimumSize: const Size(45, 45),
                          backgroundColor: p.colors.$1,
                          foregroundColor: p.colors.$2,
                        ),
                        onPressed: () => setState(() => tone = p),
                        icon: Icon(
                          tone == p ? Icons.check : Icons.circle_outlined,
                        ),
                      ),
                  ],
                )
              else
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Show entire photo'),
                  subtitle: const Text('Turn off to fill the screen'),
                  value: fit,
                  onChanged: (v) => setState(() => fit = v),
                ),
              const SizedBox(height: 16),
              RemoteField(
                controller: answer,
                child: TextField(
                  controller: answer,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: 240,
                  inputFormatters: const [UnitLimit(maxTextUnits)],
                  onChanged: (value) =>
                      setState(() => reveal = value.trim().isNotEmpty),
                  decoration: InputDecoration(
                    labelText: 'Flashcard answer (optional)',
                    helperText: 'Appears halfway through the card.',
                    helperMaxLines: 2,
                    suffixIcon: answer.text.trim().isEmpty
                        ? null
                        : IconButton(
                            tooltip: reveal ? 'Show front' : 'Show answer',
                            onPressed: () => setState(() => reveal = !reveal),
                            icon: const Icon(Icons.flip_rounded),
                          ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              RemoteField(
                controller: category,
                child: TextField(
                  controller: category,
                  maxLength: 32,
                  inputFormatters: const [UnitLimit(maxCategoryUnits)],
                  decoration: const InputDecoration(
                    labelText: 'Category (optional)',
                    hintText: 'Actions, Learning, Travel…',
                  ),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<Lettering>(
                isExpanded: true,
                initialValue: lettering,
                decoration: const InputDecoration(labelText: 'Text style'),
                items: [
                  for (final style in Lettering.values)
                    DropdownMenuItem(
                      value: style,
                      child: Text(switch (style) {
                        Lettering.classic => 'Classic',
                        Lettering.bold => 'Bold',
                        Lettering.italic => 'Italic',
                      }),
                    ),
                ],
                onChanged: (value) => setState(() => lettering = value!),
              ),
              const SizedBox(height: 16),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Action item'),
                subtitle: const Text('Completed actions leave the slideshow.'),
                value: completed != null,
                onChanged: (on) =>
                    setState(() => completed = on ? false : null),
              ),
              if (completed != null)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Completed'),
                  value: completed,
                  onChanged: (value) => setState(() => completed = value),
                ),
              const SizedBox(height: 12),
              DropdownButtonFormField<Period>(
                isExpanded: true,
                initialValue: period,
                decoration: const InputDecoration(labelText: 'Show during'),
                items: [
                  for (final p in Period.values)
                    DropdownMenuItem(
                      value: p,
                      child: Text(p.label, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (p) => setState(() => period = p!),
              ),
              const SizedBox(height: 10),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event_outlined),
                title: Text(
                  until == null ? 'No end date' : 'Show through $until',
                ),
                trailing: until == null
                    ? const Icon(Icons.chevron_right)
                    : IconButton(
                        icon: const Icon(Icons.close),
                        tooltip: 'Remove end date',
                        onPressed: () => setState(() => until = null),
                      ),
                onTap: () async {
                  final now = DateUtils.dateOnly(DateTime.now());
                  final chosen = await showDatePicker(
                    context: context,
                    firstDate: now,
                    lastDate: DateTime(now.year + 25),
                  );
                  if (chosen != null && mounted) {
                    setState(() => until = dayKey(chosen));
                  }
                },
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class PlaySettings extends StatefulWidget {
  const PlaySettings(this.board, {super.key, this.followPhone});
  final Board board;
  final VoidCallback? followPhone;
  @override
  State<PlaySettings> createState() => _PlaySettingsState();
}

class _PlaySettingsState extends State<PlaySettings> {
  late var seconds = widget.board.seconds;
  late var shuffle = widget.board.shuffle;
  late var category = widget.board.category;
  late var fade = widget.board.fade;
  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Playback', style: display.copyWith(fontSize: 32)),
          const SizedBox(height: 20),
          DropdownButtonFormField<int>(
            isExpanded: true,
            initialValue: seconds,
            autofocus: true, // Where the TV remote starts.
            decoration: const InputDecoration(labelText: 'Time per card'),
            items: [
              for (final s in intervals)
                DropdownMenuItem(value: s, child: Text(durationLabel(s))),
            ],
            onChanged: (s) => setState(() => seconds = s!),
          ),
          if (widget.board.categories.isNotEmpty || category.isNotEmpty) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: category,
              decoration: const InputDecoration(labelText: 'Play category'),
              items: [
                const DropdownMenuItem(value: '', child: Text('All cards')),
                for (final name in {
                  ...widget.board.categories,
                  if (category.isNotEmpty) category,
                })
                  DropdownMenuItem(
                    value: name,
                    child: Text(name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (value) => setState(() => category = value!),
            ),
          ],
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Shuffle cards'),
            value: shuffle,
            onChanged: (v) => setState(() => shuffle = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Fade between cards'),
            value: fade,
            onChanged: (v) => setState(() => fade = v),
          ),
          Text(
            widget.followPhone == null
                ? 'A card’s own time takes priority over the board default.'
                : 'Save to use these defaults on this TV only. Individual card times still apply.',
          ),
          if (widget.followPhone != null)
            TextButton(
              onPressed: widget.followPhone,
              child: const Text('Use phone settings'),
            ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => Navigator.pop(
                context,
                Board(
                  widget.board.cards,
                  seconds: seconds,
                  shuffle: shuffle,
                  category: category,
                  fade: fade,
                ),
              ),
              child: const Text('Save settings'),
            ),
          ),
        ],
      ),
    ),
  );
}
