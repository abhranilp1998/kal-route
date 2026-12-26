import 'dart:async';
import 'dart:convert';

import 'package:commute_planner/core/api/railcore_client.dart';
import 'package:commute_planner/core/api/train_report.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final _now = DateTime.parse('2026-12-26T00:01:00+05:30');
final _query = TrainQuery(
  number: '00123',
  serviceDate: '2026-12-25',
  origin: 'AAA',
  terminus: 'CCC',
  board: 'BBB',
  alight: 'CCC',
  departAt: DateTime.parse('2026-12-26T00:05:00+05:30'),
  arriveAt: DateTime.parse('2026-12-26T00:35:00+05:30'),
);
final _identity = {
  'number': '00123',
  'date': '2026-12-25',
  'origin': 'AAA',
  'terminus': 'CCC',
  'board': 'BBB',
  'alight': 'CCC',
  'departure': _query.departAt.millisecondsSinceEpoch,
  'arrival': _query.arriveAt.millisecondsSinceEpoch,
};
final _nowMs = _now.millisecondsSinceEpoch;
final _sample = {
  'service': _identity,
  'state': 'running',
  'currentStation': 'AAA',
  'observedAt': _nowMs - 7000,
  'fetchedAt': _nowMs,
  'delayMinutes': 3,
  'expectedDeparture': _query.departAt.millisecondsSinceEpoch + 180000,
  'expectedArrival': _query.arriveAt.millisecondsSinceEpoch + 120000,
  'boardPlatform': '1A',
  'alightPlatform': '11',
  'boardPassed': false,
  'alightPassed': false,
};

Future<TrainReport> _check({Map<String, Object?> change = const {}, int? status, String? raw, Object? fail}) async {
  final pilot = RailcoreClient.forTest(
    MockClient((request) async {
      expect(request.url.toString(), 'http://127.0.0.1:8776/pilot/train');
      expect(request.method, 'POST');
      expect(request.headers['x-kal-pilot'], 'train');
      expect(request.headers.containsKey('X-RailCore-Key'), isFalse);
      expect(jsonDecode(request.body), _identity);
      if (fail != null) throw fail;
      return http.Response(raw ?? jsonEncode({..._sample, ...change}), status ?? 200);
    }),
    () => _now,
  );
  try {
    return await pilot.check(_query);
  } finally {
    pilot.close();
  }
}

void main() {
  test('pilot is unavailable by default and native builds never connect', () async {
    expect(RailcoreClient.enabled, isFalse);
    final client = RailcoreClient();
    addTearDown(client.close);
    await expectLater(client.check(_query), throwsA(TrainProblem.unconfigured));
  });

  test('overnight origin date, leading zero, distinct delay, times and platform forecasts', () async {
    final report = await _check();
    expect(report.state, TrainState.running);
    expect(report.observedAt, _now.subtract(const Duration(seconds: 7)));
    expect(report.fetchedAt, _now);
    expect(report.delayMinutes, 3);
    expect(report.expectedDeparture, _query.departAt.add(const Duration(minutes: 3)));
    expect(report.expectedArrival, _query.arriveAt.add(const Duration(minutes: 2)));
    expect(report.boardPlatform, '1A');
    expect(report.alightPlatform, '11');
    expect(report.currentStation, 'AAA');
    expect(report.boardPassed, isFalse);
    expect(report.alightPassed, isFalse);
  });

  test('all service fields must match the request', () async {
    for (final field in _identity.keys) {
      await expectLater(
        _check(
          change: {
            'service': {..._identity, field: null},
          },
        ),
        throwsA(TrainProblem.mismatch),
      );
    }
  });

  test('suppresses predictions and platforms throughout disruptions', () async {
    for (final state in [TrainState.cancelled, TrainState.partial, TrainState.diverted]) {
      final report = await _check(change: {'state': state.name});
      expect(report.state, state);
      expect(report.delayMinutes, isNull);
      expect(report.boardPlatform, isNull);
      expect(report.expectedArrival, isNull);
      expect(report.currentStation, isNull);
    }
  });

  test('a confirmed station delay never creates missing stop forecasts', () async {
    final report = await _check(change: {'expectedArrival': null, 'expectedDeparture': null});
    expect(report.delayMinutes, 3);
    expect(report.currentStation, 'AAA');
    expect(report.expectedArrival, isNull);
    expect(report.expectedDeparture, isNull);
  });

  test('stale, reordered and malformed local results fail closed', () async {
    for (final field in ['observedAt', 'fetchedAt']) {
      for (final delta in [-90000, 5001]) {
        await expectLater(_check(change: {field: _nowMs + delta}), throwsA(TrainProblem.stale));
      }
    }
    for (final change in [
      {'delayMinutes': true},
      {'state': 'unknown'},
      {'boardPlatform': '???'},
      {'currentStation': 'stale junk'},
      {'alightPassed': true},
      {'expectedArrival': _nowMs},
      {'observedAt': 'today'},
      {'expectedArrival': null, 'expectedDeparture': null, 'currentStation': null},
    ]) {
      await expectLater(_check(change: change), throwsA(TrainProblem.invalid));
    }
    for (final raw in ['<html>', 'x' * 2049, '[]']) {
      await expectLater(_check(raw: raw), throwsA(TrainProblem.invalid));
    }
  });

  test('quota, access, no report and connection failures yield fixed rider-safe problems', () async {
    for (final entry in {
      402: TrainProblem.limited,
      403: TrainProblem.denied,
      429: TrainProblem.limited,
      404: TrainProblem.unavailable,
      410: TrainProblem.stale,
      422: TrainProblem.mismatch,
      503: TrainProblem.unavailable,
    }.entries) {
      await expectLater(_check(status: entry.key, raw: 'private error'), throwsA(entry.value));
    }
    await expectLater(_check(fail: http.ClientException('private error')), throwsA(TrainProblem.offline));
    await expectLater(_check(fail: TimeoutException('timeout')), throwsA(TrainProblem.offline));
  });
}
