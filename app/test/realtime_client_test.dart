import 'dart:async';
import 'dart:convert';

import 'package:commute_planner/core/api/directions_client.dart';
import 'package:commute_planner/core/api/gtfs_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures/gtfs_sample.dart';

const _old = 'https://old.example.org/vehicles';
const _new = 'https://new.example.org/trips';
const _origin = 'https://abhranilp1998.github.io';
final _zip = gtfsSample(overrides: {'frequencies': null});
final _instant = DateTime.utc(2026, 12, 28, 18, 32);

http.Response _snapshot(DateTime now, {String id = '01', String? cors}) {
  final stamp = now.millisecondsSinceEpoch ~/ 1000;
  return http.Response(
    jsonEncode({
      'header': {'gtfsRealtimeVersion': '2.0', 'timestamp': stamp},
      'entity': [
        {
          'id': 'v1',
          'vehicle': {
            'timestamp': stamp,
            'trip': {'tripId': id, 'startDate': '20261228'},
            'position': {'latitude': 22.51, 'longitude': 88.305},
          },
        },
      ],
    }),
    200,
    headers: {'access-control-allow-origin': ?cors},
  );
}

Matcher _error(String status) => throwsA(isA<DirectionsException>().having((e) => e.status, 'status', status));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    now = _instant;
  });
  GtfsClient client(Future<http.Response> Function(http.Request) handle) => GtfsClient(
    realtimeUrl: _old,
    clock: () => now,
    httpClient: MockClient((r) async {
      if (r.url.toString() == GtfsClient.defaultFeed) return http.Response.bytes(_zip, 200);
      expect(r.method, 'GET');
      expect(r.bodyBytes, isEmpty);
      return handle(r);
    }),
  );

  test('no empty, malformed, credentialed or local feed is requested', () async {
    final c = client((r) async => fail('unexpected request'));
    for (final candidate in [
      '',
      'http://example.com',
      'https://user:pass@example.org',
      'https://@example.org',
      'https://127.0.0.1',
      'https://[::1]',
      'https://localhost',
      'https://app.local',
      'https://app.localhost',
      'https://foo..org',
      'https://-host.org',
      'https://host.org:other',
      'https://host.org:8123',
      'https://host.org/path?key=x',
      'https://host.org/#fragment',
      'https://host.org/a b',
    ]) {
      await expectLater(c.testRealtime(candidate), _error('INVALID_ENDPOINT'), reason: candidate);
    }
    expect(validFeedUrl('https://feed.example.org:443/path'), isTrue);
    await c.resetRealtime();
    expect(await c.updates(), isNull);
  });

  test('release probes require CORS and a fresh matched payload with advancing observations', () async {
    String? cors;
    final c = client((r) async {
      expect(r.headers['Origin'], _origin);
      return _snapshot(now, cors: cors);
    });
    await expectLater(c.testRealtime(_new, webOrigin: _origin), _error('CORS'));
    cors = 'https://other.example.org';
    await expectLater(c.testRealtime(_new, webOrigin: _origin), _error('CORS'));
    cors = '*';
    final first = await c.testRealtime(_new, webOrigin: _origin);
    expect(first.newestObservation, now);
    now = now.add(const Duration(seconds: 30));
    cors = _origin;
    final second = await c.testRealtime(_new, webOrigin: _origin);
    expect(second.newestObservation!.isAfter(first.newestObservation!), isTrue);
  });

  test('saving binds the tested result to its URL and rejects unrelated or expired payloads', () async {
    var trip = 'other';
    final c = client((r) async => _snapshot(now, id: trip));
    final empty = await c.testRealtime(_new);
    expect(empty.hasFreshData(now), isFalse);
    await expectLater(c.saveRealtime(_new, empty), _error('UNVERIFIED'));
    trip = '01';
    final matching = await c.testRealtime(_new);
    await expectLater(c.saveRealtime(_old, matching), _error('UNVERIFIED'));
    now = now.add(const Duration(seconds: 91));
    await expectLater(c.saveRealtime(_new, matching), _error('UNVERIFIED'));
    expect(c.realtimeUrl, _old);
  });

  test('live polling is shared and cannot invalidate a different provider being tested', () async {
    var count = 0;
    final c = client((r) async {
      count++;
      return _snapshot(now);
    });
    final verified = await c.testRealtime(_new);
    final polls = await Future.wait([c.updates(), c.updates()]);
    expect(polls.first, same(polls.last));
    expect(await c.updates(), same(polls.first));
    expect(count, 2);
    await c.saveRealtime(_new, verified);
    final restarted = GtfsClient();
    await restarted.loadSettings();
    expect(restarted.realtimeUrl, _new);
    expect(restarted.latest, isNull);
    await c.resetRealtime();
    final reset = GtfsClient();
    await reset.loadSettings();
    expect(reset.realtimeUrl, isEmpty);
  });

  test('old responses cannot overwrite a switch, errors clear stale data and a retry recovers', () async {
    final pending = Completer<http.Response>();
    var fail = false;
    final c = client((r) async {
      if (r.url.toString() == _old) return pending.future;
      return fail ? http.Response('limit', 429) : _snapshot(now);
    });
    final old = c.updates();
    final fresh = await c.testRealtime(_new);
    await c.saveRealtime(_new, fresh);
    pending.complete(http.Response('offline', 503));
    expect(await old, isNull);
    expect(c.latest, same(fresh));
    expect(c.realtimeError, isNull);
    fail = true;
    expect(await c.updates(force: true), isNull);
    expect(c.latest, isNull);
    expect(c.realtimeError, contains('rate limiting'));
    fail = false;
    now = now.add(const Duration(seconds: 30));
    expect((await c.updates())!.hasFreshData(now), isTrue);
    expect(c.realtimeError, isNull);
  });
}
