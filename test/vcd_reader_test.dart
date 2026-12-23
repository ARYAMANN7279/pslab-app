import 'package:flutter_test/flutter_test.dart';
import 'package:pslab/others/vcd_reader.dart';
import 'package:pslab/others/vcd_writer.dart';

void main() {
  test('reads back what the writer exports', () {
    final vcd = buildVcd([
      VcdSignal.wire('LA1', [0, 1.5, 4.25], [0, 1, 0]),
      VcdSignal.wire('LA2', [0, 2], [1, 0]),
      VcdSignal.event('LA3', [3.125, 6]),
    ]);

    final capture = parseVcd(vcd);

    expect(capture.signals.map((s) => s.name), ['LA1', 'LA2', 'LA3']);
    expect(capture.signals[0].timesUs, [0, 1.5, 4.25]);
    expect(capture.signals[0].values, [0, 1, 0]);
    expect(capture.signals[1].timesUs, [0, 2]);
    expect(capture.signals[1].values, [1, 0]);
    expect(capture.signals[2].isEvent, isTrue);
    expect(capture.signals[2].timesUs, [3.125, 6]);
    expect(capture.skipped, isEmpty);
    expect(capture.endUs, 6);
  });

  test('reads a sigrok file with several values on one line', () {
    const vcd = '''
\$date Wed Dec 23 10:00:00 2026 \$end
\$version libsigrok 0.5.2 \$end
\$comment
  Acquisition with 2/8 channels at 1 MHz
\$end
\$timescale 1 us \$end
\$scope module libsigrok \$end
\$var wire 1 ! D0 \$end
\$var wire 1 " D1 \$end
\$var wire 4 # bus [3:0] \$end
\$upscope \$end
\$enddefinitions \$end
#0 1! 0" b0101 #
#3 0!
#7 1" 1!
#10
''';

    final capture = parseVcd(vcd);

    expect(capture.signals.map((s) => s.name), ['D0', 'D1']);
    expect(capture.signals[0].timesUs, [0, 3, 7]);
    expect(capture.signals[0].values, [1, 0, 1]);
    expect(capture.signals[1].timesUs, [0, 7]);
    expect(capture.signals[1].values, [0, 1]);
    expect(capture.skipped, ['bus[3:0]']);
    expect(capture.endUs, 10);
  });

  test('converts every timescale to microseconds', () {
    String file(String timescale) => '\$timescale $timescale \$end '
        '\$var wire 1 ! a \$end \$enddefinitions \$end #0 0! #25 1!';

    expect(parseVcd(file('1ns')).signals[0].timesUs, [0, 0.025]);
    expect(parseVcd(file('10 ps')).signals[0].timesUs, [0, 0.00025]);
    expect(parseVcd(file('100 us')).signals[0].timesUs, [0, 2500]);
    expect(parseVcd(file('1 ms')).signals[0].timesUs, [0, 25000]);
    expect(parseVcd(file('1s')).signals[0].timesUs, [0, 25000000]);
  });

  test('drops x and z and keeps one entry per level change', () {
    const vcd = '\$timescale 1us \$end '
        '\$var reg 1 ! clk \$end \$var wire 1 ! clk_copy \$end '
        '\$enddefinitions \$end '
        '#0 \$dumpvars x! \$end #1 1! #2 1! #3 z! #4 0! #4 1! #5 b0 !';

    final capture = parseVcd(vcd);

    for (final signal in capture.signals) {
      expect(signal.timesUs, [1, 5]);
      expect(signal.values, [1, 0]);
    }
  });

  test('rejects files that are not VCD', () {
    expect(() => parseVcd('Timestamp,DateTime,Readings'),
        throwsA(isA<VcdFormatException>()));
    expect(() => parseVcd('\$timescale 1us \$end'),
        throwsA(isA<VcdFormatException>()));
    expect(() => parseVcd('\$timescale 3 ns \$end \$enddefinitions \$end'),
        throwsA(isA<VcdFormatException>()));
    const header = '\$var wire 1 ! a \$end \$enddefinitions \$end ';
    expect(() => parseVcd('$header#5 1! #2 0!'),
        throwsA(isA<VcdFormatException>()));
    expect(() => parseVcd('$header#x 1!'), throwsA(isA<VcdFormatException>()));
    expect(() => parseVcd('$header#0 q!'), throwsA(isA<VcdFormatException>()));
  });

  test('draws a wire the way the chart draws Every Edge', () {
    final wire = VcdSignal.wire('LA2', [0, 2, 5], [1, 0, 1]);

    final points = wireToStepPoints(wire, 8, offset: 2);

    expect(points, [(0, 3), (2, 3), (2, 2), (5, 2), (5, 3), (8, 3)]);
    final back = VcdSignal.fromStepPlot('LA2', [for (final p in points) p.$1],
        [for (final p in points) p.$2 - 2]);
    expect(back.timesUs, wire.timesUs);
    expect(back.values, wire.values);
  });

  test('keeps the first four wires for playback', () {
    const vcd = '\$timescale 1us \$end '
        '\$var wire 1 ! D0 \$end \$var event 1 " trig \$end '
        '\$var wire 1 # D1 \$end \$var wire 1 \$ D2 \$end '
        '\$var wire 1 % D3 \$end \$var wire 1 & D4 \$end '
        '\$var wire 1 * D5 \$end \$var wire 8 + bus \$end '
        '\$enddefinitions \$end '
        '#0 0! 1# 0\$ 1& x* #4 1! 1" 1% #9';

    final channels = vcdToChannels(parseVcd(vcd));

    expect(channels.sourceNames, ['D0', 'D1', 'D2', 'D3']);
    expect(channels.skipped, ['trig', 'D4', 'D5', 'bus']);
    expect(channels.endUs, 9);
    expect(channels.points[0], [(0, 0), (4, 0), (4, 1), (9, 1)]);
    expect(channels.points[1], [(0, 3), (9, 3)]);
    expect(channels.points[2], [(0, 4), (9, 4)]);
    expect(channels.points[3], [(4, 7), (9, 7)]);
  });

  test('refuses a file with no wire to show', () {
    const vcd = '\$timescale 1us \$end \$var event 1 ! e \$end '
        '\$var wire 1 " w \$end \$enddefinitions \$end #0 x" #3 1!';

    expect(
        () => vcdToChannels(parseVcd(vcd)), throwsA(isA<VcdFormatException>()));
  });
}
