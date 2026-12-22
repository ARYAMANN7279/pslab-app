import 'package:flutter_test/flutter_test.dart';
import 'package:pslab/others/vcd_writer.dart';

void main() {
  List<String> body(String vcd) =>
      vcd.split('\n').skipWhile((l) => l != '\$enddefinitions \$end').toList();

  test('writes the header and one variable per channel', () {
    final vcd = buildVcd([
      VcdSignal.wire('LA1', [0, 10], [0, 1]),
      VcdSignal.wire('LA 2', [0], [1]),
    ], date: DateTime.utc(2026, 12, 22));

    expect(vcd, contains('\$timescale 1ns \$end'));
    expect(vcd, contains('\$var wire 1 ! LA1 \$end'));
    expect(vcd, contains('\$var wire 1 " LA_2 \$end'));
    expect(vcd, contains('\$date 2026-12-22T00:00:00.000Z \$end'));
  });

  test('merges the changes of all channels in time order', () {
    final vcd = buildVcd([
      VcdSignal.wire('LA1', [0, 1.5, 4], [0, 1, 0]),
      VcdSignal.wire('LA2', [0, 2.25], [1, 0]),
    ]);

    expect(body(vcd).skip(1).toList(), [
      '#0',
      '\$dumpvars',
      '0!',
      '1"',
      '\$end',
      '#1500',
      '1!',
      '#2250',
      '0"',
      '#4000',
      '0!',
      '',
    ]);
  });

  test('turns a step plot into level changes', () {
    // Every edge mode plots each edge as two points at the same time.
    final signal = VcdSignal.fromStepPlot(
      'LA1',
      [0, 5, 5, 9, 9, 12, 12],
      [1, 1, 0, 0, 1, 1, 0],
    );

    expect(signal.timesUs, [0, 5, 9, 12]);
    expect(signal.values, [1, 0, 1, 0]);
  });

  test('ignores zero width pulses in a step plot', () {
    final signal = VcdSignal.fromStepPlot(
      'LA1',
      [0, 5, 5, 5, 8, 8, 8],
      [1, 1, 0, 1, 1, 0, 1],
    );

    expect(signal.timesUs, [0]);
    expect(signal.values, [1]);
  });

  test('writes edge counting captures as events', () {
    final vcd = buildVcd([
      VcdSignal.event('LA1', [3, 7]),
    ]);

    expect(vcd, contains('\$var event 1 ! LA1 \$end'));
    expect(body(vcd).skip(1).toList(),
        ['#0', '\$dumpvars', '\$end', '#3000', '1!', '#7000', '1!', '']);
  });

  test('takes one event per spike from a spike plot', () {
    // The edge counting modes draw each edge as low, high, low at one time.
    final signal = VcdSignal.fromSpikePlot(
      'LA1',
      [0, 4, 4, 4, 10, 10, 10, 15, 15, 15],
      [0, 0, 1, 0, 0, 1, 0, 0, 1, 0],
    );

    expect(signal.isEvent, isTrue);
    expect(signal.timesUs, [4, 10, 15]);
  });

  test('takes one event per dip from a falling edge plot', () {
    // Falling edges start high and are drawn as high, low, high.
    final signal = VcdSignal.fromSpikePlot(
      'LA1',
      [0, 4, 4, 4, 9, 9, 9],
      [1, 1, 0, 1, 1, 0, 1],
    );

    expect(signal.timesUs, [4, 9]);
  });

  test('finds no events in a spike plot that stays low', () {
    final signal = VcdSignal.fromSpikePlot('LA1', [0, 5, 9], [0, 0, 0]);

    expect(signal.timesUs, isEmpty);
  });

  test('marks wires without a value at time zero as unknown', () {
    final vcd = buildVcd([
      VcdSignal.wire('LA1', [2], [1]),
    ]);

    expect(body(vcd).skip(1).take(4).toList(),
        ['#0', '\$dumpvars', 'x!', '\$end']);
  });

  test('gives every channel a different identifier', () {
    final signals = List.generate(200, (i) => VcdSignal.wire('c$i', [0], [0]));
    final vcd = buildVcd(signals);
    final ids = RegExp(r'\$var wire 1 (\S+) ')
        .allMatches(vcd)
        .map((m) => m.group(1))
        .toSet();

    expect(ids.length, 200);
  });
}
