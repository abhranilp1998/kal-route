import 'dart:convert';

import 'package:flutter/services.dart';

import '../../../core/api/gtfs_feed.dart';
import '../../../core/api/train_report.dart';
import '../../../core/geo/walk_links.dart' show metres;
import 'route_result.dart';

const _ist = Duration(hours: 5, minutes: 30);
DateTime railClock(DateTime instant) => instant.toUtc().add(_ist);
DateTime railDay(DateTime instant) =>
    DateTime.utc(railClock(instant).year, railClock(instant).month, railClock(instant).day);
int railDate(DateTime day) => day.year * 10000 + day.month * 100 + day.day;
String? trainNumber(RouteLeg leg) => leg.mode == 'TRAIN' && leg.ride?.estimated == false
    ? RegExp(r'^rail_([0-9]{5})$').firstMatch(leg.ride!.tripId)?.group(1)
    : null;

/// Identify the service to board, including the direction on the display.
/// Keep the broader corridor in the full stop list.
String boardingLabel(RouteLeg leg) {
  final number = trainNumber(leg);
  if (number == null) return leg.line ?? 'Train';
  final destination = leg.headsign?.trim() ?? '';
  return destination.isEmpty ? 'Train $number' : 'Train $number towards $destination';
}

String? dayRestriction(int date, DateTime now) {
  final day = railDay(now);
  if (date > railDate(day)) return 'Check on the day this train starts in India.';
  if (date < railDate(day.subtract(const Duration(days: 1)))) return 'This service day has passed.';
  return null;
}

class RailStations {
  RailStations(this.version, this.codes);
  final String version;
  final Map<String, String> codes;

  static Future<RailStations> load() async {
    final data = jsonDecode(await rootBundle.loadString('assets/rail-stations.json'));
    return RailStations(data['metadata']['feed_version'], Map<String, String>.from(data['station_codes']));
  }

  /// Only offer a map when a coordinate is plausible for the named station
  /// on this run. This is an approximate reported point, never verified GPS.
  String? positionUrl(GtfsFeed feed, RouteLeg leg, TrainReport report) {
    final point = report.position;
    if (point == null || report.currentStation == null || feed.version != version) return null;
    final trip = feed.trips.where((t) => t.id == leg.ride?.tripId && t.mode == 'TRAIN').firstOrNull;
    if (trip == null) return null;
    for (final index in trip.stops) {
      final station = feed.stops[index];
      if (codes[station.id] != report.currentStation || metres((lat: station.lat, lng: station.lng), point) > 5000) {
        continue;
      }
      return Uri.https('www.openstreetmap.org', '/', {
        'mlat': point.lat.toStringAsFixed(3),
        'mlon': point.lng.toStringAsFixed(3),
      }).toString();
    }
    return null;
  }

  /// Revalidate even a saved leg against the current timetable before sending
  /// its number to a provider. Never derive a station from a line or headsign.
  TrainQuery resolve(GtfsFeed feed, String? version, RouteLeg leg) {
    final ride = leg.ride;
    final number = trainNumber(leg);
    if (version != this.version ||
        version != feed.version ||
        number == null ||
        ride == null ||
        ride.serviceDate < feed.startDate ||
        ride.serviceDate > feed.endDate) {
      throw TrainProblem.mismatch;
    }
    final date = ride.serviceDate;
    final day = DateTime.utc(date ~/ 10000, date ~/ 100 % 100, date % 100);
    final trip = feed.trips.where((t) => t.id == ride.tripId).firstOrNull;
    if (trip == null ||
        trip.mode != 'TRAIN' ||
        trip.frequencies.isNotEmpty ||
        railDate(day) != date ||
        !trip.calendar.runsOn(day) ||
        ride.board < 0 ||
        ride.board >= ride.alight ||
        ride.alight >= trip.stops.length ||
        trip.departures.first != ride.startTime ||
        feed.stops[trip.stops[ride.board]].name != leg.from ||
        feed.stops[trip.stops[ride.alight]].name != leg.to) {
      throw TrainProblem.mismatch;
    }
    final midnight = day.subtract(_ist);
    final departure = midnight.add(Duration(seconds: trip.departures[ride.board]));
    final arrival = midnight.add(Duration(seconds: trip.arrivals[ride.alight]));
    if (leg.departAt?.isAtSameMomentAs(departure) != true ||
        leg.arriveAt?.isAtSameMomentAs(arrival) != true ||
        !arrival.isAfter(departure)) {
      throw TrainProblem.mismatch;
    }
    String code(int index) {
      final value = codes[feed.stops[trip.stops[index]].id];
      if (value == null || !RegExp(r'^[A-Z0-9]{1,8}$').hasMatch(value)) throw TrainProblem.mismatch;
      return value;
    }

    return TrainQuery(
      number: number,
      serviceDate: day.toIso8601String().substring(0, 10),
      origin: code(0),
      terminus: code(trip.stops.length - 1),
      board: code(ride.board),
      alight: code(ride.alight),
      departAt: departure,
      arriveAt: arrival,
      startsBeforeFeed: trip.arrivals.first < trip.departures.first,
      originDeparture: midnight.add(Duration(seconds: trip.departures.first)),
      coveredEndArrival: midnight.add(Duration(seconds: trip.arrivals.last)),
      continuesAt: trip.departures.last > trip.arrivals.last
          ? midnight.add(Duration(seconds: trip.departures.last))
          : null,
    );
  }
}

/// A timetable search. No provider calls. Dates refer to the origin even when
/// the selected stop is reached after midnight.
class LocalRun {
  const LocalRun(this.feed, this.trip, this.day, this.board, {this.destination});
  final GtfsFeed feed;
  final GtfsTrip trip;
  final DateTime day;
  final int board;
  final int? destination;
  int get alight => destination ?? trip.stops.length - 1;

  String name(int index) => feed.stops[trip.stops[index]].name;
  DateTime at(int seconds) => day.subtract(_ist).add(Duration(seconds: seconds));
  DateTime get departure => at(trip.departures[board]);
  DateTime get arrival => at(trip.arrivals[alight]);
  bool get partialStart => trip.arrivals.first < trip.departures.first;
  bool get partialEnd => trip.arrivals.last < trip.departures.last;
  bool get partial => partialStart || partialEnd;
  bool usable(int from, int to) => from < to && trip.departures[from] < trip.arrivals[to];

  RouteLeg leg(int from, int to) => RouteLeg(
    'TRAIN',
    trip.line,
    name(from),
    name(to),
    ((trip.arrivals[to] - trip.departures[from]) / 60).ceil(),
    trip.fare,
    headsign: trip.headsign,
    stops: to - from,
    departAt: at(trip.departures[from]).toLocal(),
    arriveAt: at(trip.arrivals[to]).toLocal(),
    ride: ScheduledRide(
      tripId: trip.id,
      serviceDate: railDate(day),
      startTime: trip.departures.first,
      board: from,
      alight: to,
      estimated: false,
      calls: [for (int i = from + 1; i < to; i++) (name: name(i), at: at(trip.arrivals[i]).toLocal())],
    ),
  );
}

final _numberedTrain = RegExp(r'^rail_[0-9]{5}$');
final _numberSearch = RegExp(r'^(?:train\s*(?:no\.?\s*)?)?#?\s*([0-9]{1,5})$', caseSensitive: false);
final _localDigit = RegExp(r'[০-৯०-९]');
final _junction = RegExp(r'\bjn\.?$');
final _stationSpace = RegExp(r'[\s.\-]+');

String? _trainDigits(String text) {
  final ascii = text.replaceAllMapped(_localDigit, (m) {
    final digit = m[0]!.codeUnitAt(0);
    return (digit - (digit >= 0x09E6 ? 0x09E6 : 0x0966)).toString();
  });
  return _numberSearch.firstMatch(ascii)?.group(1);
}

String _stationKey(String value) =>
    value.toLowerCase().replaceFirst(_junction, 'junction').replaceAll(_stationSpace, '');

Iterable<GtfsTrip> _scheduledTrains(GtfsFeed feed) =>
    feed.trips.where((t) => t.mode == 'TRAIN' && t.frequencies.isEmpty && _numberedTrain.hasMatch(t.id));

Set<int> railStopIndices(GtfsFeed feed) => _scheduledTrains(feed).expand((trip) => trip.stops).toSet();

/// Prefer exact station codes and names to substrings. For example, "BP"
/// must not pick Birshibpur or Madhabpur. Never let a bus stop with the
/// same name or an outdated code map override the rail timetable.
Set<int> matchingRailStops(GtfsFeed feed, RailStations stations, String query, Iterable<int> candidates) {
  final ids = <int>{}, exact = <int>{}, partial = <int>{};
  final text = query.trim();
  final station = _stationKey(text);
  if (station.isEmpty) return {};
  final code = text.toUpperCase();
  for (final i in candidates) {
    final stop = feed.stops[i];
    if (stations.version == feed.version && stations.codes[stop.id] == code) ids.add(i);
    final name = _stationKey(stop.name);
    if (name == station) {
      exact.add(i);
    } else if (name.contains(station)) {
      partial.add(i);
    }
  }
  return ids.isNotEmpty
      ? ids
      : exact.isNotEmpty
      ? exact
      : partial;
}

List<LocalRun> searchLocalTrains(
  GtfsFeed feed,
  RailStations stations,
  DateTime now,
  String search, {
  bool tomorrow = false,
  String destination = '',
}) {
  final text = search.trim();
  final number = _trainDigits(text);
  final byStation = number == null && text.isNotEmpty;
  final to = destination.trim();
  final day = railDay(now).add(Duration(days: tomorrow ? 1 : 0));
  final trains = _scheduledTrains(feed);
  late final railStops = railStopIndices(feed);
  final origins = byStation ? matchingRailStops(feed, stations, text, railStops) : null;
  final exits = to.isEmpty ? null : matchingRailStops(feed, stations, to, railStops);
  if (origins?.isEmpty == true || exits?.isEmpty == true) return [];
  final runs = <LocalRun>[];
  for (final trip in trains) {
    if (number != null && !trip.id.startsWith(number, 5)) continue;
    // A partial name such as "Dum Dum" can match successive stations on
    // the same train. Keep both calls so the later one remains discoverable.
    final last = trip.stops.length - 1;
    for (var board = 0; board < (origins == null ? 1 : last); board++) {
      if (origins != null && !origins.contains(trip.stops[board])) continue;
      final alight = exits == null ? last : trip.stops.indexWhere(exits.contains, board + 1);
      if (alight < 0 || trip.arrivals[alight] <= trip.departures[board]) continue;
      for (final serviceDay in [
        day,
        if ((byStation || !tomorrow) && trip.arrivals.last >= 86400) day.subtract(const Duration(days: 1)),
      ]) {
        if (railDate(serviceDay) < feed.startDate ||
            railDate(serviceDay) > feed.endDate ||
            !trip.calendar.runsOn(serviceDay)) {
          continue;
        }
        final run = LocalRun(feed, trip, serviceDay, board, destination: alight);
        if (number == null && railDay(run.departure) != day) continue;
        if (serviceDay != day && run.arrival.isBefore(now)) continue;
        // Keep earlier departures only for explicit train lookups. A rider
        // may still need a status check after the scheduled departure.
        if (number == null && run.departure.isBefore(now)) continue;
        runs.add(run);
      }
    }
  }
  runs.sort((a, b) {
    if (number?.length == 5) {
      final underway = !a.departure.isAfter(now) && !a.arrival.isBefore(now);
      final alsoUnderway = !b.departure.isAfter(now) && !b.arrival.isBefore(now);
      if (underway != alsoUnderway) return underway ? -1 : 1;
    }
    final earlier = a.departure.isBefore(now);
    final alsoEarlier = b.departure.isBefore(now);
    if (earlier != alsoEarlier) return earlier ? 1 : -1;
    final order = earlier ? b.departure.compareTo(a.departure) : a.departure.compareTo(b.departure);
    return order == 0 ? a.trip.id.compareTo(b.trip.id) : order;
  });
  return runs;
}
