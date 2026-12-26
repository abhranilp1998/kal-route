import 'dart:convert';
import 'dart:typed_data';

import 'package:gtfs_realtime_bindings/gtfs_realtime_bindings.dart' as rt;

import '../geo/coordinates.dart';
import 'gtfs_feed.dart';

part 'vehicle_board.dart';

/// Fresh observations only. An absent prediction never implies an on-time trip.
class GtfsRealtimeStatus {
  const GtfsRealtimeStatus({
    required this.observedAt,
    this.canceled = false,
    this.skipped = false,
    this.delaySeconds,
    this.predictedTime,
    this.lat,
    this.lng,
  });

  final DateTime observedAt;
  final bool canceled, skipped;
  final int? delaySeconds;
  final DateTime? predictedTime;
  final double? lat, lng;
}

typedef _Key = (String, int, int); // trip_id, service date, departure from first stop
typedef _Vehicle = ({DateTime stamp, double lat, double lng, int? stopIndex});
typedef _Call = ({int? arrival, int? departure, bool skipped});
typedef _Update = ({DateTime stamp, bool canceled, Map<int, _Call> calls});
typedef _Json = Map<String, dynamic>;

class GtfsRealtime {
  GtfsRealtime._(this.timestamp, this.feedVersion, this.format);

  final DateTime timestamp;
  final String feedVersion, format;
  final _runs = <_Key, _Run>{};
  final _vehicles = <_Key, _Vehicle>{};
  final _updates = <_Key, _Update>{};

  int get matchedTrips => _runs.length;
  int get vehicleCount => _vehicles.length;
  int get updateCount => _updates.length;
  int get busObservations => _runs.entries
      .where((e) => e.value.trip.mode == 'BUS' && (_vehicles.containsKey(e.key) || _timedUpdate(e.key)))
      .length;
  bool _timedUpdate(_Key key) {
    final update = _updates[key];
    return update != null && _timed(update);
  }

  // Cancellations and skipped stops alone cannot establish a live timing feed.
  int get predictionCount => _updates.values.where(_timed).length;
  static bool _timed(_Update u) => u.calls.values.any((c) => c.arrival != null || c.departure != null);

  /// Check actual observation timestamps independently of the HTTP cache or
  /// the feed header, which a relay may refresh without new vehicle data.
  DateTime? get newestObservation {
    DateTime? latest;
    for (final stamp in [
      ..._vehicles.values.map((v) => v.stamp),
      ..._updates.values.where(_timed).map((u) => u.stamp),
    ]) {
      if (latest == null || stamp.isAfter(latest)) latest = stamp;
    }
    return latest;
  }

  bool hasFreshData(DateTime now) =>
      _fresh(timestamp, now) &&
      (_vehicles.values.any((v) => _fresh(v.stamp, now)) ||
          _updates.values.any((u) => _fresh(u.stamp, now) && _timed(u)));

  /// Actual instances sharing the template and service day. They are context
  /// for a headway-based route, never a match to its estimated departure.
  List<({int startTime, GtfsRealtimeStatus status})> nearbyRuns({
    required String tripId,
    required int serviceDate,
    required int stopIndex,
    required DateTime now,
  }) {
    final results = <({int startTime, GtfsRealtimeStatus status})>[];
    for (final entry in _runs.entries) {
      final key = entry.key;
      if (!entry.value.unscheduled ||
          key.$1 != tripId ||
          key.$2 != serviceDate ||
          stopIndex >= entry.value.trip.stops.length - 1) {
        continue;
      }
      final status = forStop(
        tripId: tripId,
        serviceDate: serviceDate,
        startTime: key.$3,
        stopIndex: stopIndex,
        now: now,
      );
      if (status == null || status.canceled || status.skipped) continue;
      if ((_vehicles[key]?.stopIndex ?? -1) > stopIndex) continue;
      final passed = _updates[key]?.calls.entries.any((call) {
        if (call.key < stopIndex) return false;
        final event = call.key == stopIndex ? call.value.departure : call.value.arrival ?? call.value.departure;
        return event != null && _instant(event).isBefore(now);
      });
      if (passed != true) results.add((startTime: key.$3, status: status));
    }
    results.sort((a, b) => a.startTime.compareTo(b.startTime));
    return results;
  }

  /// [stopIndex] is the zero-based position in the trip's stop list.
  /// [startTime] is in seconds from the agency service day origin, even when
  /// the first stop's departure is after 24:00.
  GtfsRealtimeStatus? forStop({
    required String tripId,
    required int serviceDate,
    required int startTime,
    required int stopIndex,
    required DateTime now,
    bool arrival = false,
    bool estimatedStart = false,
  }) {
    // A back-calculated headway estimate cannot identify a particular run.
    if (estimatedStart) return null;
    final key = (tripId, serviceDate, startTime);
    final run = _runs[key];
    if (run == null || stopIndex < 0 || stopIndex >= run.trip.stops.length || !_fresh(timestamp, now)) return null;
    final update = _updates[key];
    final vehicle = _vehicles[key];
    final position = vehicle != null && _fresh(vehicle.stamp, now) ? vehicle : null;
    final timing = update != null && _fresh(update.stamp, now) ? update : null;
    final call = timing?.calls[stopIndex];
    if (timing != null && (timing.canceled || call?.skipped == true)) {
      return GtfsRealtimeStatus(observedAt: timing.stamp, canceled: timing.canceled, skipped: call?.skipped ?? false);
    }
    final seconds = arrival ? call?.arrival : call?.departure;
    if (seconds == null && position == null) return null;
    // Use the older observation when combining records, never the feed's refresh time.
    final stamp = seconds == null || (position != null && position.stamp.isBefore(timing!.stamp))
        ? position!.stamp
        : timing!.stamp;
    return GtfsRealtimeStatus(
      observedAt: stamp,
      predictedTime: seconds == null ? null : _instant(seconds).toLocal(),
      delaySeconds: seconds == null || run.unscheduled ? null : seconds - run.scheduled(stopIndex, arrival),
      lat: position?.lat,
      lng: position?.lng,
    );
  }
}

/// Interpret both wire formats using the same timetable and freshness checks.
/// A binary header starts with 0x0a, which is also whitespace in JSON.
(_Json, String) _snapshot(Uint8List bytes) {
  if (bytes.firstWhere((b) => !const [9, 10, 13, 32].contains(b), orElse: () => -1) == 123 || bytes.first == 0xef) {
    try {
      return (_object(jsonDecode(utf8.decode(bytes))), 'JSON');
    } on FormatException {
      // A binary message may have a 123-byte header.
      if (bytes.first != 10) rethrow;
    }
  }
  try {
    final message = rt.FeedMessage.fromBuffer(bytes);
    if (!message.hasHeader() || !message.header.isInitialized() || message.header.unknownFields.hasField(2)) {
      throw const FormatException('Invalid realtime header');
    }
    final header = _object(message.header.toProto3Json());
    // Bindings 1.2 predate FeedHeader.feed_version. Retain field 4 so that
    // a partner using another static feed cannot silently match local IDs.
    final version = message.header.unknownFields.getField(4);
    if (version != null) {
      if (version.lengthDelimited.length != 1 ||
          version.varints.isNotEmpty ||
          version.fixed32s.isNotEmpty ||
          version.fixed64s.isNotEmpty ||
          version.groups.isNotEmpty) {
        throw const FormatException();
      }
      header['feedVersion'] = utf8.decode(version.lengthDelimited.single);
    }
    final entities = <Object?>[];
    for (final e in message.entity) {
      // Unknown enum values must never be interpreted as SCHEDULED.
      final update = e.tripUpdate;
      final trip = e.hasVehicle() ? e.vehicle.trip : update.trip;
      if (!e.isInitialized() ||
          trip.unknownFields.hasField(4) ||
          update.stopTimeUpdate.any(
            (s) =>
                s.unknownFields.hasField(5) ||
                s.arrival.unknownFields.hasField(4) ||
                s.departure.unknownFields.hasField(4),
          )) {
        entities.add({'id': e.id});
        continue;
      }
      entities.add(e.toProto3Json());
    }
    return (<String, dynamic>{'header': header, 'entity': entities}, 'Protobuf');
  } on Exception {
    throw const FormatException('Invalid GTFS Realtime message');
  }
}

/// Parse a full GTFS-RT 2.0 snapshot.
/// Require a timestamp on both the header and each observation. Invalid
/// individual entities are discarded without relabeling timetable data.
/// https://gtfs.org/documentation/realtime/reference/
/// https://gtfs.org/documentation/realtime/realtime-best-practices/
GtfsRealtime parseGtfsRealtime(Uint8List bytes, GtfsFeed feed, {required DateTime now}) {
  if (bytes.isEmpty || bytes.length > 8 * 1024 * 1024) throw const FormatException('Invalid realtime size');
  final (data, format) = _snapshot(bytes);
  final header = _object(data['header']);
  final version = header['feedVersion'];
  final timestamp = _instant(_int(header['timestamp']));
  if (header['gtfsRealtimeVersion'] != '2.0' ||
      !const [null, 0, 'FULL_DATASET'].contains(header['incrementality']) ||
      (version != null && version != feed.version) ||
      !_fresh(timestamp, now)) {
    throw const FormatException('Stale or incompatible realtime header');
  }
  final entities = data['entity'] ?? const [];
  if (entities is! List) throw const FormatException('Invalid realtime entities');
  final result = GtfsRealtime._(timestamp, feed.version, format);
  final trips = {for (final trip in feed.trips) trip.id: trip};
  final ids = <String>{};
  final ambiguous = <_Key>{};
  final vehicleIds = <_Key, String>{};
  for (final raw in entities) {
    if (raw is! _Json || raw['id'] is! String || (raw['id'] as String).trim().isEmpty) continue;
    if (!ids.add(raw['id'])) throw const FormatException('Duplicate realtime entity ID');
    try {
      final entity = _object(raw);
      final isVehicle = entity['vehicle'] != null;
      if (isVehicle == (entity['tripUpdate'] != null) || (entity['isDeleted'] ?? false) != false) continue;
      final content = _object(entity[isVehicle ? 'vehicle' : 'tripUpdate']);
      final stamp = _instant(_int(content['timestamp']));
      if (!_fresh(stamp, now) || stamp.isAfter(timestamp.add(_skew))) continue;
      final run = _resolve(_object(content['trip']), trips, feed, stamp, isVehicle);
      final key = run.key;
      final vehicleId = content['vehicle'] == null ? null : _object(content['vehicle'])['id'];
      if (vehicleId != null && (vehicleId is! String || vehicleId.isEmpty)) continue;
      if (isVehicle) {
        final vehicle = _position(content, run, stamp);
        if (result._vehicles.containsKey(key)) ambiguous.add(key);
        result._vehicles[key] = vehicle;
      } else {
        final update = _update(content, run, stamp);
        if (result._updates.containsKey(key)) ambiguous.add(key);
        result._updates[key] = update;
      }
      if (vehicleId is String && vehicleIds.putIfAbsent(key, () => vehicleId) != vehicleId) ambiguous.add(key);
      result._runs[key] = run;
    } on FormatException {
      continue;
    }
  }
  for (final key in ambiguous) {
    result._runs.remove(key);
    result._updates.remove(key);
    result._vehicles.remove(key);
  }
  result._vehicles.removeWhere((key, _) => result._updates[key]?.canceled == true);
  return result;
}

// ProtoJSON accepts either the original snake_case or lowerCamelCase field
// names. Reject conflicting aliases instead of silently choosing one.
final _underscore = RegExp(r'_([a-z])');
_Json _object(Object? value) {
  if (value is! _Json) throw const FormatException();
  final row = <String, dynamic>{};
  for (final entry in value.entries) {
    final key = entry.key.replaceAllMapped(_underscore, (m) => m[1]!.toUpperCase());
    if (row.containsKey(key)) throw const FormatException();
    row[key] = entry.value;
  }
  return row;
}

int _int(Object? value) {
  if (value is int) return value;
  if (value is String) return int.parse(value, radix: 10);
  throw const FormatException();
}

DateTime _instant(int value) {
  if (value <= 0 || value > 9999999999) throw const FormatException();
  return DateTime.fromMillisecondsSinceEpoch(value * 1000, isUtc: true);
}

const _skew = Duration(seconds: 5);
bool _fresh(DateTime stamp, DateTime now) =>
    !stamp.isBefore(now.subtract(const Duration(seconds: 90))) && !stamp.isAfter(now.add(_skew));

class _Run {
  _Run(this.feed, this.trip, this.key, this.origin, this.unscheduled, this.canceled);
  final GtfsFeed feed;
  final GtfsTrip trip;
  final _Key key;
  final int origin; // UTC epoch seconds of service midnight + instance offset.
  final bool unscheduled, canceled;

  int scheduled(int index, bool arrival) => origin + (arrival ? trip.arrivals : trip.departures)[index];

  int index(Object? sequence, Object? stopId) {
    String id(int i) => feed.stops[trip.stops[i]].id;
    if (sequence != null) {
      final index = trip.sequences.indexOf(_int(sequence));
      if (index < 0 || (stopId != null && id(index) != stopId)) throw const FormatException();
      return index;
    }
    var found = -1;
    for (var i = 0; i < trip.stops.length; i++) {
      if (id(i) != stopId) continue;
      if (found >= 0) throw const FormatException(); // Loop route needs stop_sequence.
      found = i;
    }
    if (found < 0) throw const FormatException();
    return found;
  }
}

final _time = RegExp(r'^(\d{1,2}):([0-5]\d):([0-5]\d)$');
final _date = RegExp(r'^\d{8}$');

_Run _resolve(_Json descriptor, Map<String, GtfsTrip> trips, GtfsFeed feed, DateTime stamp, bool vehicle) {
  final trip = trips[descriptor['tripId']];
  final date = descriptor['startDate'];
  if (trip == null ||
      date is! String ||
      !_date.hasMatch(date) ||
      descriptor['modifiedTrip'] != null ||
      (descriptor['routeId'] != null && descriptor['routeId'] != trip.routeId) ||
      (descriptor['directionId'] != null && _int(descriptor['directionId']) != trip.directionId)) {
    throw const FormatException();
  }
  final ymd = int.parse(date);
  final day = DateTime.utc(ymd ~/ 10000, ymd ~/ 100 % 100, ymd % 100);
  if (ymd < feed.startDate ||
      ymd > feed.endDate ||
      day.year * 10000 + day.month * 100 + day.day != ymd ||
      !trip.calendar.runsOn(day)) {
    throw const FormatException();
  }

  final rel = descriptor['scheduleRelationship'];
  final canceled = rel == 'CANCELED' || rel == 3;
  var start = trip.departures.first;
  var unscheduled = false;
  final time = descriptor['startTime'];
  if (time != null || trip.frequencies.isNotEmpty) {
    final m = time is String ? _time.firstMatch(time) : null;
    if (m == null) throw const FormatException();
    start = int.parse(m[1]!) * 3600 + int.parse(m[2]!) * 60 + int.parse(m[3]!);
    if (trip.frequencies.isEmpty) {
      if (start != trip.departures.first) throw const FormatException();
    } else {
      final window = trip.frequencies.where((f) => f.start <= start && start < f.end).firstOrNull;
      if (window == null || (window.exact && (start - window.start) % window.headway != 0)) {
        throw const FormatException();
      }
      unscheduled = !window.exact;
    }
  }
  final supported = unscheduled ? rel == 'UNSCHEDULED' || rel == 2 : const [null, 0, 'SCHEDULED'].contains(rel);
  if (canceled ? vehicle : !supported) throw const FormatException();

  final midnight = feed.serviceOrigin(day).millisecondsSinceEpoch ~/ 1000;
  final origin = midnight + start - trip.departures.first;
  final measured = stamp.millisecondsSinceEpoch ~/ 1000;
  // A fresh wrapper around yesterday's completed run is not a live match.
  // Allow early staging for vehicles, advance predictions for the next day,
  // and late arrivals on the previous service day after midnight.
  if (measured < midnight + start - (vehicle ? 1800 : 86400) || measured > origin + trip.arrivals.last + _maxDelay) {
    throw const FormatException();
  }
  return _Run(feed, trip, (trip.id, ymd, start), origin, unscheduled, canceled);
}

_Vehicle _position(_Json vehicle, _Run run, DateTime stamp) {
  final location = _object(vehicle['position']);
  final lat = location['latitude'], lng = location['longitude'];
  if (lat is! num || lng is! num || !validCoordinates(lat.toDouble(), lng.toDouble())) throw const FormatException();
  final stopIndex = vehicle['stopId'] == null && vehicle['currentStopSequence'] == null
      ? null
      : run.index(vehicle['currentStopSequence'], vehicle['stopId']);
  // Reject null-island pins and positions far outside the trip corridor.
  final stops = run.trip.stops.map((index) => run.feed.stops[index]);
  if (!stops.any((s) => s.lat <= lat + 0.05) ||
      !stops.any((s) => s.lat >= lat - 0.05) ||
      !stops.any((s) => s.lng <= lng + 0.05) ||
      !stops.any((s) => s.lng >= lng - 0.05)) {
    throw const FormatException();
  }
  return (stamp: stamp, lat: lat.toDouble(), lng: lng.toDouble(), stopIndex: stopIndex);
}

const _maxDelay = 6 * 3600;
int _delay(Object? value) {
  final seconds = _int(value);
  if (seconds < -_maxDelay || seconds > _maxDelay) throw const FormatException();
  return seconds;
}

int? _event(Object? value, int scheduled, bool unscheduled) {
  if (value == null) return null;
  final event = _object(value);
  if (event['scheduledTime'] != null || (unscheduled && event['delay'] != null)) throw const FormatException();
  final time = event['time'] == null ? scheduled + _delay(event['delay']) : _int(event['time']);
  if (time < scheduled - _maxDelay || time > scheduled + _maxDelay) throw const FormatException();
  return time;
}

_Update _update(_Json update, _Run run, DateTime stamp) {
  if (run.canceled) return (stamp: stamp, canceled: true, calls: const {});
  final rows = update['stopTimeUpdate'];
  if (rows is! List || rows.isEmpty || rows.length > run.trip.stops.length) throw const FormatException();
  var delay = update['delay'] == null ? null : _delay(update['delay']);
  if (run.unscheduled && delay != null) throw const FormatException();

  // Sequences must be in travel order and identify this exact trip.
  final changes = <int, _Json>{};
  var last = -1;
  for (final raw in rows) {
    final change = _object(raw);
    final index = run.index(change['stopSequence'], change['stopId']);
    if (index <= last || change['stopTimeProperties'] != null) throw const FormatException();
    changes[index] = change;
    last = index;
  }

  final calls = <int, _Call>{};
  var previous = 0;
  for (var i = 0; i < run.trip.stops.length; i++) {
    final change = changes[i];
    final scheduledArrival = run.scheduled(i, true), scheduledDeparture = run.scheduled(i, false);
    int? arrival, departure;
    if (change == null) {
      if (delay == null) continue;
      arrival = scheduledArrival + delay;
      departure = scheduledDeparture + delay;
    } else {
      final rel = change['scheduleRelationship'];
      if (rel == 'NO_DATA' || rel == 2) {
        if (change['arrival'] != null || change['departure'] != null) throw const FormatException();
        delay = null;
        continue;
      }
      if (rel == 'SKIPPED' || rel == 1) {
        calls[i] = (arrival: null, departure: null, skipped: true);
        continue; // Preserve the upstream delay for the next served stop.
      }
      if (run.unscheduled ? rel != 'UNSCHEDULED' && rel != 3 : !const [null, 0, 'SCHEDULED'].contains(rel)) {
        throw const FormatException();
      }
      arrival = _event(change['arrival'], scheduledArrival, run.unscheduled);
      departure = _event(change['departure'], scheduledDeparture, run.unscheduled);
      if (arrival == null && departure == null) throw const FormatException();
      if (!run.unscheduled) delay = departure != null ? departure - scheduledDeparture : arrival! - scheduledArrival;
    }
    if ((arrival ?? departure!) < previous || (arrival != null && departure != null && departure < arrival)) {
      throw const FormatException();
    }
    previous = departure ?? arrival!;
    calls[i] = (arrival: arrival, departure: departure, skipped: false);
  }
  if (calls.isEmpty) throw const FormatException();
  return (stamp: stamp, canceled: false, calls: calls);
}
