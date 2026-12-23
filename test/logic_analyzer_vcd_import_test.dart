import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pslab/l10n/app_localizations.dart';
import 'package:pslab/others/vcd_reader.dart';
import 'package:pslab/providers/locator.dart';
import 'package:pslab/providers/logic_analyzer_state_provider.dart';

void main() {
  setUpAll(() {
    if (!getIt.isRegistered<AppLocalizations>()) {
      getIt.registerSingleton<AppLocalizations>(
          lookupAppLocalizations(const Locale('en')));
    }
  });

  test('turns an imported VCD file into a Logic Analyzer log', () {
    const vcd = '\$timescale 1us \$end \$var wire 1 ! D0 \$end '
        '\$var wire 1 " D1 \$end \$enddefinitions \$end '
        '#0 0! 1" #4 1! #9';

    final rows =
        LogicAnalyzerStateProvider.logRowsFromVcd(vcdToChannels(parseVcd(vcd)));

    expect(rows[0], LogicAnalyzerStateProvider.logHeader);
    final row = rows[1];
    expect(row.length, rows[0].length);
    expect([
      for (final set in row[2] as List)
        [for (final spot in set as List) ((spot as FlSpot).x, spot.y)]
    ], [
      [(0.0, 0.0), (4.0, 0.0), (4.0, 1.0), (9.0, 1.0)],
      [(0.0, 3.0), (9.0, 3.0)],
    ]);
    expect(row[3], LogicAnalyzerStateProvider.twoChannelAxisMax);
    expect(row[4], LogicAnalyzerStateProvider.twoChannelAxisMin);
    expect(row[5], ['LA1', 'LA2']);
    expect(row[6], ['EVERY EDGE', 'EVERY EDGE']);
  });
}
