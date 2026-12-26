import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:commute_planner/core/api/loko_client.dart';
import 'package:commute_planner/core/api/train_report.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Synthetic records only. The keyless API is for rider actions, never CI.
typedef _Json = Map<String, dynamic>;
final _now = DateTime.utc(2026, 12, 25, 5, 9); // 10:39 IST
final _depart = DateTime.utc(2026, 12, 25, 5, 11);
final _arrive = DateTime.utc(2026, 12, 25, 5, 15);
int _epoch(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;

TrainQuery _query({
  String number = '38305',
  String day = '2026-12-25',
  String board = 'PDPK',
  DateTime? depart,
  DateTime? arrive,
}) => TrainQuery(
  number: number,
  serviceDate: day,
  origin: 'SHM',
  terminus: 'MCA',
  board: board,
  alight: 'SRC',
  departAt: depart ?? _depart,
  arriveAt: arrive ?? _arrive,
);

_Json _fixture() => {
  'start_date': '25-12-2026',
  'running_status': 'running',
  'source_station': 'SHM',
  'destination_station': 'MCA',
  'eta': true,
  'delay': 3,
  'curStn': 'SHM',
  'lastUpdateIsoDate': '2026-12-25T10:39:00+05:30',
  'days_schedule': <_Json>[
    {'station_code': 'SHM', 'stops': true, 'departed': true},
    {
      'station_code': 'PDPK',
      'stops': true,
      'departed': false,
      'sch_departure_tm': _epoch(_depart),
      'actual_departure_tm': _epoch(_depart) + 120,
      'platform': '2a',
    },
    {'station_code': 'PASS', 'stops': false},
    {
      'station_code': 'SRC',
      'stops': true,
      'sch_arrival_tm': _epoch(_arrive),
      'actual_arrival_tm': _epoch(_arrive) + 60,
      'platform': 4,
    },
    {'station_code': 'MCA', 'stops': true},
  ],
};

List<_Json> _rows(_Json data) => data['days_schedule'] as List<_Json>;
Matcher _problem(TrainProblem issue) => throwsA(equals(issue));

// The timetable ends at SRC while the provider covers the rest of the run to MCA.
final _origin = _depart.subtract(const Duration(minutes: 6));
final _onward = _arrive.add(const Duration(minutes: 1));

TrainQuery _clipped({
  bool inbound = false,
  String boundary = 'SRC',
  bool originKnown = true,
  bool edgeKnown = true,
  bool onwardKnown = true,
  DateTime? onward,
  DateTime? edgeArrival,
}) => TrainQuery(
  number: '38305',
  serviceDate: '2026-12-25',
  origin: 'SHM',
  terminus: boundary,
  board: 'PDPK',
  alight: 'SRC',
  departAt: _depart,
  arriveAt: _arrive,
  startsBeforeFeed: inbound,
  originDeparture: originKnown ? _origin : null,
  coveredEndArrival: edgeKnown ? edgeArrival ?? _arrive : null,
  continuesAt: onwardKnown ? onward ?? _onward : null,
);

_Json _throughService() {
  final data = _fixture()..['train_number'] = '38305';
  final rows = _rows(data);
  rows.first['sch_departure_tm'] = _epoch(_origin);
  rows[3]['sch_departure_tm'] = _epoch(_onward);
  rows.last.addAll({'sch_arrival_tm': _epoch(_onward) + 3600, 'platform': '8'});
  return data;
}

void main() {
  late DateTime now;
  late int requests;
  setUp(() {
    now = _now;
    requests = 0;
  });

  LokoClient mock(Future<http.Response> Function(http.Request request) answer, {Duration? timeout}) {
    final client = LokoClient(
      clock: () => now,
      timeout: timeout ?? const Duration(seconds: 1),
      httpClient: MockClient((r) async {
        requests++;
        return answer(r);
      }),
    );
    addTearDown(client.close);
    return client;
  }

  Future<TrainReport> check(_Json data, [TrainQuery? query]) =>
      mock((_) async => http.Response(jsonEncode(data), 200)).check(query ?? _query());

  test('only an explicit check sends a number and origin date, preserving leading zeroes', () async {
    final client = mock((r) async {
      expect(r.method, 'POST');
      expect(r.url.toString(), 'https://lokox.devh.in/api/v1/train/live/status');
      expect(r.headers['Content-Type'], 'application/json');
      expect(r.headers['Origin'], kIsWeb ? null : 'https://com.abhranil.commute_planner');
      expect(r.headers.keys.where((h) => h.toLowerCase().contains('key')), isEmpty);
      expect(jsonDecode(r.body), {'train_number': '08305', 'date': '2026-12-25'});
      return http.Response(jsonEncode(_fixture()), 200);
    });
    expect(requests, 0);
    final report = await client.check(_query(number: '08305'));
    expect(requests, 1);
    expect(report.state, TrainState.running);
    expect(report.observedAt, now);
    expect(report.fetchedAt, now);
    expect(report.currentStation, 'SHM');
    expect(report.delayMinutes, 3);
    expect(report.boardPlatform, '2A');
    expect(report.alightPlatform, '4');
    expect(report.expectedDeparture, _depart.add(const Duration(minutes: 2)));
    expect(report.expectedArrival, _arrive.add(const Duration(minutes: 1)));
  });

  test('only valid reported points from running trains are eligible for the station check', () async {
    final data = _fixture()..addAll({'lat': 22.55, 'lng': 88.3});
    expect((await check(data)).position, (lat: 22.55, lng: 88.3));
    expect((await check({...data, 'lng': 181})).position, isNull);
    expect((await check({...data, 'lat': '22.55'})).position, isNull);
    expect((await check({...data, 'running_status': 'end'})).position, isNull);
  });

  test('bad inputs, unavailable service days and a closed client send nothing', () async {
    final client = mock((_) async => fail('unexpected request'));
    for (final query in [
      _query(number: '9999'),
      _query(number: '38305/'),
      _query(day: '2026-02-29'),
      _query(day: '2026-12-26'),
      _query(board: 'SRC'),
      _query(board: '???'),
      _query(arrive: _depart),
    ]) {
      await expectLater(client.check(query), _problem(TrainProblem.invalid));
    }
    for (final outside in [DateTime.utc(2026, 12, 24, 18, 29, 59), DateTime.utc(2026, 12, 26, 18, 30)]) {
      now = outside;
      await expectLater(client.check(_query()), _problem(TrainProblem.unavailable));
    }
    now = _now;
    client.close();
    await expectLater(client.check(_query()), _problem(TrainProblem.unavailable));
    expect(requests, 0);
  });

  test('the origin day stays fixed when a local train crosses Kolkata midnight', () async {
    final depart = DateTime.utc(2026, 12, 25, 18, 21);
    final arrive = DateTime.utc(2026, 12, 25, 18, 45);
    now = DateTime.utc(2026, 12, 25, 18, 31);
    final data = _fixture()..['lastUpdateIsoDate'] = '2026-12-26T00:01:00+05:30';
    _rows(data)[1].addAll({'sch_departure_tm': _epoch(depart), 'departed': true});
    _rows(data)[3].addAll({'sch_arrival_tm': _epoch(arrive), 'actual_arrival_tm': _epoch(arrive) + 90});
    final report = await check(data, _query(depart: depart, arrive: arrive));
    expect(report.boardPassed, isTrue);
    expect(report.boardPlatform, isNull);
    expect(report.expectedDeparture, isNull);
    expect(report.expectedArrival, arrive.add(const Duration(seconds: 90)));
  });

  test('echoed fields, run endpoints and ordered stopping stations have to agree', () async {
    for (final change in [
      {'start_date': '24-12-2026'},
      {'train_number': '99999'},
      {'source_station': 'HWH'},
      {'destination_station': 'BDC'},
    ]) {
      await expectLater(check(_fixture()..addAll(change)), _problem(TrainProblem.mismatch));
    }
    final rows = _rows(_fixture());
    for (final calls in [
      rows.sublist(1),
      rows.sublist(0, 4),
      [rows.first, rows[3], rows[1], rows.last],
      [rows.first, rows[1], ...rows.skip(1)],
      [rows.first, ...rows.skip(2)],
      [
        rows.first,
        {...rows[1], 'sch_arrival_tm': _epoch(_depart) + 60},
        ...rows.skip(2),
      ],
      [
        ...rows.take(3),
        {...rows[3], 'sch_departure_tm': _epoch(_arrive) - 60},
        rows.last,
      ],
      [
        rows.first,
        {...rows[1], 'stops': false},
        ...rows.skip(2),
      ],
      [
        rows.first,
        {...rows[1], 'sch_departure_tm': _epoch(_depart) + 60},
        ...rows.skip(2),
      ],
      [
        ...rows.take(3),
        {...rows[3], 'sch_arrival_tm': _epoch(_arrive) * 1000},
        rows.last,
      ],
    ]) {
      await expectLater(check(_fixture()..['days_schedule'] = calls), _problem(TrainProblem.mismatch));
    }
    await expectLater(check(_fixture()..['days_schedule'] = [null]), _problem(TrainProblem.invalid));
    await expectLater(check(_fixture()..['days_schedule'] = []), _problem(TrainProblem.unavailable));
  });

  group('timetable ending before the real terminus', () {
    test('the boundary can be the exit, with only that station’s platform and forecast', () async {
      final report = await check(_throughService(), _clipped());
      expect(report.state, TrainState.running);
      expect(report.currentStation, 'SHM');
      expect(report.delayMinutes, 3);
      expect(report.boardPlatform, '2A');
      expect(report.alightPlatform, '4');
      expect(report.expectedArrival, _arrive.add(const Duration(minutes: 1)));
      expect(requests, 1);
    });

    test('an earlier exit still needs one stopping boundary after that exit', () async {
      final data = _throughService();
      final rows = _rows(data);
      final edge = _onward.add(const Duration(minutes: 8));
      final next = edge.add(const Duration(minutes: 1));
      final query = _clipped(boundary: 'ADL', edgeArrival: edge, onward: next);
      final stop = <String, dynamic>{
        'station_code': 'ADL',
        'stops': true,
        'platform': '9',
        'sch_arrival_tm': _epoch(edge),
        'sch_departure_tm': _epoch(next),
      };
      rows.insert(4, stop);
      expect((await check(data, query)).alightPlatform, '4');
      for (final calls in [
        [...rows.take(4), rows.last],
        [
          ...rows.take(4),
          {...stop, 'stops': false},
          rows.last,
        ],
        [...rows.take(4), stop, stop, rows.last],
        [...rows.take(3), stop, rows[3], rows.last],
      ]) {
        await expectLater(check({...data, 'days_schedule': calls}, query), _problem(TrainProblem.mismatch));
      }
    });

    test('a cached outbound result cannot authorize missing proof or an inbound run', () async {
      final client = mock((_) async => http.Response(jsonEncode(_throughService()), 200));
      await client.check(_clipped());
      await expectLater(client.check(_clipped(inbound: true)), _problem(TrainProblem.mismatch));
      expect(requests, 1, reason: 'An unknown origin date must be rejected before sending any request.');
      for (final query in [_clipped(originKnown: false), _clipped(edgeKnown: false), _clipped(onwardKnown: false)]) {
        await expectLater(client.check(query), _problem(TrainProblem.mismatch));
      }
    });

    test('a through run must match the original day, train and both provider endpoints', () async {
      for (final change in [
        {'start_date': '24-12-2026'},
        {'train_number': '99999'},
        {'source_station': null},
        {'source_station': 'HWH'},
        {'destination_station': null},
        {'destination_station': 'ADL'},
      ]) {
        await expectLater(check(_throughService()..addAll(change), _clipped()), _problem(TrainProblem.mismatch));
      }
      final cut = _throughService()..['destination_station'] = 'SRC';
      _rows(cut).removeLast();
      await expectLater(check(cut, _clipped()), _problem(TrainProblem.mismatch));
    });

    test('the origin, boundary arrival and onward times must agree exactly and in order', () async {
      for (final (index, field, value) in <(int, String, Object?)>[
        (0, 'sch_departure_tm', null),
        (0, 'sch_departure_tm', _epoch(_origin) + 60),
        if (!kIsWeb) (0, 'sch_departure_tm', _epoch(_origin).toDouble()),
        (3, 'sch_arrival_tm', _epoch(_arrive) - 60),
        (3, 'sch_departure_tm', null),
        (3, 'sch_departure_tm', _epoch(_onward) + 60),
        (4, 'sch_arrival_tm', null),
        (4, 'sch_arrival_tm', _epoch(_onward)),
        (4, 'sch_arrival_tm', _epoch(DateTime.utc(2026, 12, 26, 18, 30))), // 48:00 IST
        (4, 'sch_arrival_tm', _epoch(_onward) * 1000),
      ]) {
        final data = _throughService();
        _rows(data)[index][field] = value;
        await expectLater(
          check(data, _clipped()),
          _problem(TrainProblem.mismatch),
          reason: 'Row $index · $field = $value',
        );
      }
      final noDwell = _throughService();
      _rows(noDwell)[3]['sch_departure_tm'] = _epoch(_arrive);
      await expectLater(check(noDwell, _clipped(onward: _arrive)), _problem(TrainProblem.mismatch));
    });

    test('a stale report cannot skip validation of the feed boundary', () async {
      final data = _throughService()
        ..['lastUpdateIsoDate'] = now.subtract(const Duration(minutes: 5)).toIso8601String();
      await expectLater(check(data, _clipped()), throwsA(isA<LastLokoObservation>()));
      _rows(data)[3].remove('sch_departure_tm');
      await expectLater(check(data, _clipped()), _problem(TrainProblem.mismatch));
    });

    test('even a cancellation requires the full through route to establish identity', () async {
      final data = _throughService()..['running_status'] = 'cancelled';
      final report = await check(data, _clipped());
      expect(report.state, TrainState.cancelled);
      expect(report.delayMinutes, isNull);
      expect(report.alightPlatform, isNull);
      expect(report.expectedArrival, isNull);
      data.remove('days_schedule');
      await expectLater(check(data, _clipped()), _problem(TrainProblem.unavailable));
      data['destination_station'] = 'SRC';
      await expectLater(check(data, _clipped()), _problem(TrainProblem.unavailable));
    });
  });

  test('source age and skew use the provider timestamp, never the response receipt', () async {
    for (final seconds in [-901, -900, -899, -91, -90, -89, 5, 6]) {
      final stamp = now.add(Duration(seconds: seconds));
      final result = check(_fixture()..['lastUpdateIsoDate'] = stamp.toIso8601String());
      if (seconds <= -900 || seconds > 5) {
        await expectLater(result, _problem(TrainProblem.stale));
      } else if (seconds <= -90) {
        await expectLater(
          result,
          throwsA(
            isA<LastLokoObservation>()
                .having((h) => h.at, 'observed', stamp)
                .having((h) => h.fetchedAt, 'retrieved', now)
                .having((h) => h.station, 'matched station', 'SHM')
                .having((h) => h.delayMinutes, 'delay then', 3)
                .having((h) => h.visibleAt(stamp.add(const Duration(minutes: 15))), 'discarded', false),
          ),
        );
      } else {
        expect((await result).observedAt, stamp);
      }
    }
    for (final value in [null, '', '2026-12-25T10:39:00', '2026-12-25T25:39:00+05:30', '2026-11-55T05:09:00Z', 5]) {
      await expectLater(check(_fixture()..['lastUpdateIsoDate'] = value), _problem(TrainProblem.invalid));
    }
  });

  test('older records require a matching run and a known station on a running train', () async {
    final old = _fixture()..['lastUpdateIsoDate'] = now.subtract(const Duration(minutes: 5)).toIso8601String();
    for (final change in [
      {'running_status': 'cancelled'},
      {'running_status': 'end'},
      {'running_status': 'not_started', 'curStn': null},
      {'partially_cancelled': true},
      {'diverted': true},
      {'curStn': 'UNKNOWN'},
      {'curStn': null},
    ]) {
      await expectLater(check({...old, ...change}), _problem(TrainProblem.stale));
    }
    await expectLater(check({...old, 'train_number': '99999'}), _problem(TrainProblem.mismatch));
    await expectLater(check({...old, 'start_date': '24-12-2026'}), _problem(TrainProblem.mismatch));
    _rows(old)[1]['sch_departure_tm'] = _epoch(_depart) + 60;
    await expectLater(check(old), _problem(TrainProblem.mismatch));
  });

  test('unchanged schedule rows do not masquerade as independent predictions', () async {
    final data = _fixture();
    _rows(data)[1]['actual_departure_tm'] = _epoch(_depart);
    _rows(data)[3]['actual_arrival_tm'] = _epoch(_arrive);
    final report = await check(data);
    expect(report.expectedDeparture, isNull);
    expect(report.expectedArrival, isNull);
    expect(report.delayMinutes, 3);
    expect(report.alightPlatform, '4');
  });

  test('a cancelled service needs exact identity even when all its calls are absent', () async {
    final data = _fixture()..['running_status'] = 'cancelled';
    final report = await check(data);
    expect(report.state, TrainState.cancelled);
    expect(report.delayMinutes, isNull);
    expect(report.currentStation, isNull);
    expect(report.boardPlatform, isNull);
    expect(report.expectedArrival, isNull);
    data.remove('days_schedule');
    await expectLater(check(data), _problem(TrainProblem.unavailable));
    data['train_number'] = '38305';
    expect((await check(data)).state, TrainState.cancelled);
    data.remove('source_station');
    await expectLater(check(data), _problem(TrainProblem.unavailable));
  });

  test('partial disruption, diversion, ended and pre-departure states have no running projections', () async {
    for (final (key, value, expected) in [
      ('partially_cancelled', true, TrainState.partial),
      ('diverted', true, TrainState.diverted),
      ('running_status', 'end', TrainState.ended),
      ('running_status', 'not_started', TrainState.notStarted),
    ]) {
      final report = await check(_fixture()..[key] = value);
      expect(report.state, expected);
      expect(report.delayMinutes, isNull);
      expect(report.expectedDeparture, isNull);
      expect(report.expectedArrival, isNull);
      expect(report.boardPassed, expected == TrainState.ended);
      expect(report.alightPassed, expected == TrainState.ended);
    }
    for (final patch in [
      {'running status': 'cancelled'},
      {'running_status': 'unknown'},
      {'cancelled': true},
    ]) {
      await expectLater(check(_fixture()..addAll(patch)), _problem(TrainProblem.invalid));
    }
  });

  test('delay is distinct from both stop times, zero and early are preserved', () async {
    for (final value in [0, -3, 18, null, '0', true, 99999]) {
      final report = await check(
        _fixture()..addAll({
          'delay': value,
          'eta': false,
          'curStn': {'name': 'invalid'},
        }),
      );
      expect(report.delayMinutes, value is int && value < 99999 ? value : null);
      expect(report.expectedDeparture, isNull);
      expect(report.expectedArrival, isNull);
      expect(report.currentStation, isNull);
    }
  });

  test('unknown, ambiguous, unsafe or passed platforms are suppressed', () async {
    for (final value in [null, '0', 0, '5;9', '-1', 'TBD', '<script>', true, '']) {
      final data = _fixture();
      _rows(data)[1]['platform'] = value;
      expect((await check(data)).boardPlatform, isNull);
    }
    final data = _fixture();
    _rows(data)[3]['departed'] = true;
    await expectLater(check(data), _problem(TrainProblem.invalid));
    _rows(data)[1]['departed'] = true;
    final passed = await check(data);
    expect(passed.alightPlatform, isNull);
    expect(passed.boardPlatform, isNull);
    expect(passed.expectedArrival, isNull);
  });

  test('stale or implausible stop predictions do not borrow a fresh observation', () async {
    final data = _fixture();
    final board = _rows(data)[1], alight = _rows(data)[3];
    board['updated_at'] = now.subtract(const Duration(seconds: 90)).toIso8601String();
    alight['actual_arrival_tm'] = _epoch(now) - 1;
    var report = await check(data);
    expect(report.expectedDeparture, isNull);
    expect(report.expectedArrival, isNull);
    final older = now.subtract(const Duration(seconds: 45));
    board['updated_at'] = older.toIso8601String();
    report = await check(data);
    expect(report.observedAt, now);
    expect(report.expiresAt, older.add(const Duration(seconds: 90)));
    expect(report.expectedDeparture, isNotNull);
    alight['actual_arrival_tm'] = _epoch(_depart);
    await expectLater(check(data), _problem(TrainProblem.invalid));
  });

  test('simultaneous lookups share a request, with independent per-leg matching and a one-minute cache', () async {
    final answer = Completer<http.Response>();
    final client = mock((_) => answer.future);
    final first = client.check(_query());
    final mismatch = expectLater(client.check(_query(board: 'OTHER')), _problem(TrainProblem.mismatch));
    final same = client.check(_query());
    answer.complete(http.Response(jsonEncode(_fixture()), 200));
    await mismatch;
    expect((await first).delayMinutes, (await same).delayMinutes);
    now = _now.add(const Duration(seconds: 59));
    expect((await client.check(_query())).fetchedAt, _now);
    expect(requests, 1);
    now = _now.add(const Duration(minutes: 1));
    expect((await client.check(_query())).fetchedAt, now);
    expect(requests, 2);
  });

  test('a stale cached observation cannot reappear, and no automatic retry is issued', () async {
    final data = _fixture()..['lastUpdateIsoDate'] = now.subtract(const Duration(seconds: 80)).toIso8601String();
    final client = mock((_) async => http.Response(jsonEncode(data), 200));
    await client.check(_query());
    now = now.add(const Duration(seconds: 11));
    expect(requests, 1);
    await expectLater(client.check(_query()), throwsA(isA<LastLokoObservation>()));
    expect(requests, 2);
  });

  test('explicit taps respect four requests per second and provider retry-after', () async {
    final client = mock((_) async => http.Response('down', 503));
    for (var n = 0; n < 4; n++) {
      await expectLater(client.check(_query()), _problem(TrainProblem.unavailable));
    }
    await expectLater(client.check(_query()), _problem(TrainProblem.limited));
    expect(requests, 4);
    now = now.add(const Duration(seconds: 1));
    await expectLater(client.check(_query()), _problem(TrainProblem.unavailable));
    expect(requests, 5);
    final limited = mock((_) async => http.Response('busy', 429, headers: {'retry-after': '10'}));
    await expectLater(limited.check(_query()), _problem(TrainProblem.limited));
    now = now.add(const Duration(seconds: 9));
    await expectLater(limited.check(_query()), _problem(TrainProblem.limited));
    expect(requests, 6);
    now = now.add(const Duration(seconds: 1));
    await expectLater(limited.check(_query()), _problem(TrainProblem.limited));
    expect(requests, 7);
  });

  test('plain text denials, HTTP statuses, timeout and connection failures have actionable categories', () async {
    for (final code in [200, 401, 403, 302, 404, 503]) {
      final client = mock((_) async => http.Response('  Have a nice day! PRIVATE', code));
      await expectLater(
        client.check(_query()),
        _problem([200, 401, 403].contains(code) ? TrainProblem.denied : TrainProblem.unavailable),
      );
    }
    final offline = mock((_) async => throw http.ClientException('PRIVATE'));
    await expectLater(offline.check(_query()), _problem(TrainProblem.offline));
    final stalled = mock((_) => Completer<http.Response>().future, timeout: const Duration(milliseconds: 5));
    await expectLater(stalled.check(_query()), _problem(TrainProblem.offline));
  });

  test('malformed, oversized and non-JSON responses never reach the UI', () async {
    for (final raw in [
      utf8.encode('<html>'),
      utf8.encode('[]'),
      Uint8List.fromList([255]),
      Uint8List(8 * 1024 * 1024 + 1),
    ]) {
      final client = mock((_) async => http.Response.bytes(raw, 200));
      await expectLater(client.check(_query()), _problem(TrainProblem.invalid));
    }
  });
}
