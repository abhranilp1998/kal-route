import 'dart:convert';

import 'package:commute_planner/core/api/loko_client.dart';
import 'package:commute_planner/core/api/train_report.dart';
import 'package:commute_planner/features/route/ui/train_status.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/intl.dart';

typedef _Json = Map<String, dynamic>;
const _ist = Duration(hours: 5, minutes: 30);
final _at = DateTime.utc(2026, 12, 25, 18, 26); // 23:56 IST
TrainQuery _query(DateTime now) => TrainQuery(
  number: '37557',
  serviceDate: DateFormat('yyyy-MM-dd').format(now.add(_ist)),
  origin: 'NH',
  terminus: 'BDC',
  board: 'NH',
  alight: 'BDC',
  departAt: now.add(const Duration(minutes: 2)),
  arriveAt: now.add(const Duration(minutes: 26)),
);

_Json _row(DateTime now) {
  final q = _query(now);
  return {
    'number': q.number,
    'from_code': 'NH',
    'to_code': 'BDC',
    'from_stop': {'stn_code': 'NH', 'platform': '7'},
    'live_data': <String, dynamic>{
      'train_no': q.number,
      'cancelled': false,
      'arrived': false,
      'diverted': false,
      'departed': false,
      'startDate': DateFormat('dd MMM yyyy', 'en_US').format(now.add(_ist)),
      'last_update_isodate': now.toIso8601String(),
      'scheduled_departure': q.departAt.toIso8601String(),
      'actDep': DateFormat('HH:mm, dd MMM', 'en_US').format(q.departAt.add(_ist).add(const Duration(minutes: 4))),
      'delay_in_departure': '00:04',
      'platform': '2a',
    },
  };
}

_Json _answer(List<_Json> rows) => {
  'station': {'code': 'NH'},
  'trains': rows,
};
http.Response _response(_Json body) => http.Response(jsonEncode(body), 200);

Future<StationCall> _check({_Json? data, _Json? overrides, _Json? fields, DateTime? now}) async {
  final at = now ?? _at;
  final row = _row(at)..addAll(fields ?? {});
  (row['live_data'] as _Json).addAll(overrides ?? {});
  final client = LokoClient(
    clock: () => at,
    httpClient: MockClient((request) async {
      expect(request.url.toString(), 'https://lokox.devh.in/api/v1/station/live');
      expect(request.method, 'POST');
      expect(request.followRedirects, isFalse);
      expect(jsonDecode(request.body), {'station': 'NH', 'hrs': 3});
      return _response(data ?? _answer([row]));
    }),
  );
  addTearDown(client.close);
  return client.checkStation(_query(at));
}

void main() {
  test('matches origin day across midnight and only trusts the reported platform', () async {
    final c = await _check();
    expect(c.platform, '2A');
    expect(c.state, StationState.due);
    expect(c.expectedDeparture, DateTime.utc(2026, 12, 25, 18, 32));
    expect(c.freshAt(_at.add(const Duration(seconds: 89))), isTrue);
    expect(c.freshAt(_at.add(const Duration(seconds: 90))), isFalse);
    expect((await _check(now: DateTime.utc(2026, 12, 2, 0))).platform, '2A');
    for (final value in [null, '0', '2/3', '--', 'X', '2?']) {
      expect((await _check(overrides: {'platform': value})).platform, isNull);
    }
  });
  test('requires a unique run, verified endpoint, station, service date and instant', () async {
    final mismatch = throwsA(isA<BoardMismatch>());
    await expectLater(_check(data: _answer([])), throwsA(TrainProblem.unavailable));
    await expectLater(_check(data: _answer([_row(_at)..['live_data'] = null])), throwsA(BoardMismatch.noObservation));
    await expectLater(_check(data: _answer([_row(_at)])..['station'] = {'code': 'SDAH'}), mismatch);
    for (final fields in [
      {'from_code': 'HWH'},
      {'to_code': 'SDAH'},
      {
        'from_stop': {'stn_code': 'HWH'},
      },
    ]) {
      await expectLater(_check(fields: fields), mismatch);
    }
    for (final fields in [
      {'startDate': '24 Dec 2026'},
      {'train_no': '34567'},
      {'scheduled_departure': _at.toIso8601String()},
    ]) {
      await expectLater(_check(overrides: fields), mismatch);
    }
    await expectLater(_check(overrides: {'scheduled_departure': '2026-12-25T23:58:00'}), throwsA(TrainProblem.invalid));
    await expectLater(_check(overrides: {'cancelled': null}), throwsA(TrainProblem.invalid));
  });
  test('repeated boarding listings must agree on the same run, even across midnight', () async {
    final tomorrow = _row(_at.add(const Duration(days: 1)));
    final earlier = _row(_at);
    (earlier['live_data'] as _Json)['last_update_isodate'] = _at
        .subtract(const Duration(seconds: 10))
        .toIso8601String();
    final rows = [tomorrow, earlier, _row(_at), _row(_at), _row(_at)..['live_data'] = null];
    for (final ordered in [rows, rows.reversed.toList()]) {
      final call = await _check(data: _answer(ordered));
      expect(call.platform, '2A');
      expect(call.observedAt, _at);
    }
    for (final field in [
      {'platform': '1'},
      {'cancelled': true},
      {'departed': true},
      {'actDep': '00:04, 26 Dec'},
    ]) {
      final different = _row(_at);
      (different['live_data'] as _Json).addAll(field);
      await expectLater(_check(data: _answer([_row(_at), different])), throwsA(BoardMismatch.duplicate));
    }
  });
  test('rejects stale, future, undated or unzoned timestamps', () async {
    for (final seconds in [-90, 6]) {
      await expectLater(
        _check(overrides: {'last_update_isodate': _at.add(Duration(seconds: seconds)).toIso8601String()}),
        throwsA(TrainProblem.stale),
      );
    }
    for (final value in [null, '23:56', '2026-12-25T23:56:00']) {
      await expectLater(_check(overrides: {'last_update_isodate': value}), throwsA(TrainProblem.invalid));
    }
  });
  test('unconfirmed times cannot suggest on-time service or a delay', () async {
    for (final value in [null, '00:00', '01:60', '00:03', '24:04', 4]) {
      expect((await _check(overrides: {'delay_in_departure': value})).expectedDeparture, isNull);
    }
    expect((await _check(overrides: {'actDep': '00:02, 25 Dec'})).expectedDeparture, isNull);
  });
  test('cancelled, diverted, departed and partial calls give no platform or estimate', () async {
    for (final (flag, state) in [
      ('cancelled', StationState.cancelled),
      ('diverted', StationState.diverted),
      ('departed', StationState.departed),
      ('partially_cancelled', StationState.partial),
    ]) {
      final call = await _check(overrides: {flag: true});
      expect(call.state, state);
      expect(call.platform, isNull);
      expect(call.expectedDeparture, isNull);
    }
  });
  test('train conflict needs a fresh report and comparable fields', () async {
    final call = await _check();
    TrainReport train({String? platform, TrainState state = TrainState.running, int age = 0}) => TrainReport(
      state: state,
      observedAt: _at.subtract(Duration(seconds: age)),
      fetchedAt: _at,
      boardPlatform: platform,
    );
    expect(call.conflictsWith(train(platform: '1'), _at), isTrue);
    expect(call.conflictsWith(train(platform: '2A'), _at), isFalse);
    expect(call.conflictsWith(train(state: TrainState.ended), _at), isTrue);
    expect(call.conflictsWith(train(state: TrainState.cancelled), _at), isTrue);
    expect(call.conflictsWith(train(platform: '1', age: 90), _at), isFalse);
    expect(call.conflictsWith(train(), _at), isFalse);
  });
  test('future board outside three hours stays local and throttling is shared across actions', () async {
    var requests = 0;
    final client = LokoClient(
      clock: () => _at,
      httpClient: MockClient((request) async {
        requests++;
        return http.Response('', 429);
      }),
    );
    addTearDown(client.close);
    await expectLater(
      client.checkStation(_query(_at.add(const Duration(hours: 3)))),
      throwsA(TrainProblem.unavailable),
    );
    expect(requests, 0);
    await expectLater(client.checkStation(_query(_at)), throwsA(TrainProblem.limited));
    await expectLater(client.check(_query(_at)), throwsA(TrainProblem.limited));
    expect(requests, 1);
  });
  for (final conflict in [true, false]) {
    testWidgets('narrow station sheet is tap-only, hides conflicting advice $conflict', (tester) async {
      tester.view.physicalSize = const Size(320, 560);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final now = DateTime.now().toUtc();
      var calls = 0;
      final client = LokoClient(
        clock: () => now,
        httpClient: MockClient((request) async {
          calls++;
          return _response(_answer([_row(now)]));
        }),
      );
      addTearDown(client.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StationBoardButton(
              query: _query(now),
              client: client,
              train: conflict
                  ? TrainReport(state: TrainState.running, observedAt: now, fetchedAt: now, boardPlatform: '5')
                  : null,
            ),
          ),
        ),
      );
      expect(calls, 0);
      await tester.tap(find.text('Check NH departures with Loko'));
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.text('Train data by Loko'), findsOneWidget);
      expect(find.textContaining('reports disagree'), conflict ? findsOneWidget : findsNothing);
      expect(find.textContaining('Reported platform 2A'), conflict ? findsNothing : findsOneWidget);
      expect(find.textContaining('4 min late'), conflict ? findsNothing : findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(calls, 1);
    });
  }
}
