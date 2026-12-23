/// Reads Value Change Dump (VCD) files (IEEE 1364), such as the ones
/// written by PulseView, sigrok-cli, GTKWave or the PSLab app itself.
library;

import 'package:pslab/others/vcd_writer.dart';

/// Thrown when a file is not valid VCD.
class VcdFormatException implements Exception {
  final String message;

  const VcdFormatException(this.message);

  @override
  String toString() => 'VcdFormatException: $message';
}

/// The one bit signals of a VCD file.
class VcdCapture {
  /// Wires and events, in the order they are declared. Times are in
  /// microseconds.
  final List<VcdSignal> signals;

  /// Names of the variables that were left out because they are not one
  /// bit wide (buses, reals, strings).
  final List<String> skipped;

  /// Time of the last timestamp in the file, in microseconds.
  final double endUs;

  const VcdCapture(this.signals, this.skipped, this.endUs);
}

const _skippedTypes = {'real', 'realtime', 'parameter', 'string'};

/// Parses [text] as VCD.
///
/// Only one bit variables are read. The unknown and high impedance values
/// (x and z) are not logic levels, so they are dropped and a wire keeps its
/// last 0 or 1.
VcdCapture parseVcd(String text) {
  final tokens = text.split(RegExp(r'\s+'));
  int pos = 0;

  String? next() {
    while (pos < tokens.length) {
      final token = tokens[pos++];
      if (token.isNotEmpty) return token;
    }
    return null;
  }

  List<String> untilEnd(String keyword) {
    final words = <String>[];
    while (true) {
      final token = next();
      if (token == null) {
        throw VcdFormatException('$keyword is missing its \$end');
      }
      if (token == '\$end') return words;
      words.add(token);
    }
  }

  // Microseconds per time unit, as a fraction to keep integer times exact.
  int unitNum = 1, unitDen = 1000;
  final names = <String>[];
  final isEvent = <bool>[];
  final idToSignals = <String, List<int>>{};
  final skipped = <String>[];
  bool definitionsDone = false;

  while (!definitionsDone) {
    final token = next();
    if (token == null) {
      throw const VcdFormatException('no \$enddefinitions section');
    }
    switch (token) {
      case '\$timescale':
        (unitNum, unitDen) = _parseTimescale(untilEnd(token).join());
        break;
      case '\$var':
        final words = untilEnd(token);
        if (words.length < 4) {
          throw VcdFormatException('short \$var: ${words.join(' ')}');
        }
        final type = words[0];
        final name = words.sublist(3).join();
        if (words[1] != '1' || _skippedTypes.contains(type)) {
          skipped.add(name);
          break;
        }
        idToSignals.putIfAbsent(words[2], () => []).add(names.length);
        names.add(name);
        isEvent.add(type == 'event');
        break;
      case '\$enddefinitions':
        untilEnd(token);
        definitionsDone = true;
        break;
      default:
        if (!token.startsWith('\$')) {
          throw VcdFormatException('unexpected "$token" in the header');
        }
        untilEnd(token); // $date, $version, $scope, $comment and others.
    }
  }

  final times = List.generate(names.length, (_) => <double>[]);
  final values = List.generate(names.length, (_) => <int>[]);
  int time = 0;
  bool timeSeen = false;

  void change(String id, String value) {
    final indexes = idToSignals[id];
    if (indexes == null) return; // a skipped variable
    final level = switch (value) { '0' => 0, '1' => 1, _ => -1 };
    final timeUs = time * unitNum / unitDen;
    for (final s in indexes) {
      if (isEvent[s]) {
        if (times[s].isEmpty || times[s].last != timeUs) times[s].add(timeUs);
        continue;
      }
      if (level < 0) continue;
      // A later value at the same time replaces the earlier one.
      if (times[s].isNotEmpty && times[s].last == timeUs) {
        times[s].removeLast();
        values[s].removeLast();
      }
      if (values[s].isEmpty || values[s].last != level) {
        times[s].add(timeUs);
        values[s].add(level);
      }
    }
  }

  for (var token = next(); token != null; token = next()) {
    final first = token[0];
    if (first == '#') {
      final t = int.tryParse(token.substring(1));
      if (t == null || t < 0) {
        throw VcdFormatException('bad timestamp "$token"');
      }
      if (timeSeen && t < time) {
        throw VcdFormatException('time goes back at "$token"');
      }
      time = t;
      timeSeen = true;
    } else if (first == '\$') {
      if (token == '\$comment') untilEnd(token);
      // $dumpvars, $dumpall, $dumpon, $dumpoff and $end only group values.
    } else if ('01xXzZ'.contains(first)) {
      if (token.length < 2) {
        throw VcdFormatException('value "$token" has no identifier');
      }
      change(token.substring(1), first);
    } else if (first == 'b' || first == 'B') {
      final id = next();
      if (id == null) throw VcdFormatException('"$token" has no identifier');
      change(id, token.substring(token.length - 1));
    } else if (first == 'r' || first == 'R' || first == 's' || first == 'S') {
      if (next() == null) {
        throw VcdFormatException('"$token" has no identifier');
      }
    } else {
      throw VcdFormatException('unexpected "$token"');
    }
  }

  final signals = <VcdSignal>[
    for (int s = 0; s < names.length; s++)
      isEvent[s]
          ? VcdSignal.event(names[s], times[s])
          : VcdSignal.wire(names[s], times[s], values[s]),
  ];
  return VcdCapture(signals, skipped, time * unitNum / unitDen);
}

/// Returns microseconds per unit of a timescale such as "1ns" or "10 us",
/// as a numerator and a denominator.
(int, int) _parseTimescale(String text) {
  final match = RegExp(r'^(1|10|100)(s|ms|us|ns|ps|fs)$').firstMatch(text);
  if (match == null) {
    throw VcdFormatException('unknown timescale "$text"');
  }
  final count = int.parse(match.group(1)!);
  return switch (match.group(2)!) {
    's' => (count * 1000000, 1),
    'ms' => (count * 1000, 1),
    'us' => (count, 1),
    'ns' => (count, 1000),
    'ps' => (count, 1000000),
    _ => (count, 1000000000),
  };
}

/// Returns the points the chart draws for [wire] in Every Edge mode: the
/// first level, then two points with the same time at each edge (the old
/// level, then the new one), then the last level at [endUs]. [offset] is
/// added to every level, as the chart draws channel i at 2 * i.
List<(double, double)> wireToStepPoints(VcdSignal wire, double endUs,
    {double offset = 0}) {
  final points = <(double, double)>[];
  final times = wire.timesUs;
  final values = wire.values;
  if (times.isEmpty) return points;
  points.add((times[0], values[0] + offset));
  for (int k = 1; k < times.length; k++) {
    points.add((times[k], values[k - 1] + offset));
    points.add((times[k], values[k] + offset));
  }
  if (endUs > times.last) points.add((endUs, values.last + offset));
  return points;
}

/// The channels of a VCD file that the Logic Analyzer can play back.
class VcdChannels {
  /// Every Edge points per channel, channel i drawn 2 * i higher.
  final List<List<(double, double)>> points;

  /// The VCD names of the wires in [points], in the same order.
  final List<String> sourceNames;

  /// Names left out: events, wires with no 0 or 1 value, wires past the
  /// channel limit, and the variables [parseVcd] skipped.
  final List<String> skipped;

  /// End of the recording in microseconds.
  final double endUs;

  const VcdChannels(this.points, this.sourceNames, this.skipped, this.endUs);
}

/// Picks the first [maxChannels] wires of [capture] and draws them the way
/// the chart draws Every Edge captures.
///
/// Throws a [VcdFormatException] if the file has no wire to show.
VcdChannels vcdToChannels(VcdCapture capture, {int maxChannels = 4}) {
  final points = <List<(double, double)>>[];
  final names = <String>[];
  final skipped = <String>[];
  for (final signal in capture.signals) {
    if (signal.isEvent ||
        signal.timesUs.isEmpty ||
        points.length >= maxChannels) {
      skipped.add(signal.name);
      continue;
    }
    points.add(
        wireToStepPoints(signal, capture.endUs, offset: 2.0 * points.length));
    names.add(signal.name);
  }
  if (points.isEmpty) {
    throw const VcdFormatException('no one bit wire with a 0 or 1 value');
  }
  return VcdChannels(
      points, names, [...skipped, ...capture.skipped], capture.endUs);
}
