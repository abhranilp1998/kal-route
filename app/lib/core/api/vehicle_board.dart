part of 'gtfs_realtime.dart';

/// A network snapshot is independent of the planner's schedule. IDs only
/// have meaning inside the selected operator's feeds. Never inject this
/// board into GtfsRealtime.forStop or derive a position from a timetable.
class NetworkVehicle {
  const NetworkVehicle(
    this.source,
    this.id,
    this.label,
    this.lat,
    this.lng,
    this.trip,
    this.stop,
    this.status,
    this.observedAt,
    this.publishedAt,
  );
  final String source, id, label, stop, status;
  final double lat, lng;
  final NetworkRun trip;
  final DateTime observedAt, publishedAt;
  bool fresh(DateTime now) => _fresh(observedAt, now) && _fresh(publishedAt, now);
  bool matches(String query) =>
      [id, label, trip.id, trip.route, stop].any((s) => s.toLowerCase().contains(query.trim().toLowerCase()));
}

typedef NetworkRun = ({String id, String route, String day, String start, String direction});
typedef NetworkCall = ({String stop, DateTime? when, int? delay, bool skipped});
typedef NetworkPrediction = ({
  NetworkRun trip,
  String vehicle,
  DateTime observedAt,
  bool canceled,
  List<NetworkCall> calls,
});

class NetworkBoard {
  NetworkBoard(this.source, this.timestamp, this.vehicles, this.predictions);
  final String source;
  final DateTime timestamp;
  final List<NetworkVehicle> vehicles;
  final List<NetworkPrediction> predictions;
  NetworkPrediction? match(NetworkVehicle current, DateTime now) {
    final run = current.trip;
    if (source != current.source ||
        !current.fresh(now) ||
        !_fresh(timestamp, now) ||
        run.id.isEmpty ||
        run.day.isEmpty) {
      return null;
    }
    final matched = predictions
        .where(
          (p) =>
              p.trip.id == run.id &&
              p.trip.day == run.day &&
              p.trip.start == run.start &&
              (p.trip.route.isEmpty || run.route.isEmpty || p.trip.route == run.route) &&
              (p.trip.direction.isEmpty || run.direction.isEmpty || p.trip.direction == run.direction) &&
              (p.vehicle.isEmpty || p.vehicle == current.id) &&
              _fresh(p.observedAt, now),
        )
        .toList();
    return matched.length == 1 ? matched.single : null;
  }
}

String _field(Object? v) {
  if (v == null) return '';
  if (v is! String && v is! int) throw const FormatException();
  final s = v.toString().trim();
  if (s.length > 180 || s.contains(RegExp(r'[\x00-\x1f]'))) throw const FormatException();
  return s;
}

NetworkRun _networkRun(_Json data) {
  final t = _object(data['trip'] ?? <String, dynamic>{});
  final date = _field(t['startDate']);
  if (date.isNotEmpty &&
      (!_date.hasMatch(date) ||
          DateTime.tryParse(date)?.toIso8601String().substring(0, 10).replaceAll('-', '') != date)) {
    throw const FormatException();
  }
  final start = _field(t['startTime']);
  if (start.isNotEmpty && !_time.hasMatch(start)) throw const FormatException();
  return (
    id: _field(t['tripId']),
    route: _field(t['routeId']),
    day: date,
    start: start,
    direction: _field(t['directionId']),
  );
}

/// Decode only timestamped observations. Keep unknown, duplicate or stale
/// vehicles off the map, even when the wrapper timestamp is current.
NetworkBoard parseNetworkBoard(({Uint8List bytes, String source, DateTime now}) input) {
  if (input.bytes.isEmpty || input.bytes.length > 4 * 1024 * 1024) throw const FormatException();
  final (data, _) = _snapshot(input.bytes);
  final header = _object(data['header']);
  final stamp = _instant(_int(header['timestamp']));
  if (header['gtfsRealtimeVersion'] != '2.0' || !const [null, 0, 'FULL_DATASET'].contains(header['incrementality'])) {
    throw const FormatException();
  }
  if (!_fresh(stamp, input.now)) throw const FormatException('Expired feed');
  final entities = data['entity'] ?? const [];
  if (entities is! List || entities.length > 25000) throw const FormatException();
  final ids = <String>{}, ambiguous = <String>{}, duplicates = <String>{};
  // Some networks assign a shared placeholder ID to offline vehicles.
  // Exclude every ambiguous record, keeping the independent reports usable.
  for (final raw in entities) {
    if (raw is _Json && raw['id'] is String && !ids.add(raw['id'])) ambiguous.add(raw['id']);
  }
  final vehicles = <String, NetworkVehicle>{};
  final updates = <NetworkPrediction>[];
  for (final raw in entities) {
    if (raw is! _Json || raw['id'] is! String || (raw['id'] as String).trim().isEmpty) continue;
    if (ambiguous.contains(raw['id'])) continue;
    try {
      final e = _object(raw);
      if (e['isDeleted'] == true || (e['vehicle'] == null) == (e['tripUpdate'] == null)) continue;
      final record = _object(e['vehicle'] ?? e['tripUpdate']);
      final observed = _instant(_int(record['timestamp']));
      if (!_fresh(observed, input.now) || observed.isAfter(stamp.add(_skew))) continue;
      final descriptor = _object(record['vehicle'] ?? <String, dynamic>{});
      final trip = _networkRun(record);
      final rel = _object(record['trip'] ?? <String, dynamic>{})['scheduleRelationship'];
      final id = _field(descriptor['id']);
      if (e['vehicle'] != null) {
        final pos = _object(record['position']);
        if (pos['latitude'] is! num || pos['longitude'] is! num || const [3, 7, 'CANCELED', 'DELETED'].contains(rel)) {
          continue;
        }
        final lat = (pos['latitude'] as num).toDouble(), lng = (pos['longitude'] as num).toDouble();
        if (id.isEmpty || !validCoordinates(lat, lng) || (lat == 0 && lng == 0)) continue;
        if (vehicles.containsKey(id)) duplicates.add(id);
        final label = _field(descriptor['label']);
        final status = switch (record['currentStatus']) {
          'STOPPED_AT' || 1 => 'At stop',
          'INCOMING_AT' || 0 => 'Approaching stop',
          'IN_TRANSIT_TO' || 2 => 'Towards stop',
          _ => 'Stop',
        };
        vehicles[id] = NetworkVehicle(
          input.source,
          id,
          label.isEmpty ? id : label,
          lat,
          lng,
          trip,
          _field(record['stopId']),
          status,
          observed,
          stamp,
        );
      } else {
        if (trip.day.isEmpty || trip.id.isEmpty || !const [null, 0, 3, 'SCHEDULED', 'CANCELED'].contains(rel)) continue;
        final calls = <NetworkCall>[];
        final rows = record['stopTimeUpdate'] ?? const [];
        if (rows is! List) continue;
        for (final row in rows) {
          final item = _object(row);
          final stop = _field(item['stopId']);
          final relation = item['scheduleRelationship'];
          if (stop.isEmpty || !const [null, 0, 1, 'SCHEDULED', 'SKIPPED'].contains(relation)) continue;
          final skipped = relation == 'SKIPPED' || relation == 1;
          final event = _object(item['arrival'] ?? item['departure'] ?? <String, dynamic>{});
          final when = event['time'] == null ? null : _instant(_int(event['time']));
          if (!skipped &&
              (when == null || when.isBefore(input.now) || when.difference(input.now) > const Duration(hours: 24))) {
            continue;
          }
          calls.add((
            stop: stop,
            when: skipped ? null : when,
            delay: skipped || event['delay'] == null ? null : _delay(event['delay']),
            skipped: skipped,
          ));
        }
        updates.add((
          trip: trip,
          vehicle: id,
          observedAt: observed,
          canceled: rel == 3 || rel == 'CANCELED',
          calls: calls,
        ));
      }
    } on FormatException {
      continue;
    }
  }
  vehicles.removeWhere((id, _) => duplicates.contains(id));
  return NetworkBoard(input.source, stamp, vehicles.values.toList(), updates);
}
