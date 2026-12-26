import 'dart:convert';
import 'dart:typed_data';

import 'package:commute_planner/core/api/gtfs_feed.dart';
import 'package:commute_planner/core/api/gtfs_realtime.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gtfs_realtime_bindings/gtfs_realtime_bindings.dart' as rt;

import 'fixtures/gtfs_sample.dart';

// All records are synthetic. The fixed service starts at 23:59 IST on Dec 28
// and reaches its final stop at 00:12:20 on Dec 29.
typedef _Row = Map<String, dynamic>;
final _now = DateTime.utc(2026, 12, 28, 18, 35);
final _morning = DateTime.utc(2026, 12, 28, 4, 30);
final _fixed = parseGtfs(gtfsSample(overrides: {'frequencies': null}));
final _headway = parseGtfs(gtfsSample());
const _trip = {'tripId': '01', 'startDate': '20261228', 'routeId': 'ferry_test'};
const _run = {..._trip, 'scheduleRelationship': 'UNSCHEDULED', 'startTime': '10:00:00'};
const _first = {
  'stopSequence': 10,
  'stopId': '001',
  'departure': {'delay': 120},
};
int _seconds(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

_Row _vehicle({_Row trip = _trip, String id = 'v', DateTime? stamp, _Row extra = const {}}) => {
  'id': id,
  'vehicle': {
    'trip': trip,
    'timestamp': _seconds(stamp ?? _now),
    'position': {'latitude': 22.51, 'longitude': 88.305},
    ...extra,
  },
};

_Row _update({_Row trip = _trip, List<_Row> stops = const [_first], DateTime? stamp, _Row extra = const {}}) => {
  'id': 'u',
  'tripUpdate': {'trip': trip, 'timestamp': _seconds(stamp ?? _now).toString(), 'stopTimeUpdate': stops, ...extra},
};

GtfsRealtime _read(List<Object?> entities, {_Row header = const {}, GtfsFeed? feed, DateTime? now}) {
  final instant = now ?? _now;
  final bytes = utf8.encode(
    jsonEncode({
      'header': {
        'gtfsRealtimeVersion': '2.0',
        'timestamp': _seconds(instant).toString(),
        'feedVersion': '001',
        ...header,
      },
      'entity': entities,
    }),
  );
  return parseGtfsRealtime(bytes, feed ?? _fixed, now: instant);
}

GtfsRealtimeStatus? _lookup(
  GtfsRealtime data, {
  DateTime? now,
  String id = '01',
  int date = 20261228,
  int start = 86340,
  int index = 0,
  bool arrival = false,
  bool estimated = false,
}) => data.forStop(
  tripId: id,
  serviceDate: date,
  startTime: start,
  stopIndex: index,
  now: now ?? _now,
  arrival: arrival,
  estimatedStart: estimated,
);

void main() {
  group('binary GTFS Realtime', () {
    // Keep the trip and route IDs identical to the ferry fixture. The static
    // route type, not the spelling of the ID, identifies a bus.
    GtfsFeed buses({bool headway = false}) => parseGtfs(
      gtfsSample(
        overrides: {
          'routes': gtfsTables['routes']!.replaceFirst(',4,,Test Ferry', ',3,B1,Test Bus'),
          if (!headway) 'frequencies': null,
        },
      ),
    );
    final bus = buses();
    final headwayBus = buses(headway: true);

    rt.FeedMessage message(List<_Row> entities, {_Row header = const {}, DateTime? now}) =>
        rt.FeedMessage()..mergeFromProto3Json({
          'header': {'gtfsRealtimeVersion': '2.0', 'timestamp': _seconds(now ?? _now).toString(), ...header},
          'entity': entities,
        });

    GtfsRealtime decode(rt.FeedMessage snapshot, {GtfsFeed? feed, DateTime? now}) =>
        parseGtfsRealtime(snapshot.writeToBuffer(), feed ?? bus, now: now ?? _now);

    test('counts a bus run once and applies trip delay until a stop supersedes it', () {
      final stamp = _now.subtract(const Duration(seconds: 17));
      final snapshot = message([
        _vehicle(stamp: stamp),
        _update(
          extra: {'delay': 135},
          stops: [
            {
              'stopSequence': 20,
              'arrival': {'delay': -30},
            },
          ],
        ),
      ]);
      final data = decode(snapshot);
      expect((data.format, data.timestamp, data.newestObservation), ('Protobuf', _now, _now));
      expect((data.vehicleCount, data.predictionCount, data.busObservations), (1, 1, 1));
      final status = _lookup(data)!;
      expect(status.lat, closeTo(22.51, 0.00001));
      expect(status.lng, closeTo(88.305, 0.00001));
      expect((status.observedAt, status.delaySeconds), (stamp, 135));
      expect(status.predictedTime!.toUtc(), DateTime.utc(2026, 12, 28, 18, 31, 15));
      expect(_lookup(data, index: 1, arrival: true)!.delaySeconds, -30);
      final ferry = decode(snapshot, feed: _fixed);
      expect((ferry.matchedTrips, ferry.busObservations), (1, 0));
    });

    test('distinguishes individual headway runs from timetable estimates', () {
      final prediction = _morning.add(const Duration(minutes: 2));
      final snapshot = message([
        _vehicle(trip: {..._run, 'startTime': '10:05:00'}, stamp: _morning),
        _update(
          trip: _run,
          stamp: _morning,
          stops: [
            {
              'stopSequence': 10,
              'scheduleRelationship': 'UNSCHEDULED',
              'departure': {'time': _seconds(prediction)},
            },
          ],
        ),
      ], now: _morning);
      final data = decode(snapshot, feed: headwayBus, now: _morning);
      expect(data.busObservations, 2);
      final runs = data.nearbyRuns(tripId: '01', serviceDate: 20261228, stopIndex: 0, now: _morning);
      expect(runs.map((r) => r.startTime), [36000, 36300]);
      expect(runs.first.status.predictedTime!.toUtc(), prediction);
      expect(runs.first.status.delaySeconds, isNull);
      expect(runs.last.status.predictedTime, isNull);
      expect(_lookup(data, start: 36000, now: _morning, estimated: true), isNull);
    });

    test('fresh headers cannot revive stale vehicles or predictions', () {
      final edge = _now.subtract(const Duration(seconds: 90));
      final old = edge.subtract(const Duration(seconds: 1));
      final data = decode(message([_vehicle(stamp: old), _update(stamp: edge)]));
      expect((data.busObservations, data.vehicleCount, data.newestObservation), (1, 0, edge));
      expect(_lookup(data)!.delaySeconds, 120);
      final later = _now.add(const Duration(seconds: 1));
      expect(data.hasFreshData(later), isFalse);
      expect(_lookup(data, now: later), isNull);
      expect(decode(message([_vehicle(stamp: old), _update(stamp: old)])).busObservations, 0);
      expect(() => decode(message([_vehicle()], now: old)), throwsFormatException);
    });

    test('cancellations and skipped stops alone never count as bus observations', () {
      final canceled = decode(
        message([
          _vehicle(),
          _update(trip: {..._trip, 'scheduleRelationship': 'CANCELED'}, stops: []),
        ]),
      );
      expect(_lookup(canceled)!.canceled, isTrue);
      final skipped = decode(
        message([
          _update(
            stops: [
              {'stopSequence': 10, 'scheduleRelationship': 'SKIPPED'},
            ],
          ),
        ]),
      );
      expect(_lookup(skipped)!.skipped, isTrue);
      for (final data in [canceled, skipped]) {
        expect((data.busObservations, data.newestObservation, data.hasFreshData(_now)), (0, null, false));
      }
    });

    test('validates feed_version even when the bindings treat tag 4 as unknown', () {
      final snapshot = message([_vehicle()]);
      final fields = snapshot.header.unknownFields;
      fields.mergeLengthDelimitedField(4, utf8.encode('002'));
      expect(() => decode(snapshot), throwsFormatException);
      fields.clearField(4);
      fields.mergeLengthDelimitedField(4, utf8.encode('001'));
      expect(decode(snapshot).busObservations, 1);
      fields.mergeLengthDelimitedField(4, utf8.encode('001'));
      expect(() => decode(snapshot), throwsFormatException);
      fields.clearField(4);
      snapshot.header.mergeFromBuffer([4 << 3, 1]); // varint instead of string
      expect(() => decode(snapshot), throwsFormatException);
    });

    test('a 123-byte protobuf header starts with the same bytes as JSON after a newline', () {
      final snapshot = message([_vehicle()]);
      // Pad with an opaque extension (two-byte tag and one-byte length).
      final padding = 123 - snapshot.header.writeToBuffer().length - 3;
      snapshot.header.unknownFields.mergeLengthDelimitedField(1001, Uint8List(padding));
      expect(snapshot.writeToBuffer().take(2), [0x0a, 0x7b]);
      final parsed = decode(snapshot);
      expect((parsed.format, parsed.busObservations), ('Protobuf', 1));
      expect(_read([_vehicle()]).format, 'JSON');
    });

    test('rejects truncated snapshots, differential feeds and unknown incrementality', () {
      final bytes = message([_vehicle()]).writeToBuffer();
      expect(() => parseGtfsRealtime(bytes.sublist(0, bytes.length - 1), bus, now: _now), throwsFormatException);
      expect(() => decode(message([_vehicle()], header: {'incrementality': 'DIFFERENTIAL'})), throwsFormatException);
      final unknown = message([_vehicle()]);
      unknown.header.mergeFromBuffer([2 << 3, 99]);
      expect(() => decode(unknown), throwsFormatException);
    });

    test('unknown schedule enums cannot silently become scheduled service', () {
      final vehicle = message([_vehicle(), _update()]);
      vehicle.entity.first.vehicle.trip.mergeFromBuffer([4 << 3, 99]);
      final data = decode(vehicle);
      expect((data.vehicleCount, data.predictionCount), (0, 1));
      final trip = message([_update()]);
      trip.entity.single.tripUpdate.trip.mergeFromBuffer([4 << 3, 99]);
      expect(decode(trip).busObservations, 0);
      final stop = message([_update()]);
      stop.entity.single.tripUpdate.stopTimeUpdate.single.mergeFromBuffer([5 << 3, 99]);
      expect(decode(stop).busObservations, 0);
    });

    test('unsupported scheduled_time overrides cannot create a false delay', () {
      final snapshot = message([_update()]);
      final departure = snapshot.entity.single.tripUpdate.stopTimeUpdate.single.departure;
      departure.unknownFields.mergeVarintField(4, snapshot.header.timestamp);
      expect(decode(snapshot).busObservations, 0);
    });

    test('rejects repeated IDs and suppresses ambiguous observations with distinct IDs', () {
      expect(() => decode(message([_vehicle(), _vehicle()])), throwsFormatException);
      final conflict = decode(message([_vehicle(), _vehicle(id: 'other'), _update()]));
      expect((conflict.matchedTrips, conflict.busObservations), (0, 0));
      expect(_lookup(conflict), isNull);
    });
  });

  test('combines fresh vehicle and prediction only for the exact overnight run and original sparse sequence', () {
    final vehicleStamp = _now.subtract(const Duration(seconds: 20));
    final data = _read([_vehicle(stamp: vehicleStamp), _update()]);
    expect((data.feedVersion, data.timestamp), ('001', _now));
    expect((data.matchedTrips, data.vehicleCount, data.updateCount, data.predictionCount), (1, 1, 1, 1));
    final boarding = _lookup(data)!;
    expect((boarding.observedAt, boarding.lat, boarding.lng), (vehicleStamp, 22.51, 88.305));
    expect(boarding.predictedTime!.toUtc(), DateTime.utc(2026, 12, 28, 18, 31));
    final end = _lookup(data, index: 1, arrival: true)!;
    expect(end.delaySeconds, 120);
    expect(end.predictedTime!.toUtc(), DateTime.utc(2026, 12, 28, 18, 44, 20));
    expect(_lookup(data, date: 20261229), isNull);
    expect(_lookup(data, start: 86341), isNull);
    expect(_lookup(data, id: '1'), isNull);
    expect(_lookup(data, index: -1), isNull);
    expect(_lookup(data, index: 2), isNull);
  });

  test('accepts original proto names, numeric enums, early trips and absolute event precedence', () {
    final arrival = DateTime.utc(2026, 12, 28, 18, 42);
    final data = _read([
      {
        'id': 'u1',
        'trip_update': {
          'trip': {'trip_id': '01', 'start_date': '20261228', 'schedule_relationship': 0},
          'timestamp': _seconds(_now),
          'delay': -30,
          'stop_time_update': [
            {
              'stop_id': '1',
              'arrival': {'time': _seconds(arrival).toString(), 'delay': 345},
            },
          ],
        },
      },
    ]);
    expect(_lookup(data)!.delaySeconds, -30);
    expect(_lookup(data, index: 1, arrival: true)!.delaySeconds, -20);
    expect(_lookup(data, index: 1), isNull);
  });

  test('cancellation suppresses a conflicting position and is never feed proof on its own', () {
    final data = _read([
      _vehicle(),
      _update(trip: {..._trip, 'scheduleRelationship': 'CANCELED'}),
    ]);
    expect((data.vehicleCount, data.predictionCount, data.updateCount), (0, 0, 1));
    expect(data.hasFreshData(_now), isFalse);
    final status = _lookup(data)!;
    expect(status.canceled, isTrue);
    expect((status.lat, status.predictedTime, status.delaySeconds), (null, null, null));
  });

  test('SKIPPED suppresses the stop only, NO_DATA stops the delay from propagating', () {
    final feed = parseGtfs(
      gtfsSample(
        overrides: {'frequencies': null, 'stop_times': '${gtfsTables['stop_times']}01,001,24:30:00,24:30:00,30\n'},
      ),
    );
    GtfsRealtime read(String rel) => _read([
      _update(
        stops: [
          _first,
          {'stopSequence': 20, 'scheduleRelationship': rel},
        ],
      ),
    ], feed: feed);
    final skip = read('SKIPPED');
    expect(_lookup(skip, index: 1)!.skipped, isTrue);
    expect(_lookup(skip, index: 2)!.delaySeconds, 120);
    final unknown = read('NO_DATA');
    expect(_lookup(unknown, index: 1), isNull);
    expect(_lookup(unknown, index: 2), isNull);
    final ambiguous = _read([
      _update(
        stops: [
          {
            'stopId': '001',
            'arrival': {'delay': 0},
          },
        ],
      ),
    ], feed: feed);
    expect(ambiguous.matchedTrips, 0);
  });

  test('allows short skew, expires individual records and never refreshes them from the header', () {
    final edge = _now.subtract(const Duration(seconds: 90));
    final data = _read([_vehicle(stamp: edge), _update(stamp: _now.add(const Duration(seconds: 5)))]);
    expect(data.hasFreshData(_now), isTrue);
    expect(_lookup(data)!.lat, isNotNull);
    expect(_lookup(data, now: _now.add(const Duration(seconds: 1)))!.lat, isNull);
    final expired = _now.add(const Duration(seconds: 91));
    expect(_lookup(data, now: expired), isNull);
    expect(data.hasFreshData(expired), isFalse);
    final old = _read([_vehicle(stamp: edge)]);
    expect(old.hasFreshData(_now.add(const Duration(milliseconds: 1))), isFalse);
    for (final offset in [-91, 6]) {
      final stamp = _now.add(Duration(seconds: offset));
      expect(_read([_vehicle(stamp: stamp), _update(stamp: stamp)]).matchedTrips, 0);
    }
    expect(
      _read([
        _vehicle(extra: {'timestamp': null}),
        _update(extra: {'timestamp': null}),
      ]).matchedTrips,
      0,
    );
  });

  test('rejects broken, stale, differential and mismatched snapshots', () {
    for (final bytes in [
      Uint8List(0),
      Uint8List.fromList([0xFF]),
      utf8.encode('[]'),
      utf8.encode('{}'),
    ]) {
      expect(() => parseGtfsRealtime(bytes, _fixed, now: _now), throwsFormatException);
    }
    for (final header in <_Row>[
      {'timestamp': null},
      {'timestamp': _seconds(_now) - 91},
      {'timestamp': _seconds(_now) + 6},
      {'timestamp': _now.millisecondsSinceEpoch},
      {'incrementality': 'DIFFERENTIAL'},
      {'incrementality': 1},
      {'feedVersion': '002'},
      {'gtfsRealtimeVersion': '1.0'},
      {'gtfs_realtime_version': '2.0'},
    ]) {
      expect(() => _read([_vehicle()], header: header), throwsFormatException, reason: '$header');
    }
    expect(() => _read([_vehicle(), _vehicle()]), throwsFormatException);
    expect(_read([]).hasFreshData(_now), isFalse);
  });

  test('skips invalid vehicle locations, mismatched descriptors and contradictory vehicles', () {
    for (final coords in [(0, 0), (91, 88), (22, -181), (22.51, null), ('22.51', 88.305), (19.1, 72.8)]) {
      final bad = _vehicle(
        extra: {
          'position': {'latitude': coords.$1, 'longitude': coords.$2},
        },
      );
      expect(_read([bad]).matchedTrips, 0);
      expect(_read([bad, _update()]).predictionCount, 1);
    }
    for (final changes in <_Row>[
      {'startDate': null},
      {'startDate': '20261225'},
      {'startDate': '20261223'},
      {'startDate': '20261232'},
      {'startDate': '20270101'},
      {'startTime': '23:58:59'},
      {'tripId': 'other'},
      {'routeId': 'other'},
      {'scheduleRelationship': 'DUPLICATED'},
      {'scheduleRelationship': 'UNSCHEDULED'},
    ]) {
      final trip = {..._trip, ...changes};
      expect(
        _read([_vehicle(trip: trip), _update(trip: trip)]).matchedTrips,
        0,
        reason: '$trip',
      );
    }
    expect(_read([_vehicle(), _vehicle(id: 'other')]).matchedTrips, 0);
    expect(
      _read([
        _vehicle(
          extra: {
            'vehicle': {'id': 'one'},
          },
        ),
        _update(
          extra: {
            'vehicle': {'id': 'two'},
          },
        ),
      ]).matchedTrips,
      0,
    );
    expect(
      _read([
        _vehicle(extra: {'stopId': '001', 'currentStopSequence': 20}),
      ]).vehicleCount,
      0,
    );
  });

  test('invalid or ambiguous stop events are excluded from the verification count', () {
    for (final stops in <List<_Row>>[
      [],
      [{}],
      [
        {..._first, 'stopSequence': 1},
      ],
      [
        {..._first, 'stopId': '1'},
      ],
      [
        {
          ..._first,
          'departure': {'time': 42},
        },
      ],
      [
        {
          ..._first,
          'departure': {'delay': 21601},
        },
      ],
      [
        {..._first, 'scheduleRelationship': 'NO_DATA'},
      ],
      [_first, _first],
      [
        {
          'stopSequence': 20,
          'arrival': {'delay': 0},
        },
        _first,
      ],
      [
        _first,
        {
          'stopSequence': 20,
          'arrival': {'delay': -900},
        },
      ],
    ]) {
      expect(_read([_update(stops: stops)]).matchedTrips, 0, reason: '$stops');
    }
    final known = _read([
      _update(
        stops: [
          {
            'stopSequence': 20,
            'arrival': {'delay': 0},
          },
        ],
      ),
    ]);
    expect(_lookup(known), isNull);
    expect(_lookup(known, index: 1, arrival: true)!.delaySeconds, 0);
  });

  test('headway trips require explicit date, in-window start, relationship and absolute predictions', () {
    final predicted = _morning.add(const Duration(minutes: 1));
    GtfsRealtime read(_Row trip, _Row event) => _read(
      [
        _update(
          trip: trip,
          stamp: _morning,
          stops: [
            {'stopSequence': 10, 'scheduleRelationship': 'UNSCHEDULED', 'departure': event},
          ],
        ),
      ],
      feed: _headway,
      now: _morning,
    );
    final event = {'time': _seconds(predicted)};
    final data = read(_run, event);
    final exact = _lookup(data, start: 36000, now: _morning)!;
    expect(exact.predictedTime!.toUtc(), predicted);
    expect(exact.delaySeconds, isNull);
    expect(_lookup(data, start: 36000, now: _morning, estimated: true), isNull);
    expect(_lookup(data, start: 36000, now: _morning, index: 1), isNull);
    expect(_lookup(data, start: 36001, now: _morning), isNull);
    expect(read(_run, {'delay': 10}).predictionCount, 0);
    for (final fields in <_Row>[
      {'startDate': null},
      {'startTime': null},
      {'startTime': '05:59:59'},
      {'startTime': '12:00:00'},
      {'scheduleRelationship': 'SCHEDULED'},
    ]) {
      expect(read({..._run, ...fields}, event).matchedTrips, 0);
    }
  });

  test('scheduled frequencies must align exactly with the departure grid', () {
    final grid = parseGtfs(
      gtfsSample(overrides: {'frequencies': gtfsTables['frequencies']!.replaceAll(',0\n', ',1\n')}),
    );
    for (final time in ['10:00:00', '10:00:01']) {
      final vehicle = _vehicle(stamp: _morning, trip: {..._trip, 'startTime': time});
      final data = _read([vehicle], feed: grid, now: _morning);
      expect(data.vehicleCount, time == '10:00:00' ? 1 : 0);
    }
  });

  test('nearby headway runs exclude stale, canceled and already departed instances', () {
    final data = _read(
      [
        _vehicle(stamp: _morning, trip: _run),
        _vehicle(
          id: 'b',
          stamp: _morning,
          trip: {..._run, 'startTime': '09:55:00'},
          extra: {'currentStopSequence': 20},
        ),
        _update(
          stamp: _morning,
          trip: {..._run, 'startTime': '09:59:00'},
          stops: [
            {
              'stopSequence': 10,
              'scheduleRelationship': 3,
              'departure': {'time': _seconds(_morning) - 1},
            },
          ],
        ),
        {
          ..._update(stamp: _morning, trip: {..._run, 'startTime': '10:05:00', 'scheduleRelationship': 3}),
          'id': 'c',
        },
      ],
      feed: _headway,
      now: _morning,
    );
    final runs = data.nearbyRuns(tripId: '01', serviceDate: 20261228, stopIndex: 0, now: _morning);
    expect(runs.single.startTime, 36000);
    expect(runs.single.status.lat, 22.51);
    expect(data.nearbyRuns(tripId: '01', serviceDate: 20261229, stopIndex: 0, now: _morning), isEmpty);
    expect(
      data.nearbyRuns(
        tripId: '01',
        serviceDate: 20261228,
        stopIndex: 0,
        now: _morning.add(const Duration(seconds: 91)),
      ),
      isEmpty,
    );
  });
}
