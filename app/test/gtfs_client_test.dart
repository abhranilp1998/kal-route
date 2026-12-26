import 'dart:async';
import 'dart:typed_data';

import 'package:commute_planner/core/api/directions_client.dart';
import 'package:commute_planner/core/api/directions_source.dart';
import 'package:commute_planner/core/api/gtfs_client.dart';
import 'package:commute_planner/features/plan/data/trip_planner.dart';
import 'package:commute_planner/features/route/data/route_result.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fixtures/gtfs_sample.dart';

// Monday at 10:00 in Kolkata. Tests must be independent of the device timezone.
final _deadline = DateTime.utc(2026, 12, 28, 4, 30);

Future<List<RouteResult>> _plan(
  DirectionsSource client, {
  double fromLat = 22.50,
  double fromLng = 88.30,
  double toLat = 22.52,
  double toLng = 88.31,
  DateTime? deadline,
}) => client.transitRoutes(
  fromLat: fromLat,
  fromLng: fromLng,
  toLat: toLat,
  toLng: toLng,
  fromName: 'My private home',
  toName: 'My private office',
  arriveBy: deadline ?? _deadline,
);

Matcher _fails(String status) => throwsA(isA<DirectionsException>().having((e) => e.status, 'status', status));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final zip = gtfsSample();

  test('the default source sends only a public GET and plans locally using the downloaded timetable', () async {
    final requests = <http.Request>[];
    final source = directionsFromEnv(
      httpClient: MockClient((request) async {
        requests.add(request);
        return http.Response.bytes(zip, 200);
      }),
    );
    expect(source, isA<GtfsClient>());
    expect(source.isMock, isFalse);
    expect(sourceId(source), 'gtfs');
    final result = (await _plan(source)).single;
    final request = requests.single;
    expect(request.method, 'GET');
    expect(request.url.toString(), GtfsClient.defaultFeed);
    expect(request.url.scheme, 'https');
    expect(request.url.hasQuery, isFalse);
    expect(request.bodyBytes, isEmpty);
    for (final sensitive in ['private', '22.5', '88.3', '2026-12-28']) {
      expect(request.headers.toString(), isNot(contains(sensitive)));
    }
    expect(result.feedVersion, '001');
    expect(result.legs.single.line, 'Test Ferry');
    expect(result.legs.single.to, 'ঘাট');
    expect(result.knownFare, 6);
    expect(result.arriveAt.toUtc(), _deadline);
  });

  test('overlapping searches share one download, retaining their own deadlines', () async {
    var count = 0;
    final response = Completer<http.Response>();
    final client = GtfsClient(
      httpClient: MockClient((_) {
        count++;
        return response.future;
      }),
    );
    final later = _deadline.add(const Duration(minutes: 32));
    final searches = [_plan(client), _plan(client, deadline: later)];
    response.complete(http.Response.bytes(zip, 200));
    final results = await Future.wait(searches);
    expect(count, 1);
    expect(results.map((routes) => routes.single.arriveAt.toUtc()), [_deadline, later]);
  });

  test('expiry uses the clock, surfaces failed refreshes and retries with the new version', () async {
    var now = DateTime.utc(2026, 12, 27, 23, 30);
    var count = 0;
    final replacement = gtfsSample(overrides: {'feed_info': gtfsTables['feed_info']!.replaceFirst(',001', ',002')});
    final client = GtfsClient(
      clock: () => now,
      httpClient: MockClient(
        (_) async => switch (++count) {
          1 => http.Response.bytes(zip, 200),
          2 => http.Response('temporarily unavailable', 503),
          _ => http.Response.bytes(replacement, 200),
        },
      ),
    );
    expect((await _plan(client)).single.feedVersion, '001');
    now = now.add(const Duration(minutes: 59, seconds: 59));
    expect((await _plan(client)).single.feedVersion, '001');
    expect(count, 1);
    now = now.add(const Duration(seconds: 1));
    await expectLater(_plan(client), _fails('HTTP_503'));
    expect((await _plan(client)).single.feedVersion, '002');
    expect((await _plan(client)).single.feedVersion, '002');
    expect(count, 3);
  });

  test('a stalled response body times out, clears the shared request and permits a fresh retry', () async {
    var count = 0;
    final stalled = StreamController<List<int>>();
    addTearDown(stalled.close);
    final client = GtfsClient(
      timeout: const Duration(milliseconds: 100),
      httpClient: MockClient.streaming((_, _) async {
        count++;
        return http.StreamedResponse(count == 1 ? stalled.stream : Stream.value(zip), 200);
      }),
    );
    await Future.wait([expectLater(_plan(client), _fails('TIMEOUT')), expectLater(_plan(client), _fails('TIMEOUT'))]);
    expect(count, 1);
    expect((await _plan(client)).single.feedVersion, '001');
    expect(count, 2);
  });

  test('quota, connectivity, invalid ZIP and oversized streams never return examples or poison retries', () async {
    var count = 0;
    final client = GtfsClient(
      httpClient: MockClient.streaming((_, _) async {
        switch (++count) {
          case 1:
            return http.StreamedResponse(const Stream.empty(), 429);
          case 2:
            throw http.ClientException('offline');
          case 3:
            return http.StreamedResponse(Stream.value('<html>upstream error</html>'.codeUnits), 200);
          case 4:
            return http.StreamedResponse(
              Stream.fromIterable([
                Uint8List(8 * 1024 * 1024),
                [0],
              ]),
              200,
            );
          default:
            return http.StreamedResponse(Stream.fromIterable([zip.sublist(0, 8), zip.sublist(8)]), 200);
        }
      }),
    );
    for (final status in ['HTTP_429', 'NETWORK_ERROR', 'INVALID_RESPONSE', 'INVALID_RESPONSE']) {
      await expectLater(_plan(client), _fails(status));
    }
    final route = (await _plan(client)).single;
    expect(route.feedVersion, '001');
    expect(count, 5);
  });

  test('invalid coordinates, duplicate pins and invalid endpoints fail before network access', () async {
    var count = 0;
    final httpClient = MockClient((_) async {
      count++;
      return http.Response.bytes(zip, 200);
    });
    final client = GtfsClient(httpClient: httpClient);
    await expectLater(_plan(client, fromLat: double.nan), _fails('INVALID_COORDINATES'));
    await expectLater(_plan(client, toLng: double.infinity), _fails('INVALID_COORDINATES'));
    await expectLater(_plan(client, fromLng: 181), _fails('INVALID_COORDINATES'));
    await expectLater(_plan(client, toLat: 22.50, toLng: 88.30), _fails('SAME_PIN'));
    for (final endpoint in ['', 'file:///feed', 'http://test.invalid', 'https://user:test@test.invalid/feed']) {
      await expectLater(_plan(GtfsClient(httpClient: httpClient, endpoint: endpoint)), _fails('INVALID_ENDPOINT'));
    }
    expect(count, 0);
  });

  test('date outside coverage, holiday closure and disconnected pins never return synthetic routes', () async {
    final client = GtfsClient(httpClient: MockClient((_) async => http.Response.bytes(zip, 200)));
    await expectLater(_plan(client, deadline: DateTime.utc(2027, 1, 1)), _fails('OUT_OF_SERVICE_DATES'));
    expect(await _plan(client, deadline: DateTime.utc(2026, 12, 25, 4, 30)), isEmpty);
    expect(await _plan(client, toLat: 22.7), isEmpty);
    expect((await _plan(client)).single.feedVersion, '001');
  });

  test('the bundled river geometry prevents an impossible approach walk across the Hooghly', () async {
    final eastBank = gtfsSample(
      overrides: {'stops': gtfsTables['stops']!.replaceFirst('22.50,88.30', '22.573,88.346')},
    );
    final client = GtfsClient(httpClient: MockClient((_) async => http.Response.bytes(eastBank, 200)));
    expect(await _plan(client, fromLat: 22.573, fromLng: 88.346), hasLength(1));
    // Under 800 m as the crow flies. The only boarding stop is across the river.
    expect(await _plan(client, fromLat: 22.573, fromLng: 88.3385), isEmpty);
  });
}
