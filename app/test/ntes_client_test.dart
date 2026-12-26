import 'dart:async';
import 'dart:convert';

import 'package:commute_planner/core/api/ntes_client.dart';
import 'package:commute_planner/core/api/train_report.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Synthetic Kal Route backend responses only. No interaction with NTES.
typedef _Json = Map<String, dynamic>;
const _now = 1798223460000; // 26 Dec 2026, 00:01 IST, origin on 25 Dec.
DateTime _at(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
TrainQuery _query({
  String date = '2026-12-25',
  String number = '00123',
  bool before = false,
  bool after = false,
  String board = 'BBB',
  String exit = 'CCC',
}) => TrainQuery(
  number: number,
  serviceDate: date,
  origin: 'AAA',
  terminus: 'DDD',
  board: board,
  alight: exit,
  departAt: _at(_now + 240000),
  arriveAt: _at(_now + 660000),
  originDeparture: _at(_now - 180000),
  coveredEndArrival: _at(_now + 960000),
  startsBeforeFeed: before,
  continuesAt: after ? _at(_now + 1200000) : null,
);
_Json _sample() => {
  'version': 1,
  'source': 'NTES',
  'number': '00123',
  'date': '2026-12-25',
  'origin': 'AAA',
  'terminus': 'DDD',
  'state': 'running',
  'observedAt': _now - 7000,
  'delayMinutes': 3,
  'calls': <_Json>[
    {'station': 'AAA', 'progress': 'departed', 'scheduledDeparture': _now - 180000},
    {
      'station': 'BBB',
      'progress': 'pending',
      'scheduledArrival': _now + 180000,
      'scheduledDeparture': _now + 240000,
      'updatedAt': _now - 20000,
      'expectedDeparture': _now + 360000,
      'platform': '1A',
    },
    {
      'station': 'CCC',
      'progress': 'pending',
      'scheduledArrival': _now + 660000,
      'scheduledDeparture': _now + 720000,
      'updatedAt': _now - 7000,
      'expectedArrival': _now + 840000,
      'platform': '12',
    },
    {'station': 'DDD', 'progress': 'pending', 'scheduledArrival': _now + 960000},
  ],
};
List<_Json> _calls(_Json data) => data['calls'] as List<_Json>;
http.Response _ok(_Json data) => http.Response(jsonEncode(data), 200);
NtesClient _client(
  Future<http.Response> Function(http.Request) fetch, {
  String url = 'https://example.invalid/ntes',
  Duration timeout = const Duration(seconds: 1),
}) {
  final client = NtesClient.forTest(MockClient(fetch), () => _at(_now), url: url, timeout: timeout);
  addTearDown(client.close);
  return client;
}

Future<TrainReport> _read(_Json data) => _client((_) async => _ok(data)).check(_query());

void main() {
  test('default off and unsafe gateway settings never make a request', () async {
    if (const String.fromEnvironment('NTES_GATEWAY').isEmpty) {
      expect(NtesClient.enabled, isFalse);
      final direct = NtesClient();
      addTearDown(direct.close);
      await expectLater(direct.check(_query()), throwsA(TrainProblem.unconfigured));
    }
    for (final url in [
      '',
      'http://partner.example/status',
      'https://user@partner.example/a',
      'https://127.0.0.1/a',
      'https://test.local/status',
      'https://example.com:8443/',
      'https://example.com/a?k=x',
      'https://example.com/a#x',
    ]) {
      final client = _client((_) async => fail('unexpected network request'), url: url);
      await expectLater(client.check(_query()), throwsA(TrainProblem.unconfigured));
    }
  });
  test('invalid or unknown origin is never sent, close stops further requests', () async {
    final client = _client((_) async => fail('unexpected network request'));
    for (final invalid in [
      _query(number: '12'),
      _query(date: '2026-02-30'),
      _query(board: '??'),
      _query(exit: 'BBB'),
    ]) {
      await expectLater(client.check(invalid), throwsA(TrainProblem.invalid));
    }
    await expectLater(client.check(_query(before: true)), throwsA(TrainProblem.mismatch));
    client.close();
    await expectLater(client.check(_query()), throwsA(TrainProblem.unavailable));
  });
  test('a through train needs a verified intermediate boundary and a subsequent terminus', () async {
    final data = _sample();
    final client = _client((_) async => _ok(data));
    final query = _query(after: true);
    await expectLater(client.check(query), throwsA(TrainProblem.mismatch));
    data['terminus'] = 'EEE';
    final boundary = _calls(data).last;
    boundary['scheduledDeparture'] = _now + 1200000;
    _calls(data).add({'station': 'EEE', 'scheduledArrival': _now + 1600000, 'progress': 'pending'});
    expect((await client.check(query)).alightPlatform, '12');
    boundary['scheduledDeparture'] = _now + 1260000;
    await expectLater(client.check(query), throwsA(TrainProblem.mismatch));
    boundary['scheduledDeparture'] = _now + 1200000;
    boundary['station'] = 'XXX';
    await expectLater(client.check(query), throwsA(TrainProblem.mismatch));
  });
  test('one POST per check sends only number, origin day and version, selects stop forecasts locally', () async {
    var count = 0;
    final client = _client((req) async {
      expect(req.url.toString(), 'https://example.invalid/ntes');
      expect(req.method, 'POST');
      expect(req.followRedirects, isFalse);
      expect(req.headers.containsKey('Authorization'), isFalse);
      expect(jsonDecode(req.body), {'version': 1, 'number': '00123', 'date': '2026-12-25'});
      count++;
      final data = _sample();
      if (count > 1) {
        data['observedAt'] = _now;
        data['delayMinutes'] = 0;
        _calls(data)[1].addAll({'platform': '5', 'updatedAt': _now});
      }
      return _ok(data);
    });
    expect(count, 0);
    final report = await client.check(_query());
    expect(count, 1);
    expect(report.state, TrainState.running);
    expect(report.currentStation, 'AAA');
    expect(report.observedAt, _at(_now - 7000));
    expect(report.fetchedAt, _at(_now));
    expect(report.expiresAt, _at(_now + 70000));
    expect(report.delayMinutes, 3);
    expect(report.expectedDeparture, _at(_now + 360000));
    expect(report.expectedArrival, _at(_now + 840000));
    expect(report.boardPlatform, '1A');
    expect(report.alightPlatform, '12');
    final second = await client.check(_query());
    expect(count, 2);
    expect(second.observedAt, _at(_now));
    expect(second.delayMinutes, 0);
    expect(second.boardPlatform, '5');
  });
  test('requires official attribution, a known schema and a trustworthy clock', () async {
    for (final change in [
      {'source': 'unverified'},
      {'version': 2},
      {'version': '1'},
      {'state': 'unknown'},
      {'observedAt': null},
      {'observedAt': 'yesterday'},
      {'delayMinutes': true},
      {'delayMinutes': 1441},
      {'calls': []},
      {
        'calls': [null, 42],
      },
    ]) {
      await expectLater(_read({..._sample(), ...change}), throwsA(TrainProblem.invalid));
    }
    for (final delta in [-90000, 5001]) {
      await expectLater(_read(_sample()..['observedAt'] = _now + delta), throwsA(TrainProblem.stale));
    }
    for (final delta in [-89999, 5000]) {
      expect((await _read(_sample()..['observedAt'] = _now + delta)).observedAt, _at(_now + delta));
    }
  });
  test('validates both termini, date, number, order and the exact requested schedule even on cancellation', () async {
    for (final field in ['number', 'date', 'origin', 'terminus']) {
      await expectLater(_read(_sample()..[field] = 'other'), throwsA(TrainProblem.mismatch));
    }
    for (final (index, change) in <(int, _Json)>[
      (0, {'station': 'ZZZ'}),
      (3, {'station': 'ZZZ'}),
      (1, {'station': 'CCC'}),
      (2, {'station': 'BBB'}),
      (1, {'station': 'ZZZ'}),
      (2, {'station': 'ZZZ'}),
      (1, {'scheduledDeparture': _now + 240001}),
      (2, {'scheduledArrival': _now + 660001}),
      (0, {'scheduledDeparture': _now}),
      (0, {'scheduledDeparture': _now - 180001}),
      (3, {'scheduledArrival': _now + 960001}),
      (1, {'scheduledArrival': _now + 300000}),
      (3, {'scheduledArrival': _now + 500000}),
    ]) {
      final data = _sample()..['state'] = 'cancelled';
      _calls(data)[index].addAll(change);
      await expectLater(_read(data), throwsA(TrainProblem.mismatch));
    }
  });
  test('passed stops lose their platforms and predictions, an arrival still allows boarding', () async {
    final data = _sample()..['state'] = 'atStation';
    final calls = _calls(data);
    calls[1]['progress'] = 'arrived';
    var report = await _read(data);
    expect(report.currentStation, 'BBB');
    expect(report.boardPassed, isFalse);
    expect(report.boardPlatform, '1A');
    calls[1]['progress'] = 'departed';
    calls[2]['progress'] = 'arrived';
    report = await _read(data);
    expect(report.currentStation, 'CCC');
    expect(report.boardPassed, isTrue);
    expect(report.alightPassed, isTrue);
    expect(report.expectedDeparture, isNull);
    expect(report.expectedArrival, isNull);
    expect(report.boardPlatform, isNull);
    expect(report.alightPlatform, isNull);
    calls[2]['progress'] = 'departed';
    calls.last['progress'] = 'arrived';
    data['state'] = 'ended';
    expect((await _read(data)).state, TrainState.ended);
  });
  test('cancellation, diversion, partial service and skipped calls override all timing hints', () async {
    for (final state in [TrainState.cancelled, TrainState.partial, TrainState.diverted]) {
      final report = await _read(_sample()..['state'] = state.name);
      expect(report.state, state);
      expect(report.delayMinutes, isNull);
      expect(report.boardPlatform, isNull);
      expect(report.expectedArrival, isNull);
      expect(report.currentStation, isNull);
    }
    for (final i in [1, 2]) {
      final data = _sample();
      _calls(data)[i]['progress'] = 'skipped';
      final report = await _read(data);
      expect(report.state, TrainState.partial);
      expect(report.alightPlatform, isNull);
      expect(report.expectedDeparture, isNull);
    }
  });
  test('invalid call progress and reversed predictions cannot produce a report', () async {
    for (final change in [
      {'progress': 'moving'},
      {'progress': 'departed'},
      {'expectedArrival': _now + 360000},
    ]) {
      final data = _sample();
      _calls(data)[2].addAll(change);
      await expectLater(_read(data), throwsA(TrainProblem.invalid));
    }
    for (final state in ['atStation', 'notStarted', 'ended']) {
      await expectLater(_read(_sample()..['state'] = state), throwsA(TrainProblem.invalid));
    }
  });
  test('does not project timetable values, whole-run delays or pre-start predictions', () async {
    final data = _sample();
    _calls(data)[1]['expectedDeparture'] = _now + 240000;
    _calls(data)[2]['expectedArrival'] = _now + 660000;
    final report = await _read(data);
    expect(report.expectedDeparture, isNull);
    expect(report.expectedArrival, isNull);
    expect(report.delayMinutes, 3);
    data['state'] = 'notStarted';
    data.remove('delayMinutes');
    _calls(data)[0]['progress'] = 'pending';
    _calls(data)[1]['expectedDeparture'] = _now + 360000;
    final future = await _read(data);
    expect(future.expectedDeparture, isNull);
    expect(future.currentStation, isNull);
    expect(future.delayMinutes, isNull);
  });
  test('rejects stale, missing or future hint timestamps independently and suppresses ambiguous platforms', () async {
    for (final updated in [null, _now - 90000, _now + 5001]) {
      final data = _sample();
      _calls(data)[1]['updatedAt'] = updated;
      final report = await _read(data);
      expect(report.boardPlatform, isNull);
      expect(report.expectedDeparture, isNull);
      expect(report.alightPlatform, '12');
    }
    for (final platform in [null, '?', 0, '0', '1/2', '1A*', '<img>', 'PF 3', '123']) {
      final data = _sample();
      _calls(data)[1]['platform'] = platform;
      expect((await _read(data)).boardPlatform, isNull);
    }
  });
  test('network and quota failures, redirects, malformed and oversized responses fail closed', () async {
    for (final (status, error) in [
      (302, TrainProblem.unavailable),
      (400, TrainProblem.invalid),
      (401, TrainProblem.denied),
      (403, TrainProblem.denied),
      (404, TrainProblem.unavailable),
      (409, TrainProblem.mismatch),
      (410, TrainProblem.stale),
      (422, TrainProblem.mismatch),
      (429, TrainProblem.limited),
      (503, TrainProblem.unavailable),
    ]) {
      await expectLater(_client((_) async => http.Response('private', status)).check(_query()), throwsA(error));
    }
    for (final raw in ['<html>', '[]', 'x' * 262145]) {
      await expectLater(_client((_) async => http.Response(raw, 200)).check(_query()), throwsA(TrainProblem.invalid));
    }
    await expectLater(
      _client((_) async => throw http.ClientException('details')).check(_query()),
      throwsA(TrainProblem.offline),
    );
    await expectLater(
      _client((_) => Completer<http.Response>().future, timeout: const Duration(milliseconds: 8)).check(_query()),
      throwsA(TrainProblem.offline),
    );
  });
}
