import 'dart:typed_data';

import 'package:commute_planner/core/api/gtfs_feed.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/gtfs_sample.dart';

void main() {
  test('ZIP preserves quoted UTF-8 names, leading zero IDs, stop order and overnight service times', () {
    final feed = parseGtfs(gtfsSample());
    expect((feed.version, feed.startDate, feed.endDate), ('001', 20260101, 20261231));
    expect(feed.stops.map((s) => s.id), ['001', '1']);
    expect(feed.stops.map((s) => s.name), ['Test, "Central"', 'ঘাট']);
    expect((feed.stops.first.lat, feed.stops.first.lng), (22.50, 88.30));
    final trip = feed.trips.single;
    expect((trip.id, trip.mode, trip.line, trip.headsign, trip.fare), ('01', 'FERRY', 'Test Ferry', 'East', 6));
    expect(trip.stops, [0, 1]);
    expect(trip.arrivals, [86280, 87140]);
    expect(trip.departures, [86340, 87140]);
    expect(trip.frequencies.map((f) => (f.start, f.end, f.headway, f.exact)), [
      (21600, 32400, 900, false),
      (32400, 43200, 600, false),
    ]);
    final transfer = feed.transfers.single;
    expect((transfer.from, transfer.to, transfer.seconds), (0, 1, 240));
  });

  test('calendar honors weekday mask, inclusive dates and holiday exceptions', () {
    final calendar = parseGtfs(gtfsSample()).trips.single.calendar;
    expect(calendar.runsOn(DateTime(2025, 12, 31)), isFalse);
    expect(calendar.runsOn(DateTime(2026, 1, 1)), isTrue);
    expect(calendar.runsOn(DateTime(2026, 12, 25)), isFalse); // Friday removed
    expect(calendar.runsOn(DateTime(2026, 12, 26)), isTrue); // Saturday added
    expect(calendar.runsOn(DateTime(2026, 12, 27)), isFalse);
    expect(calendar.runsOn(DateTime(2026, 12, 28)), isTrue);
    expect(calendar.runsOn(DateTime(2026, 12, 31)), isTrue);
    expect(calendar.runsOn(DateTime(2027, 1, 1)), isFalse);
  });

  test('explicit dates alone, fixed schedules and absent fares are supported', () {
    final feed = parseGtfs(
      gtfsSample(
        overrides: {
          'calendar': null,
          'frequencies': null,
          'transfers': null,
          'fare_attributes': null,
          'fare_rules': null,
        },
      ),
    );
    final trip = feed.trips.single;
    expect(trip.calendar.runsOn(DateTime(2026, 12, 26)), isTrue);
    expect(trip.calendar.runsOn(DateTime(2026, 12, 28)), isFalse);
    expect(trip.frequencies, isEmpty);
    expect(feed.transfers, isEmpty);
    expect(trip.fare, isNull);
  });

  test('distinguishes shared autos from buses and preserves exact frequency flags', () {
    for (final (route, code, mode) in [
      ('auto_demo', 3, 'AUTO'),
      ('bus_demo', 3, 'BUS'),
      ('metro_demo', 1, 'METRO'),
      ('tram_demo', 0, 'TRAM'),
      ('rail_demo', 2, 'TRAIN'),
    ]) {
      final trip = parseGtfs(
        gtfsSample(
          overrides: {
            'routes': 'route_id,route_type,route_short_name\n$route,$code,001\n',
            'trips': gtfsTables['trips']!.replaceFirst('ferry_test', route),
            'frequencies': gtfsTables['frequencies']!.replaceAll(',0\n', ',1\n'),
          },
        ),
      ).trips.single;
      expect((trip.mode, trip.line, trip.fare), (mode, '001', null));
      expect(trip.frequencies.every((f) => f.exact), isTrue);
    }
  });

  test('unknown currencies and zone fares are never shown as flat INR fares', () {
    for (final overrides in [
      {'fare_attributes': gtfsTables['fare_attributes']!.replaceFirst('INR', 'USD')},
      {'fare_rules': 'fare_id,route_id,origin_id\nf1,ferry_test,zone1\n'},
    ]) {
      expect(parseGtfs(gtfsSample(overrides: overrides)).trips.single.fare, isNull);
    }
  });

  test('rejects invalid, truncated and incomplete ZIP downloads', () {
    final bytes = gtfsSample();
    for (final invalid in [Uint8List(0), Uint8List.fromList('<html>'.codeUnits), bytes.sublist(0, bytes.length ~/ 2)]) {
      expect(() => parseGtfs(invalid), throwsFormatException);
    }
    for (final name in ['feed_info', 'routes', 'stops', 'trips', 'stop_times']) {
      expect(() => parseGtfs(gtfsSample(overrides: {name: null})), throwsFormatException, reason: name);
    }
  });

  test('rejects malformed tables, unknown references and unsafe service times', () {
    for (final (table, before, after) in [
      ('agency', 'Asia/Kolkata', 'Unknown/Nowhere'),
      ('feed_info', '20260101', '20260229'),
      ('feed_info', '20261231', '20250101'),
      ('calendar', '1,1,1', '1,2,1'),
      ('calendar_dates', '20261226', '20261225'),
      ('calendar_dates', ',2\n', ',3\n'),
      ('stops', '22.50', 'NaN'),
      ('stops', '88.30', '-183'),
      ('stops', '001,', '1,'),
      ('trips', 'ferry_test', 'missing'),
      ('trips', 'weekdays', 'missing'),
      ('stop_times', '01,1,', '01,2,'),
      ('stop_times', '01,1,', '02,1,'),
      ('stop_times', '24:12:20', '24:62:20'),
      ('stop_times', '24:12:20', '22:12:20'),
      ('stop_times', '23:59:00', '23:57:00'),
      ('stop_times', ',10\n', ',20\n'),
      ('frequencies', '600', '0'),
      ('frequencies', '900', '-1'),
      ('frequencies', '09:00:00', '09:01:00'),
      ('frequencies', '12:00:00', '08:00:00'),
      ('transfers', '240', '-240'),
      ('transfers', '001,', 'missing,'),
      ('fare_attributes', '6.00', '-1.00'),
    ]) {
      final changed = gtfsTables[table]!.replaceFirst(before, after);
      expect(() => parseGtfs(gtfsSample(overrides: {table: changed})), throwsFormatException, reason: '$table $after');
    }
  });
}
