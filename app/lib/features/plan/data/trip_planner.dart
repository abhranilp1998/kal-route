import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../core/api/directions_client.dart';
import '../../../core/api/directions_source.dart';
import '../../../core/api/gtfs_client.dart';
import '../../places/data/place.dart';
import '../../route/data/live_route.dart';
import '../../route/data/route_result.dart';
import '../../route/data/route_service.dart';
import '../../settings/data/prefs.dart';
import 'trip.dart';

/// Public builds use GTFS and optional realtime updates. Never ship a service key or
/// silently substitute fictional directions after a provider error.
DirectionsSource directionsFromEnv({http.Client? httpClient}) {
  if (kDebugMode && !kIsWeb) {
    const key = String.fromEnvironment('MAPS_KEY');
    if (key.isNotEmpty) return DirectionsClient(key, httpClient: httpClient);
  }
  return GtfsClient(httpClient: httpClient);
}

String sourceId(DirectionsSource client) => client.isMock
    ? 'example'
    : client is GtfsClient
    ? 'gtfs'
    : 'google';

String sourceLabel(String? source) => switch (source) {
  'gtfs' => 'Timetable estimate',
  'google' => 'Google Maps',
  'example' => 'Example route',
  _ => 'Unverified route',
};

String routeError(Object error) => switch (error) {
  DirectionsException(status: 'SAME_PIN') => 'Choose two different pins.',
  DirectionsException(status: 'INVALID_STOP') =>
    'Choose a different place for your stop and a break of 5 to 120 minutes.',
  DirectionsException(status: 'TRAIN_RISK') =>
    'The train check affects this route. Check again or choose a different journey.',
  DirectionsException(status: 'INVALID_COORDINATES') => 'Check the pins for both places.',
  DirectionsException(status: 'OUT_OF_SERVICE_DATES') => 'The timetable does not cover this date.',
  DirectionsException(status: 'TIMEOUT') => 'The timetable took too long to load. Try again.',
  DirectionsException(status: 'DISRUPTED') =>
    'Service updates rule out the available trips. Try a different arrival time.',
  DirectionsException(status: 'ZERO_RESULTS') => 'No route found for these places and arrival time.',
  DirectionsException(status: 'INVALID_RESPONSE') => 'The timetable could not be read. Try again later.',
  DirectionsException(status: 'HTTP_429') => 'Too many requests. Try again in a few minutes.',
  DirectionsException(status: 'CHANGED') => 'The trip or its places changed. Please try again.',
  _ => 'Could not load routes. Check your connection and try again.',
};

Future<RouteResult?> planTrip(
  Trip trip, {
  required Place from,
  required Place to,
  Place? via,
  required DirectionsSource client,
  required Prefs prefs,
  DateTime? now,
  void Function(List<RouteResult>)? onOptions,
  void Function(List<String>)? onDisruptions,
}) async {
  Future<List<RouteResult>> section(Place a, Place b, DateTime by) => client.transitRoutes(
    fromLat: a.lat,
    fromLng: a.lng,
    toLat: b.lat,
    toLng: b.lng,
    arriveBy: by,
    fromName: a.name,
    toName: b.name,
  );
  final routes = <RouteResult>[];
  if (trip.viaPlaceId == null && via == null && trip.breakMinutes == 0) {
    routes.addAll(await section(from, to, trip.arriveBy));
  } else {
    if (via == null ||
        via.id != trip.viaPlaceId ||
        [from, to].any((p) => p.id == via.id || (p.lat == via.lat && p.lng == via.lng)) ||
        trip.breakMinutes < 5 ||
        trip.breakMinutes > 120) {
      throw const DirectionsException('INVALID_STOP');
    }
    final minimum = Duration(minutes: trip.breakMinutes);
    // Work backwards from the final deadline. Keep the boarding allowance
    // already present in the second route and apply the user's buffer once.
    final onward = (await section(via, to, trip.arriveBy))
        .where(
          (r) =>
              r.legs.isNotEmpty &&
              r.arriveAt.isAfter(r.leaveAt) &&
              !r.arriveAt.isAfter(trip.arriveBy) &&
              r.leaveAt.subtract(minimum).isAfter(now ?? DateTime.now()),
        )
        .toList();
    if (onward.isEmpty) return null;
    final ranked = rankRoutes(onward, prefs);
    final arrivals = <DateTime, List<RouteResult>>{};
    // The router can return hundreds of combinations for a major hub.
    // Bound work per preview, including a late departure for short deadlines.
    final latest = onward.reduce((a, b) => a.leaveAt.isAfter(b.leaveAt) ? a : b);
    for (final second in {latest, ...ranked.take(5)}) {
      final by = second.leaveAt.subtract(minimum);
      final firstOptions = arrivals[by] ??= await section(from, via, by);
      for (final first in firstOptions) {
        if (first.legs.isEmpty ||
            !first.arriveAt.isAfter(first.leaveAt) ||
            first.arriveAt.isAfter(by) ||
            first.feedVersion != second.feedVersion) {
          continue;
        }
        final a = first.knownFare, b = second.knownFare;
        routes.add(
          RouteResult(
            [
              ...first.legs,
              RouteLeg(
                'BREAK',
                null,
                via.name,
                via.name,
                trip.breakMinutes,
                0,
                departAt: first.arriveAt,
                arriveAt: second.leaveAt,
                viaPlaceId: via.id,
              ),
              ...second.legs,
            ],
            first.leaveAt,
            second.arriveAt,
            feedVersion: first.feedVersion,
            totalFareInr: a != null && b != null ? a + b : null,
          ),
        );
      }
    }
  }
  final live = client is GtfsClient && routes.any((route) => !route.walkOnly) ? await client.updates() : null;
  final checked = now ?? DateTime.now();
  final usable = routes
      .where(
        (r) =>
            r.legs.isNotEmpty &&
            _matchesStop(trip, r) &&
            r.arriveAt.isAfter(r.leaveAt) &&
            !r.arriveAt.isAfter(trip.arriveBy) &&
            leaveTime(r, prefs).isAfter(checked),
      )
      .toList();
  if (usable.isEmpty) return null;
  final safe = <RouteResult>[];
  final excluded = <String>{};
  for (final route in usable) {
    final issue = disruption(route, live, trip.arriveBy, checked);
    if (issue == null) {
      safe.add(route);
    } else {
      excluded.add(issue);
    }
  }
  if (excluded.isNotEmpty) onDisruptions?.call(excluded.toList());
  if (safe.isEmpty) throw const DirectionsException('DISRUPTED');
  final ranked = rankRoutes(safe, prefs);
  final previous = cachedRoute(trip);
  final choice = previous?.chosen == true ? ranked.where((r) => r.variant == previous!.variant).firstOrNull : null;
  final best = choice?.asChosen() ?? ranked.first;
  if (onOptions != null) {
    final seen = <String>{};
    final options = ranked.where((r) => seen.add(r.variant)).take(5).toList();
    onOptions(options);
  }
  applyRoute(trip, best, prefs, sourceId(client), checked);
  return best;
}

void applyRoute(Trip trip, RouteResult route, Prefs prefs, String source, DateTime checked) {
  trip
    ..bufferMinutes = prefs.bufferMinutes
    ..leaveAt = leaveTime(route, prefs)
    ..cachedRouteJson = route.toJson()
    ..routeFetchedAt = checked
    ..routeSource = source;
}

/// A route must still include the requested break, even when reusing an
/// offline or previously chosen option. A longer wait at the stop is fine.
bool _matchesStop(Trip trip, RouteResult route) {
  if (!trip.validBreak) return false;
  final legs = route.legs;
  final i = legs.indexWhere((leg) => leg.isBreak);
  if (trip.viaPlaceId == null) return i == -1;
  if (i <= 0 || i == legs.length - 1 || legs.indexWhere((leg) => leg.isBreak, i + 1) != -1) return false;
  final stop = legs[i];
  final start = stop.departAt, end = stop.arriveAt;
  return (stop.viaPlaceId == null || stop.viaPlaceId == trip.viaPlaceId) &&
      stop.from.isNotEmpty &&
      stop.from == stop.to &&
      stop.minutes == trip.breakMinutes &&
      start != null &&
      end != null &&
      start.isAfter(route.leaveAt) &&
      end.isBefore(route.arriveAt) &&
      end.difference(start) >= Duration(minutes: trip.breakMinutes) &&
      !(legs[i - 1].arriveAt?.isAfter(start) ?? false) &&
      !(legs[i + 1].departAt?.isBefore(end) ?? false);
}

/// An unreadable cache must leave the trip editable and refreshable.
RouteResult? cachedRoute(Trip t) {
  if (t.cachedRouteJson == null) return null;
  try {
    final route = RouteResult.fromJson(t.cachedRouteJson!);
    if (route.legs.isEmpty ||
        !_matchesStop(t, route) ||
        route.legs.any((l) => l.minutes < 0) ||
        !route.arriveAt.isAfter(route.leaveAt) ||
        route.arriveAt.isAfter(t.arriveBy)) {
      return null;
    }
    return route;
  } on FormatException {
    return null;
  } on TypeError {
    return null;
  } on RangeError {
    return null;
  } on NoSuchMethodError {
    return null;
  }
}
