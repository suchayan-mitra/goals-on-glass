import 'dart:convert';
import 'dart:math';

const maxCards = 150;

// Readers count UTF-16 units. One emoji can use a dozen of them, so these are
// not the same as the character counts shown under a text field.
const maxTextUnits = 600, maxCategoryUnits = 64;
const intervals = [3, 4, 5, 10, 15, 30, 60, 120, 300, 600, 1800];
const pictures = {
  'mountain': 'assets/Morning.jpg',
  'earth': 'assets/Earthrise.jpg',
};
final hashPattern = RegExp(r'^[0-9a-f]{64}$');

enum Lettering { classic, bold, italic }

enum Palette { pine, apricot, cobalt, parchment, night }

enum Period {
  anytime('Any time'),
  morning('Morning · 5am–noon'),
  afternoon('Afternoon · noon–5pm'),
  evening('Evening · 5pm–5am');

  const Period(this.label);
  final String label;
  bool includes(int hour) => switch (this) {
    anytime => true,
    morning => hour >= 5 && hour < 12,
    afternoon => hour >= 12 && hour < 17,
    evening => hour >= 17 || hour < 5,
  };
}

String newId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

String dayKey(DateTime time) => time.toIso8601String().split('T').first;

class Slide {
  const Slide({
    required this.id,
    this.text = '',
    this.image,
    this.palette = Palette.pine,
    this.period = Period.anytime,
    this.until,
    this.fit = false,
    this.seconds,
    this.category = '',
    this.answer = '',
    this.completed,
    this.lettering = Lettering.classic,
  });
  final String id;
  final String text;
  final String? image;
  final Palette palette;
  final Period period;
  final String? until;
  final bool fit;
  final int? seconds;
  final String category, answer;
  // null is an ordinary card. false and true are open and completed actions.
  final bool? completed;
  final Lettering lettering;
  String get description => [
    if (completed != null) completed! ? 'Done' : 'Action',
    if (category.isNotEmpty) category,
    if (answer.isNotEmpty)
      'Flashcard'
    else if (image != null)
      'Photo'
    else
      'Text',
    if (seconds != null) '${seconds}s',
  ].join(' · ');

  bool visible(DateTime now) =>
      completed != true &&
      period.includes(now.hour) &&
      (until == null || dayKey(now).compareTo(until!) <= 0);
  bool get isUpload => image != null && !pictures.containsKey(image);
  String get label => text.isNotEmpty ? text : 'Photograph';

  Slide withImage(String? key) => Slide.parse({...toJson(), 'image': key});

  Map<String, dynamic> toJson() => {
    'id': id,
    'text': text,
    'image': image,
    'palette': palette.name,
    'period': period.name,
    'until': until,
    'fit': fit,
    if (seconds != null) 'seconds': seconds,
    if (category.isNotEmpty) 'category': category,
    if (answer.isNotEmpty) 'answer': answer,
    if (completed != null) 'completed': completed,
    if (lettering != Lettering.classic) 'lettering': lettering.name,
  };

  factory Slide.parse(Map<String, dynamic> item) {
    final slide = Slide(
      id: item['id'] as String,
      text: item['text'] as String,
      image: item['image'] as String?,
      palette: Palette.values.byName(item['palette']),
      period: Period.values.byName(item['period']),
      until: item['until'] as String?,
      fit: item['fit'] as bool,
      seconds: item['seconds'] as int?,
      category: (item['category'] as String? ?? '').trim(),
      answer: (item['answer'] as String? ?? '').trim(),
      completed: item['completed'] as bool?,
      lettering: Lettering.values.byName(
        item['lettering'] as String? ?? 'classic',
      ),
    );
    final until = slide.until;
    if (!RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(slide.id) ||
        slide.text.length > maxTextUnits ||
        slide.category.length > maxCategoryUnits ||
        slide.answer.length > maxTextUnits ||
        (slide.seconds != null && !intervals.contains(slide.seconds)) ||
        (slide.text.trim().isEmpty && slide.image == null) ||
        (slide.isUpload && !hashPattern.hasMatch(slide.image!)) ||
        (until != null && dayKey(DateTime.parse(until)) != until)) {
      throw const FormatException('Invalid card');
    }
    return slide;
  }
}

class Board {
  const Board(
    this.cards, {
    this.seconds = 30,
    this.shuffle = false,
    this.fade = true,
    this.category = '',
  });
  final List<Slide> cards;
  final int seconds;
  final bool shuffle;
  final bool fade;
  final String category;
  Set<String> get categories => {
    for (final c in cards)
      if (c.category.isNotEmpty) c.category,
  };
  static const demo = Board([
    Slide(id: 'peaks', image: 'mountain', text: 'Climb one peak at a time.'),
    Slide(id: 'create', text: 'Make something before checking messages.'),
    Slide(id: 'earthrise', image: 'earth', fit: true),
    Slide(
      id: 'begin',
      text: 'What would make today count?',
      palette: Palette.apricot,
    ),
  ]);

  /// True while these are the untouched samples, whatever the playback settings.
  bool get isSample {
    if (identical(cards, demo.cards)) return true;
    if (cards.length != demo.cards.length) return false;
    return demo.withPlayback(this).encode() == encode();
  }

  /// The user's own board. Their first card takes the place of the samples.
  Board get own => isSample ? withCards(const []) : this;

  Board withCards(List<Slide> list) => Board(
    List.unmodifiable(list),
    seconds: seconds,
    shuffle: shuffle,
    fade: fade,
    category: list.any((card) => card.category == category) ? category : '',
  );
  Board withPlayback(Board settings) => Board(
    cards,
    seconds: settings.seconds,
    shuffle: settings.shuffle,
    fade: settings.fade,
    category: settings.category,
  );

  /// Apply a display's own settings to a newer board. Its chosen category may
  /// be gone. Play every card then, rather than nothing.
  Board withSavedPlayback(Board settings) =>
      withPlayback(settings).withCards(cards);
  Set<String> get uploads => {
    for (final c in cards)
      if (c.isUpload) c.image!,
  };
  List<Slide> active(DateTime time) => cards
      .where(
        (s) => s.visible(time) && (category.isEmpty || category == s.category),
      )
      .toList();
  String encode() => jsonEncode({
    'version': 1,
    'seconds': seconds,
    'shuffle': shuffle,
    'fade': fade,
    if (category.isNotEmpty) 'category': category,
    'cards': [for (final c in cards) c.toJson()],
  });

  static Board decode(String json) {
    try {
      final obj = jsonDecode(json) as Map<String, dynamic>;
      final items = obj['cards'] as List;
      final category = obj['category'] as String? ?? '';
      if (obj['version'] != 1 ||
          category.length > maxCategoryUnits ||
          !intervals.contains(obj['seconds']) ||
          items.length > maxCards) {
        throw const FormatException('Unsupported board');
      }
      final cards = items.map((item) => Slide.parse(item)).toList();
      if (cards.map((c) => c.id).toSet().length != cards.length) {
        throw const FormatException('Duplicate card');
      }
      return Board(
        List.unmodifiable(cards),
        seconds: obj['seconds'],
        shuffle: obj['shuffle'],
        fade: obj['fade'],
        category: category,
      );
    } catch (_) {
      throw const FormatException('Invalid or unsupported board.');
    }
  }
}
