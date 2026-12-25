// Goals on Glass was created by Suchayan Mitra.
// SPDX-License-Identifier: Apache-2.0

/// Composes the music that ships with the TV app. Every note and sound here is
/// worked out by this file: no samples, recordings or other people's music.
///
///   dart run tool/make_music.dart FOLDER
///
/// It writes one WAV file per track. `tool/make_music.sh` also turns them into
/// the small files in `android/app/src/main/res/raw`.
library;

import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

const rate = 44100;

double hz(num note) => 440 * pow(2, (note - 69) / 12).toDouble();

/// A stereo recording, with a second pair of channels that feeds the reverb.
class Tape {
  Tape(double seconds)
    : left = Float64List((seconds * rate).round()),
      right = Float64List((seconds * rate).round()),
      roomLeft = Float64List((seconds * rate).round()),
      roomRight = Float64List((seconds * rate).round());
  final Float64List left, right, roomLeft, roomRight;
  int get length => left.length;

  void add(int at, double value, double pan, double room) {
    if (at < 0 || at >= length) return;
    final l = value * cos((pan + 1) * pi / 4),
        r = value * sin((pan + 1) * pi / 4);
    left[at] += l;
    right[at] += r;
    roomLeft[at] += l * room;
    roomRight[at] += r * room;
  }
}

/// A felt piano: stretched partials that fade faster the higher they are.
void piano(
  Tape tape,
  double at,
  num note,
  double loud, {
  double pan = 0,
  double room = .5,
  double hold = 5,
}) {
  final f = hz(note), start = (at * rate).round();
  final ring = 3.4 * pow(2, (60 - note) / 22).toDouble();
  final frames = (min(hold + 1.2, ring * 3) * rate).round();
  for (var n = 1; n <= 9; n++) {
    final partial = f * n * sqrt(1 + .00035 * n * n);
    if (partial > 9000) break;
    final level =
        loud * pow(n, -1.75) * exp(-partial / 3800) * (n == 2 ? .8 : 1);
    final fade = 1 / (rate * ring / (1 + .55 * (n - 1)));
    // Two strings a hair apart give the note its slow shimmer.
    for (final (cents, share, side) in const [
      (-1.1, .55, -.18),
      (1.3, .45, .18),
    ]) {
      final step = 2 * pi * partial * pow(2, cents / 1200) / rate;
      var phase = n * .7;
      for (var i = 0; i < frames; i++) {
        final t = i / rate;
        final attack = t < .012 ? sin(t / .012 * pi / 2) : 1.0;
        final release = t > hold ? exp(-(t - hold) * 5) : 1.0;
        tape.add(
          start + i,
          sin(phase) * level * share * attack * release * exp(-i * fade),
          (pan + side).clamp(-1, 1),
          room,
        );
        phase += step;
      }
    }
  }
}

/// An electric piano: a sine that a second sine brightens as it is struck.
void keys(
  Tape tape,
  double at,
  num note,
  double loud, {
  double pan = 0,
  double room = .35,
  double hold = 3,
}) {
  final f = hz(note), start = (at * rate).round();
  final frames = ((hold + .9) * rate).round();
  final step = 2 * pi * f / rate;
  for (var i = 0; i < frames; i++) {
    final t = i / rate;
    final attack = t < .008 ? t / .008 : 1.0;
    final body = exp(-t / 2.6), release = t > hold ? exp(-(t - hold) * 6) : 1.0;
    final tine = .16 * exp(-t / .12) * sin(step * 7 * i);
    final tone = sin(step * i + .85 * exp(-t / .9) * sin(step * i));
    final sway = 1 + .1 * sin(2 * pi * 3.6 * (at + t));
    tape.add(
      start + i,
      (tone + tine) * loud * attack * body * release * sway,
      (pan + .22 * sin(2 * pi * .9 * (at + t))).clamp(-1, 1),
      room,
    );
  }
}

/// Slow strings: a few soft harmonics that drift against each other.
void pad(
  Tape tape,
  double at,
  num note,
  double loud,
  double length, {
  double rise = 3,
  double fall = 4,
  double room = .8,
}) {
  final f = hz(note), start = (at * rate).round();
  final frames = ((length + fall) * rate).round();
  for (final (side, cents) in const [(-.75, -4.0), (0.0, .5), (.75, 4.5)]) {
    for (var h = 1; h <= 6; h++) {
      final partial = f * h * pow(2, cents / 1200);
      if (partial > 5000) break;
      final level = loud / 3 * pow(h, -1.9) * exp(-partial / 1900);
      final step = 2 * pi * partial / rate;
      final drift = .07 + .031 * h + .013 * side;
      var phase = h * 1.3 + side * 2;
      for (var i = 0; i < frames; i++) {
        final t = i / rate;
        final up = t < rise ? .5 - .5 * cos(pi * t / rise) : 1.0;
        final down = t > length ? .5 + .5 * cos(pi * (t - length) / fall) : 1.0;
        final breath = 1 + .22 * sin(2 * pi * drift * (at + t) + h);
        tape.add(
          start + i,
          sin(phase) * level * up * down * breath,
          side,
          room,
        );
        phase += step;
      }
    }
  }
}

/// A small glass bell.
void bell(Tape tape, double at, num note, double loud, {double pan = 0}) {
  final f = hz(note), start = (at * rate).round();
  final frames = (5 * rate);
  for (final (ratio, level, ring) in const [
    (1.0, 1.0, 1.7),
    (2.0, .32, 1.1),
    (2.997, .16, .7),
    (5.41, .05, .3),
  ]) {
    final step = 2 * pi * f * ratio / rate;
    for (var i = 0; i < frames; i++) {
      final t = i / rate;
      final attack = t < .006 ? t / .006 : 1.0;
      tape.add(
        start + i,
        sin(step * i) * loud * level * attack * exp(-t / ring),
        pan,
        1.1,
      );
    }
  }
}

void bass(Tape tape, double at, num note, double loud, double length) {
  final step = 2 * pi * hz(note) / rate, start = (at * rate).round();
  final frames = ((length + .5) * rate).round();
  for (var i = 0; i < frames; i++) {
    final t = i / rate;
    final attack = t < .05 ? t / .05 : 1.0;
    final release = t > length ? max(0, 1 - (t - length) / .5) : 1.0;
    tape.add(
      start + i,
      (sin(step * i) + .22 * sin(2 * step * i)) *
          loud *
          attack *
          release *
          exp(-t / 5),
      0,
      .1,
    );
  }
}

/// Waves on a shore: filtered noise that swells every ten seconds or so.
void sea(Tape tape, double loud, Random random) {
  for (final side in const [-.8, .8]) {
    var low = 0.0, lower = 0.0;
    for (var i = 0; i < tape.length; i++) {
      final t = i / rate;
      final swell = pow(
        .5 +
            .5 *
                sin(
                  2 * pi * (t / 12.1 + .4 * sin(2 * pi * t / 47)) + side * .5,
                ),
        2.2,
      );
      final slow = .5 + .5 * sin(2 * pi * t / 37 + 1);
      low += (random.nextDouble() * 2 - 1 - low) * (.03 + .06 * swell);
      lower += (low - lower) * .004;
      tape.add(
        i,
        (low - lower) * loud * (.16 + .84 * swell) * (.6 + .4 * slow),
        side,
        .15,
      );
    }
  }
}

/// A classic room: eight echoes that feed back, smoothed by four more.
Float64List reverb(Float64List dry, int spread, {double tail = .86}) {
  final out = Float64List(dry.length);
  for (final size in const [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617]) {
    final line = Float64List(size + spread);
    var at = 0, soft = 0.0;
    for (var i = 0; i < dry.length; i++) {
      final heard = line[at];
      out[i] += heard;
      soft = heard * .62 + soft * .38;
      line[at] = dry[i] * .03 + soft * tail;
      at = at + 1 == line.length ? 0 : at + 1;
    }
  }
  for (final size in const [556, 441, 341, 225]) {
    final line = Float64List(size + spread);
    var at = 0;
    for (var i = 0; i < out.length; i++) {
      final heard = line[at];
      line[at] = out[i] + heard * .5;
      out[i] = heard - out[i];
      at = at + 1 == line.length ? 0 : at + 1;
    }
  }
  return out;
}

/// Mix, take out the rumble, fade both ends to silence so that a loop has no
/// seam, and set the level.
Uint8List finish(
  Tape tape, {
  double wet = 1,
  double tail = .86,
  double rise = .05,
}) {
  final l = reverb(tape.roomLeft, 0, tail: tail);
  final r = reverb(tape.roomRight, 23, tail: tail);
  var peak = 0.0;
  for (final (dry, room) in [(tape.left, l), (tape.right, r)]) {
    var slow = 0.0;
    for (var i = 0; i < dry.length; i++) {
      final mixed = dry[i] + room[i] * wet;
      slow += (mixed - slow) * .0035;
      final fromEnd = (dry.length - 1 - i) / rate;
      final edge =
          min(1.0, i / rate / rise) * (fromEnd < 4 ? pow(fromEnd / 4, 1.5) : 1);
      dry[i] = (mixed - slow) * edge;
      peak = max(peak, dry[i].abs());
    }
  }
  final scale = .7 / peak * 32767;
  final data = ByteData(44 + tape.length * 4);
  void text(int at, String s) {
    for (var i = 0; i < 4; i++) {
      data.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  data.setUint32(4, 36 + tape.length * 4, Endian.little);
  text(8, 'WAVE');
  text(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 2, Endian.little);
  data.setUint32(24, rate, Endian.little);
  data.setUint32(28, rate * 4, Endian.little);
  data.setUint16(32, 4, Endian.little);
  data.setUint16(34, 16, Endian.little);
  text(36, 'data');
  data.setUint32(40, tape.length * 4, Endian.little);
  for (var i = 0; i < tape.length; i++) {
    data.setInt16(44 + i * 4, (tape.left[i] * scale).round(), Endian.little);
    data.setInt16(46 + i * 4, (tape.right[i] * scale).round(), Endian.little);
  }
  return data.buffer.asUint8List();
}

/// Piano in D major. Broken chords, with a melody that arrives and leaves.
Uint8List firstLight() {
  final random = Random(7);
  const beat = 60 / 63, bar = beat * 4;
  // Bass note, then the chord that the right hand walks through.
  const d = (38, [57, 62, 64, 66, 69]), b = (35, [54, 57, 62, 66, 69]);
  const g = (43, [59, 62, 66, 69, 74]), a = (45, [57, 62, 64, 69, 71]);
  const f = (42, [57, 61, 64, 69, 73]), e = (40, [55, 59, 62, 66, 71]);
  const song = [
    d,
    b,
    g,
    a,
    d,
    f,
    g,
    a,
    b,
    g,
    d,
    a,
    e,
    g,
    d,
    a,
    d,
    b,
    g,
    a,
    g,
    a,
    d,
    d,
  ];
  const tune = {
    4: [(0.0, 78), (1.5, 76), (2.0, 74)],
    5: [(0.0, 73), (2.0, 76)],
    6: [(0.0, 74), (1.5, 71), (2.0, 69)],
    7: [(0.0, 69), (2.5, 71)],
    8: [(0.0, 78), (1.5, 81), (2.0, 78)],
    9: [(0.0, 74), (2.0, 78)],
    10: [(0.0, 76), (1.5, 74), (2.0, 73)],
    11: [(0.0, 71), (2.0, 69)],
    12: [(0.0, 71), (2.0, 74)],
    13: [(0.0, 78), (1.5, 76), (2.0, 74)],
    14: [(0.0, 73), (2.0, 69)],
    15: [(0.0, 71), (2.0, 76)],
    20: [(0.0, 74), (2.0, 71)],
    21: [(0.0, 71), (2.0, 73)],
    22: [(0.0, 74)],
  };
  final tape = Tape(song.length * bar + 8);
  for (final (i, (low, chord)) in song.indexed) {
    final at = .4 + i * bar;
    final last = i == song.length - 1;
    final swell = .72 + .28 * sin(pi * i / (song.length - 1));
    if (last) continue; // The final chord rings on alone.
    piano(tape, at, low, .3 * swell, pan: -.25, hold: bar * 1.1);
    piano(tape, at + beat * .02, low + 12, .14 * swell, pan: -.2, hold: bar);
    final walk = i == song.length - 2
        ? const [0, 1, 2, 3, 4]
        : const [0, 2, 1, 3, 2, 4, 3, 1];
    for (final (n, step) in walk.indexed) {
      final late = random.nextDouble() * .014;
      piano(
        tape,
        at + n * beat / 2 + late + (i == song.length - 2 ? n * .06 : 0),
        chord[step],
        (n.isEven ? .17 : .125) * swell * (.92 + .16 * random.nextDouble()),
        pan: -.1 + .1 * step,
        hold: beat * 2.4,
      );
    }
    for (final (offset, note) in tune[i] ?? const <(double, int)>[]) {
      piano(
        tape,
        at + offset * beat + .006,
        note,
        .25 * swell,
        pan: .2,
        hold: beat * 3,
        room: .75,
      );
    }
    if (i >= 4) {
      for (final note in [chord[0], chord[2], chord[3]]) {
        pad(tape, at, note, .05 * swell, bar, rise: 1.6, fall: 2.2);
      }
    }
  }
  return finish(tape, wet: 1.1);
}

/// Long chords in F, bells and a quiet shore.
Uint8List stillWater() {
  final random = Random(21);
  const chords = [
    [41, 53, 60, 64, 67, 69], // Fmaj9
    [38, 53, 57, 60, 64, 69], // Dm9
    [46, 53, 58, 62, 65, 69], // Bbmaj7
    [36, 53, 55, 62, 65, 67], // C9sus
    [41, 53, 57, 60, 67, 72],
    [45, 52, 55, 60, 64, 67], // Am7
    [46, 50, 58, 60, 65, 69], // Bbadd9
    [36, 53, 55, 60, 62, 67],
    [38, 53, 57, 60, 64, 69],
    [46, 53, 57, 62, 65, 69],
    [41, 53, 60, 64, 67, 69],
    [41, 53, 57, 60, 67, 69],
  ];
  const each = 12.0;
  final tape = Tape(chords.length * each + 9);
  sea(tape, .5, random);
  const scale = [72, 74, 77, 79, 81, 84, 86, 89];
  var step = 3;
  for (final (i, chord) in chords.indexed) {
    final at = .3 + i * each;
    for (final (n, note) in chord.indexed) {
      pad(
        tape,
        at + n * .35,
        note,
        n == 0 ? .3 : .17,
        each - 1,
        rise: 4.5,
        fall: 5,
      );
    }
    // A bell only where it sits in the chord, or a fifth or octave from it.
    final fits = [
      for (final s in scale)
        if (chord.any((c) => const {0, 5, 7}.contains((s - c).abs() % 12))) s,
    ];
    var when = at + 2 + random.nextDouble() * 1.5;
    while (when < at + each - 1 && i < chords.length - 1) {
      step = (step + random.nextInt(5) - 2).clamp(0, fits.length - 1);
      bell(
        tape,
        when,
        fits[step],
        .035 + .03 * random.nextDouble(),
        pan: random.nextDouble() * 1.2 - .6,
      );
      when += const [1.5, 2.25, 3.0, 4.5][random.nextInt(4)];
    }
  }
  return finish(tape, wet: 1.25, tail: .9, rise: 3);
}

/// Electric piano in E flat, slow enough to talk over.
Uint8List eveningGlow() {
  final random = Random(5);
  const beat = 60 / 68, bar = beat * 4;
  const ab = (44, [60, 63, 67, 70]), gm = (43, [58, 62, 65, 70]);
  const fm = (41, [56, 60, 63, 67]), bb = (46, [56, 60, 63, 65]);
  const eb = (39, [58, 62, 65, 67]), cm = (36, [58, 62, 63, 67]);
  const song = [
    eb, cm, ab, bb, eb, gm, ab, bb, //
    ab, gm, fm, bb, ab, gm, fm, bb,
    eb, cm, ab, bb, fm, bb, eb, eb,
  ];
  const lead = {
    8: [(1.0, 75), (2.5, 74), (3.0, 70)],
    9: [(1.0, 74), (2.0, 70)],
    10: [(1.0, 72), (2.5, 70), (3.0, 67)],
    11: [(1.0, 70), (2.0, 65)],
    12: [(1.0, 75), (2.5, 77), (3.0, 79)],
    13: [(1.0, 77), (2.0, 74)],
    14: [(1.0, 75), (2.5, 72), (3.0, 70)],
    15: [(1.0, 72), (2.0, 70)],
    18: [(1.0, 75), (2.5, 74)],
    19: [(0.0, 72), (2.0, 70)],
    20: [(1.0, 72), (2.5, 75)],
    21: [(0.0, 74), (2.0, 72)],
    22: [(0.0, 70)],
  };
  final tape = Tape(song.length * bar + 6);
  for (final (i, (low, chord)) in song.indexed) {
    final at = .3 + i * bar;
    if (i == song.length - 1) continue;
    final end = i == song.length - 2;
    bass(tape, at, low, .3, end ? bar * 1.5 : beat * 2.4);
    if (!end) {
      bass(tape, at + beat * 2.5, low + (i.isEven ? 7 : 12), .17, beat * 1.2);
    }
    for (final (n, note) in chord.indexed) {
      final roll = n * .022 + random.nextDouble() * .008;
      keys(
        tape,
        at + roll,
        note,
        .13,
        pan: -.3 + .2 * n,
        hold: end ? bar * 1.6 : beat * 2.6,
      );
      if (!end) {
        keys(
          tape,
          at + beat * 2.5 + roll,
          note,
          .075,
          pan: -.3 + .2 * n,
          hold: beat * 1.3,
        );
      }
      pad(tape, at, note, .035, bar, rise: 1.5, fall: 2);
    }
    for (final (offset, note) in lead[i] ?? const <(double, int)>[]) {
      keys(
        tape,
        at + offset * beat + random.nextDouble() * .012,
        note,
        .15,
        pan: .15,
        hold: beat * 1.6,
        room: .7,
      );
    }
  }
  return finish(tape, wet: .8);
}

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('Use: dart run tool/make_music.dart FOLDER');
    exit(64);
  }
  final folder = Directory(args.single)..createSync(recursive: true);
  await Future.wait([
    for (final (name, make) in [
      ('first_light', firstLight),
      ('still_water', stillWater),
      ('evening_glow', eveningGlow),
    ])
      Isolate.run(make).then((sound) {
        File('${folder.path}/$name.wav').writeAsBytesSync(sound);
        stdout.writeln('$name: ${sound.length ~/ (rate * 4)} seconds');
      }),
  ]);
}
