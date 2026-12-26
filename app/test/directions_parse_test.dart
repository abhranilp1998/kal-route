import 'dart:convert';
import 'dart:io';

import 'package:commute_planner/core/api/directions_client.dart';
import 'package:commute_planner/features/route/data/route_result.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Map<String, dynamic> sample;
  final deadline = DateTime.utc(2025, 11, 16, 4, 30).toLocal();
  setUpAll(() {
    sample = jsonDecode(File('test/fixtures/directions_sample.json').readAsStringSync()) as Map<String, dynamic>;
  });

  test('parses legs, modes, lines and stops from a Directions response', () {
    final routes = parseDirectionsResponse(sample, arriveBy: deadline);
    expect(routes, hasLength(2));
    final r = routes.first;
    expect(r.legs.map((l) => l.mode), ['WALK', 'METRO', 'BUS', 'WALK']);
    expect(r.legs[1].line, 'Blue Line');
    expect(r.legs[1].from, 'Kalighat');
    expect(r.legs[1].to, 'Esplanade');
    expect(r.legs[1].stops, 6);
    expect(r.legs[1].headsign, 'Dakshineswar');
    expect(r.legs[2].line, 'S-12');
    expect(r.legs[0].minutes, 6); // 340 s rounds up
    // Walking legs are named after neighbouring stops.
    expect(r.legs[0].to, 'Kalighat');
    expect(r.legs[3].from, 'Karunamoyee');
  });

  test('uses route fare and departure/arrival times', () {
    final r = parseDirectionsResponse(sample, arriveBy: deadline).first;
    expect(r.fare, 35);
    expect(r.totalMinutes, 43);
  });

  test('falls back to short_name ?? name and duration when no times', () {
    final r = parseDirectionsResponse(sample, arriveBy: deadline)[1];
    expect(r.legs[1].line, '215A');
    expect(r.totalFareInr, isNull);
    expect(r.fare, 0);
    expect(r.totalMinutes, 61);
    expect(r.arriveAt, deadline);
  });

  test('ZERO_RESULTS returns empty, errors throw', () {
    expect(parseDirectionsResponse({'status': 'ZERO_RESULTS'}), isEmpty);
    expect(
      () => parseDirectionsResponse({'status': 'REQUEST_DENIED', 'error_message': 'bad key'}),
      throwsA(isA<DirectionsException>()),
    );
  });

  test('isolates broken alternatives and ignores late arrivals', () {
    final alternatives = {
      'status': 'OK',
      'routes': [
        {'legs': []},
        {
          'legs': [{}],
        },
        sample['routes'][0],
      ],
    };
    expect(parseDirectionsResponse(alternatives, arriveBy: deadline), hasLength(1));
    expect(parseDirectionsResponse(alternatives, arriveBy: deadline.subtract(const Duration(minutes: 6))), isEmpty);
    expect(
      () => parseDirectionsResponse({
        'status': 'OK',
        'routes': [null, {}, 'bad'],
      }),
      throwsA(isA<DirectionsException>().having((e) => e.status, 'status', 'INVALID_RESPONSE')),
    );
  });

  test('client never includes request coordinates, keys or server messages in failures', () async {
    for (final (code, body, status) in [
      (200, '{"status":"REQUEST_DENIED","error_message":"private"}', 'REQUEST_DENIED'),
      (429, 'private', 'HTTP_429'),
      (200, '<html>private</html>', 'INVALID_RESPONSE'),
      (0, '', 'NETWORK_ERROR'),
    ]) {
      final client = DirectionsClient(
        'private',
        httpClient: MockClient((request) async {
          expect(request.followRedirects, isFalse);
          if (code == 0) throw http.ClientException('private', request.url);
          return http.Response(body, code);
        }),
      );
      await expectLater(
        client.transitRoutes(fromLat: 22.5, fromLng: 88.3, toLat: 22.6, toLng: 88.4, arriveBy: deadline),
        throwsA(isA<DirectionsException>().having((e) => e.toString(), 'redacted message', 'Directions $status')),
      );
    }
  });

  test('vehicle type mapping', () {
    expect(mapVehicleType('SUBWAY'), 'METRO');
    expect(mapVehicleType('METRO_RAIL'), 'METRO');
    expect(mapVehicleType('BUS'), 'BUS');
    expect(mapVehicleType('FERRY'), 'FERRY');
    expect(mapVehicleType('SHARE_TAXI'), 'AUTO');
    expect(mapVehicleType('CABLE_CAR'), 'OTHER');
  });

  test('RouteResult JSON round-trip', () {
    final r = parseDirectionsResponse(sample, arriveBy: deadline).first;
    final back = RouteResult.fromJson(r.toJson());
    expect(back.legs.length, r.legs.length);
    expect(back.fare, r.fare);
    expect(back.leaveAt, r.leaveAt);
    expect(back.legs[1].stops, 6);
  });
}
