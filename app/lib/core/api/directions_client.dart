import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../features/route/data/route_result.dart';
import '../geo/coordinates.dart';
import 'directions_source.dart';

/// Legacy Directions API. Public builds should use a server-side key instead.
class DirectionsClient implements DirectionsSource {
  DirectionsClient(this._apiKey, {http.Client? httpClient}) : _http = httpClient;

  final String _apiKey;
  final http.Client? _http;

  @override
  bool get isMock => false;

  @override
  Future<List<RouteResult>> transitRoutes({
    required double fromLat,
    required double fromLng,
    required double toLat,
    required double toLng,
    required DateTime arriveBy,
    String? fromName,
    String? toName,
  }) async {
    if (!validCoordinates(fromLat, fromLng) || !validCoordinates(toLat, toLng)) {
      throw const DirectionsException('INVALID_COORDINATES');
    }
    final uri = Uri.https('maps.googleapis.com', '/maps/api/directions/json', {
      'origin': '$fromLat,$fromLng',
      'destination': '$toLat,$toLng',
      'mode': 'transit',
      'arrival_time': '${arriveBy.millisecondsSinceEpoch ~/ 1000}',
      'alternatives': 'true',
      'region': 'in',
      'key': _apiKey,
    });
    final data = await _requestDirections(uri, _http);
    return parseDirectionsResponse(data, arriveBy: arriveBy);
  }
}

/// Keep request URLs (potentially including keys or coordinates), server
/// messages and HTML out of UI errors. Time out the entire response body.
Future<Map<String, dynamic>> _requestDirections(Uri uri, http.Client? httpClient) async {
  final request = http.Request('GET', uri)..followRedirects = false;
  final client = httpClient ?? http.Client();
  try {
    final response = await client.send(request).then(http.Response.fromStream).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) throw DirectionsException('HTTP_${response.statusCode}');
    final data = jsonDecode(utf8.decode(response.bodyBytes));
    if (data is! Map<String, dynamic>) throw const DirectionsException('INVALID_RESPONSE');
    return data;
  } on TimeoutException {
    throw const DirectionsException('TIMEOUT');
  } on FormatException {
    throw const DirectionsException('INVALID_RESPONSE');
  } on DirectionsException {
    rethrow;
  } on Exception {
    throw const DirectionsException('NETWORK_ERROR');
  } finally {
    if (httpClient == null) client.close();
  }
}

/// One malformed alternative should not hide the other usable journeys.
/// An entirely broken feed is distinct from a successful, empty search.
List<RouteResult> _parseAlternatives(Object? raw, DateTime? arriveBy) {
  if (raw is! List) throw const DirectionsException('INVALID_RESPONSE');
  final routes = <RouteResult>[];
  for (final item in raw) {
    try {
      if (item is! Map<String, dynamic>) continue;
      final route = _parseRoute(item, arriveBy);
      if (route.legs.isEmpty || !route.arriveAt.isAfter(route.leaveAt)) continue;
      routes.add(route);
    } on FormatException {
      continue;
    } on TypeError {
      continue; // Invalid JSON field type.
    } on ArgumentError {
      continue; // Timestamp or duration outside the supported range.
    }
  }
  if (raw.isNotEmpty && routes.isEmpty) throw const DirectionsException('INVALID_RESPONSE');
  if (arriveBy != null) routes.removeWhere((route) => route.arriveAt.isAfter(arriveBy));
  return routes;
}

List<RouteResult> parseDirectionsResponse(Map<String, dynamic> data, {DateTime? arriveBy}) {
  final status = data['status'];
  if (status == 'ZERO_RESULTS') return [];
  if (status != 'OK') {
    throw DirectionsException(switch (status) {
      'REQUEST_DENIED' ||
      'OVER_QUERY_LIMIT' ||
      'OVER_DAILY_LIMIT' ||
      'INVALID_REQUEST' ||
      'NOT_FOUND' ||
      'UNKNOWN_ERROR' => status as String,
      _ => 'INVALID_RESPONSE',
    });
  }
  return _parseAlternatives(data['routes'], arriveBy);
}

RouteResult _parseRoute(Map<String, dynamic> route, DateTime? arriveBy) {
  final rawLegs = route['legs'] as List;
  if (rawLegs.length != 1) throw const FormatException();
  final leg = rawLegs.single as Map<String, dynamic>;
  final steps = leg['steps'] as List;
  DateTime? time(Map? raw) => raw == null ? null : DateTime.fromMillisecondsSinceEpoch((raw['value'] as int) * 1000);

  final departure = time(leg['departure_time']);
  final arrival = time(leg['arrival_time']);
  final duration = Duration(seconds: (leg['duration'] as Map)['value'] as int);
  if (duration <= Duration.zero) throw const FormatException();
  // Walking-only results can omit both timestamps. Anchor them to the
  // requested arrival, never to the instant the user planned the trip.
  final end = arrival ?? departure?.add(duration) ?? arriveBy;
  if (end == null) throw const FormatException();
  final start = departure ?? end.subtract(duration);
  var cursor = start;
  final legs = steps.map<RouteLeg>((raw) {
    final s = raw as Map<String, dynamic>;
    final seconds = (s['duration'] as Map)['value'] as int;
    if (seconds < 0) throw const FormatException();
    final mins = (seconds / 60).ceil();
    if (s['travel_mode'] == 'TRANSIT') {
      final t = s['transit_details'] as Map<String, dynamic>;
      final line = t['line'] as Map<String, dynamic>?;
      final dep = time(t['departure_time']) ?? cursor;
      if (dep.isBefore(cursor)) throw const FormatException();
      cursor = time(t['arrival_time']) ?? dep.add(Duration(seconds: seconds));
      if (cursor.isBefore(dep) || cursor.isAfter(end)) throw const FormatException();
      return RouteLeg(
        mapVehicleType((line?['vehicle'] as Map?)?['type'] as String? ?? ''),
        (line?['short_name'] ?? line?['name']) as String?,
        (t['departure_stop'] as Map)['name'] as String,
        (t['arrival_stop'] as Map)['name'] as String,
        mins,
        null,
        stops: t['num_stops'] as int?,
        headsign: t['headsign'] as String?,
        departAt: dep,
        arriveAt: cursor,
      );
    }
    if (s['travel_mode'] != 'WALKING') throw const FormatException();
    final dep = cursor;
    cursor = cursor.add(Duration(seconds: seconds));
    return RouteLeg('WALK', null, '', '', mins, 0, departAt: dep, arriveAt: cursor);
  }).toList();

  if (cursor.isAfter(end.add(const Duration(seconds: 1)))) throw const FormatException();
  for (var i = 0; i < legs.length; i++) {
    final l = legs[i];
    if (!l.isWalk) continue;
    final from = i == 0 ? (leg['start_address'] as String? ?? 'Start') : legs[i - 1].to;
    final to = i == legs.length - 1 ? (leg['end_address'] as String? ?? 'End') : legs[i + 1].from;
    legs[i] = RouteLeg('WALK', null, from, to, l.minutes, 0, departAt: l.departAt, arriveAt: l.arriveAt);
  }

  final fare = route['fare'] as Map?;
  final value = fare?['value'];
  final inr = fare?['currency'] == 'INR' && value is num && value.isFinite && value >= 0 ? value.round() : null;
  return RouteResult(legs, start, end, totalFareInr: inr);
}

String mapVehicleType(String vehicleType) => switch (vehicleType) {
  'SUBWAY' || 'METRO_RAIL' => 'METRO',
  'BUS' || 'INTERCITY_BUS' || 'TROLLEYBUS' => 'BUS',
  'FERRY' => 'FERRY',
  'TRAM' => 'TRAM',
  'COMMUTER_TRAIN' || 'RAIL' || 'HEAVY_RAIL' || 'HIGH_SPEED_TRAIN' || 'LONG_DISTANCE_TRAIN' => 'TRAIN',
  'SHARE_TAXI' => 'AUTO',
  _ => 'OTHER',
};

class DirectionsException implements Exception {
  const DirectionsException(this.status, [this.message]);
  final String status;
  final String? message;
  @override
  String toString() => 'Directions $status';
}
