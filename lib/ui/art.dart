import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../data/board.dart';
import '../data/store.dart';

const ink = Color(0xff113f39),
    paper = Color(0xfffaf8f2),
    citrus = Color(0xffffad66);
const sub = Color(0xff576e66);
const display = TextStyle(
  fontFamily: 'DM Serif',
  height: 1.04,
  letterSpacing: -.6,
);

extension ColorsForCard on Palette {
  (Color, Color, Color) get colors => switch (this) {
    Palette.pine => (ink, const Color(0xfffff6df), citrus),
    Palette.apricot => (
      const Color(0xffffc29d),
      const Color(0xff49241e),
      const Color(0xffab4527),
    ),
    Palette.cobalt => (
      const Color(0xff293987),
      const Color(0xfffaf4e0),
      const Color(0xffafc8ff),
    ),
    Palette.parchment => (
      const Color(0xffeee5c9),
      ink,
      const Color(0xffba542c),
    ),
    Palette.night => (
      const Color(0xff181e29),
      const Color(0xfff9f6e8),
      const Color(0xffc2dea0),
    ),
  };
}

ThemeData appTheme({bool dark = false}) {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: ink,
        brightness: dark ? Brightness.dark : Brightness.light,
      ).copyWith(
        primary: dark ? citrus : ink,
        onPrimary: dark ? ink : Colors.white,
        surface: dark ? const Color(0xff102321) : paper,
        onSurface: dark ? paper : ink,
      );
  return ThemeData(
    useMaterial3: true,
    fontFamily: 'DM Sans',
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      centerTitle: false,
      scrolledUnderElevation: 0,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(44, 50),
        textStyle: const TextStyle(
          fontFamily: 'DM Sans',
          fontWeight: FontWeight.w700,
          fontSize: 16,
        ),
      ),
    ),
    // From a sofa, the usual faint tint does not show what is selected.
    textButtonTheme: !dark
        ? null
        : TextButtonThemeData(
            style: ButtonStyle(
              side: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.focused)
                    ? const BorderSide(color: citrus, width: 2)
                    : null,
              ),
            ),
          ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(16)),
        borderSide: BorderSide.none,
      ),
    ),
  );
}

class Brand extends StatelessWidget {
  const Brand({super.key});
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const Icon(Icons.wb_twilight_rounded, size: 28, color: Color(0xffdf723a)),
      const SizedBox(width: 9),
      Text('Goals on Glass', style: display.copyWith(fontSize: 23)),
    ],
  );
}

class Artwork extends StatelessWidget {
  const Artwork(
    this.slide,
    this.store, {
    super.key,
    this.thumbnail = false,
    this.reveal = false,
  });
  final bool reveal;
  final Slide slide;
  final BoardStore store;
  final bool thumbnail;

  static ImageProvider photo(Slide item, BoardStore store) => item.isUpload
      ? FileImage(store.photo(item.image!))
      : AssetImage(pictures[item.image!]!, package: store.package)
            as ImageProvider;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final (bg, fg, accent) = slide.palette.colors;
      final image = slide.image;
      final w = box.maxWidth, h = box.maxHeight;
      final scale = math.min(w / 16, h / 9);
      final text = reveal && slide.answer.isNotEmpty
          ? slide.answer
          : slide.text;
      final hasPhoto = image != null;
      final photoFit = slide.fit ? BoxFit.contain : BoxFit.cover;
      return ColoredBox(
        color: hasPhoto ? Colors.black : bg,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (hasPhoto)
              Image(
                image: ResizeImage.resizeIfNeeded(
                  thumbnail ? 420 : null,
                  null,
                  photo(slide, store),
                ),
                fit: photoFit,
                errorBuilder: (_, _, _) => const Center(
                  child: Icon(Icons.broken_image_outlined, color: paper),
                ),
              ),
            if (hasPhoto && text.isNotEmpty)
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Color(0x11000000),
                      Color(0xd9000000),
                    ],
                    stops: [0, .33, 1],
                  ),
                ),
              ),
            if (!hasPhoto) CustomPaint(painter: _Horizon(accent)),
            if (text.isNotEmpty)
              Positioned.fill(
                left: w * .085,
                right: w * .085,
                top: h * (hasPhoto ? 0.15 : .24),
                bottom: h * (hasPhoto ? 0.115 : .16),
                child: Align(
                  alignment: hasPhoto ? Alignment.bottomLeft : Alignment.center,
                  child: _FittedText(
                    text,
                    lettering: slide.lettering,
                    color: hasPhoto ? Colors.white : fg,
                    center: !hasPhoto,
                    maximum: scale * (hasPhoto ? 0.92 : 1.12),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _FittedText extends StatelessWidget {
  const _FittedText(
    this.text, {
    required this.maximum,
    required this.color,
    required this.center,
    required this.lettering,
  });
  final String text;
  final Color color;
  final double maximum;
  final bool center;
  final Lettering lettering;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final align = center ? TextAlign.center : TextAlign.start;
      TextStyle style(double size) => display.copyWith(
        fontFamily: lettering == Lettering.classic ? 'DM Serif' : 'DM Sans',
        fontWeight: lettering == Lettering.bold
            ? FontWeight.w700
            : FontWeight.normal,
        fontStyle: lettering == Lettering.italic
            ? FontStyle.italic
            : FontStyle.normal,
        color: color,
        fontSize: size,
        height: 1.09,
        letterSpacing: -size * .018,
      );
      final painter = TextPainter(
        textDirection: Directionality.of(context),
        textAlign: align,
      );
      var low = 0.0, high = maximum;
      for (int i = 0; i < 10; i++) {
        final mid = (low + high) / 2;
        painter.text = TextSpan(text: text, style: style(mid));
        painter.layout(maxWidth: box.maxWidth);
        if (painter.height > box.maxHeight || painter.width > box.maxWidth) {
          high = mid;
        } else {
          low = mid;
        }
      }
      painter.dispose();
      return Text(
        text,
        textAlign: align,
        style: style(low),
        textScaler: TextScaler.noScaling,
      );
    },
  );
}

class _Horizon extends CustomPainter {
  _Horizon(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final brush = Paint()..color = color;
    canvas.drawArc(
      Rect.fromCircle(
        center: Offset(w * .5, h * .224),
        radius: math.min(w, h) * .079,
      ),
      math.pi,
      math.pi,
      true,
      brush,
    );
    brush
      ..style = PaintingStyle.stroke
      ..strokeWidth = h * .003;
    canvas.drawLine(
      Offset(w * .434, h * .238),
      Offset(w * .566, h * .238),
      brush,
    );
    for (int i = 0; i < 3; i++) {
      brush.color = color.withValues(alpha: .23);
      final y = h * (.89 + i * .032);
      canvas.drawPath(
        Path()
          ..moveTo(0, y)
          ..cubicTo(w * .3, y - h * .2, w * .65, y + h * .2, w, y - h * .04),
        brush,
      );
    }
  }

  @override
  bool shouldRepaint(_Horizon old) => old.color != color;
}
