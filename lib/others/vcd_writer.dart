/// Writes logic analyzer captures in the Value Change Dump (VCD) format
/// (IEEE 1364), which PulseView, GTKWave and sigrok can open.
library;

/// One channel of a capture.
///
/// A wire holds the logic level of the channel over time. An event marks
/// moments only, which fits the edge counting modes where the app keeps
/// the edge times but not the full waveform.
class VcdSignal {
  final String name;
  final bool isEvent;

  /// Times in microseconds, in ascending order.
  final List<double> timesUs;

  /// Logic level (0 or 1) at each time. Empty for events.
  final List<int> values;

  const VcdSignal._(this.name, this.isEvent, this.timesUs, this.values);

  /// A wire that takes [values] at [timesUs].
  factory VcdSignal.wire(String name, List<double> timesUs, List<int> values) {
    if (timesUs.length != values.length) {
      throw ArgumentError('timesUs and values must have the same length');
    }
    return VcdSignal._(name, false, timesUs, values);
  }

  /// An event that fires at each of [timesUs].
  factory VcdSignal.event(String name, List<double> timesUs) {
    return VcdSignal._(name, true, timesUs, const []);
  }

  /// Builds a wire from a step plot, where each edge appears as two points
  /// with the same time (the old level, then the new level).
  ///
  /// Only the points where the level changes are kept.
  factory VcdSignal.fromStepPlot(
      String name, List<double> xUs, List<double> y) {
    final times = <double>[];
    final values = <int>[];
    for (int i = 0; i < xUs.length && i < y.length; i++) {
      final level = y[i] >= 0.5 ? 1 : 0;
      if (times.isNotEmpty && times.last == xUs[i]) {
        values[values.length - 1] = level;
      } else if (values.isEmpty || values.last != level) {
        times.add(xUs[i]);
        values.add(level);
      }
    }
    // Drop entries that end up equal to the previous level after merging.
    final keptTimes = <double>[];
    final keptValues = <int>[];
    for (int i = 0; i < times.length; i++) {
      if (keptValues.isEmpty || keptValues.last != values[i]) {
        keptTimes.add(times[i]);
        keptValues.add(values[i]);
      }
    }
    return VcdSignal.wire(name, keptTimes, keptValues);
  }

  /// Builds an event from a spike plot, where each edge is drawn as points
  /// with the same time that leave the base level and come back (low, high,
  /// low for rising edges and high, low, high for falling edges).
  ///
  /// There is one event at each time that has points at both levels.
  factory VcdSignal.fromSpikePlot(
      String name, List<double> xUs, List<double> y) {
    final times = <double>[];
    final count = xUs.length < y.length ? xUs.length : y.length;
    int i = 0;
    while (i < count) {
      bool low = false, high = false;
      int j = i;
      for (; j < count && xUs[j] == xUs[i]; j++) {
        if (y[j] >= 0.5) {
          high = true;
        } else {
          low = true;
        }
      }
      if (low && high) times.add(xUs[i]);
      i = j;
    }
    return VcdSignal.event(name, times);
  }
}

/// Returns the VCD text for [signals], with a 1 ns timescale.
String buildVcd(List<VcdSignal> signals,
    {DateTime? date, String version = 'PSLab'}) {
  final out = StringBuffer();
  final ids = List.generate(signals.length, _identifier);

  out.writeln('\$date ${(date ?? DateTime.now()).toIso8601String()} \$end');
  out.writeln('\$version $version \$end');
  out.writeln('\$timescale 1ns \$end');
  out.writeln('\$scope module pslab \$end');
  for (int i = 0; i < signals.length; i++) {
    final type = signals[i].isEvent ? 'event' : 'wire';
    out.writeln('\$var $type 1 ${ids[i]} ${_cleanName(signals[i].name)} \$end');
  }
  out.writeln('\$upscope \$end');
  out.writeln('\$enddefinitions \$end');

  // Collect every change as (time in ns, signal index, value).
  final changes = <(int, int, String)>[];
  for (int s = 0; s < signals.length; s++) {
    final signal = signals[s];
    for (int k = 0; k < signal.timesUs.length; k++) {
      final t = (signal.timesUs[k] * 1000).round();
      changes.add((t, s, signal.isEvent ? '1' : '${signal.values[k]}'));
    }
  }
  changes.sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);

  final wiresAtZero = <int>{
    for (final c in changes)
      if (c.$1 == 0 && !signals[c.$2].isEvent) c.$2
  };
  out.writeln('#0');
  out.writeln('\$dumpvars');
  for (int s = 0; s < signals.length; s++) {
    if (!signals[s].isEvent && !wiresAtZero.contains(s)) {
      out.writeln('x${ids[s]}');
    }
  }
  for (final c in changes.where((c) => c.$1 == 0 && !signals[c.$2].isEvent)) {
    out.writeln('${c.$3}${ids[c.$2]}');
  }
  out.writeln('\$end');

  int currentTime = 0;
  for (final c in changes) {
    if (c.$1 == 0 && !signals[c.$2].isEvent) continue;
    if (c.$1 != currentTime) {
      out.writeln('#${c.$1}');
      currentTime = c.$1;
    }
    out.writeln('${c.$3}${ids[c.$2]}');
  }
  return out.toString();
}

/// VCD identifiers use the printable ASCII characters from '!' to '~'.
String _identifier(int index) {
  const first = 33, count = 94;
  var n = index;
  final chars = <int>[];
  do {
    chars.add(first + n % count);
    n = n ~/ count - 1;
  } while (n >= 0);
  return String.fromCharCodes(chars.reversed);
}

/// Signal names cannot contain whitespace in VCD.
String _cleanName(String name) {
  final cleaned = name.trim().replaceAll(RegExp(r'\s+'), '_');
  return cleaned.isEmpty ? 'channel' : cleaned;
}
