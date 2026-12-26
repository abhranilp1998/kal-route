import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:csv/csv.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../geo/coordinates.dart';

/// Compact in-memory timetable. Stop references are indices into [stops].
class GtfsFeed {
  const GtfsFeed({
    required this.stops,
    required this.trips,
    required this.transfers,
    required this.version,
    required this.startDate,
    required this.endDate,
    this.zone = defaultZone,
  });

  final List<GtfsStop> stops;
  final List<GtfsTrip> trips;
  final List<GtfsTransfer> transfers;
  final String version;
  final int startDate, endDate; // Inclusive YYYYMMDD.
  // Older local archives and test fixtures without agency metadata.
  static const defaultZone = 'Asia/Kolkata';
  final String zone;
  DateTime agencyTime(DateTime instant) => tz.TZDateTime.from(instant, _location(zone));
  // GTFS measures scheduled seconds from local noon minus twelve hours.
  // Construct noon in the agency zone, then subtract elapsed hours in UTC.
  DateTime serviceOrigin(DateTime date) {
    // Return a core DateTime so .toLocal() uses the rider's device zone.
    final noon = tz.TZDateTime(_location(zone), date.year, date.month, date.day, 12);
    return DateTime.fromMillisecondsSinceEpoch(
      noon.millisecondsSinceEpoch,
      isUtc: true,
    ).subtract(const Duration(hours: 12));
  }
}

bool _zonesLoaded = false;
tz.Location _location(String name) {
  if (!_zonesLoaded) {
    tzdata.initializeTimeZones();
    _zonesLoaded = true;
  }
  try {
    return tz.getLocation(name);
  } on tz.LocationNotFoundException {
    throw const FormatException('Unknown agency timezone');
  }
}

class GtfsStop {
  const GtfsStop(this.id, this.name, this.lat, this.lng);

  final String id, name;
  final double lat, lng;
}

class GtfsTransfer {
  const GtfsTransfer(this.from, this.to, this.seconds);

  final int from, to, seconds;
}

class GtfsTrip {
  const GtfsTrip({
    required this.id,
    this.routeId,
    this.directionId,
    this.sequences = const [],
    required this.mode,
    required this.line,
    required this.headsign,
    this.fare,
    required this.stops,
    required this.arrivals,
    required this.departures,
    required this.frequencies,
    required this.calendar,
  });

  final String id, mode, line, headsign;
  final String? routeId;
  final int? directionId;
  // Original stop_sequence values may be sparse and need not start at 1.
  final List<int> sequences;
  final int? fare;
  final List<int> stops;
  // Seconds from the start of the service day. Overnight trips can exceed 86400.
  final List<int> arrivals, departures;
  final List<GtfsFrequency> frequencies;
  final GtfsCalendar calendar;
}

class GtfsFrequency {
  const GtfsFrequency(this.start, this.end, this.headway, this.exact);

  final int start, end, headway;
  final bool exact;
}

class GtfsCalendar {
  const GtfsCalendar(this.startDate, this.endDate, this.weekdays, {this.exceptions = const {}});

  final int startDate, endDate, weekdays; // Monday is bit 0.
  final Map<int, bool> exceptions;

  bool runsOn(DateTime day) {
    final date = day.year * 10000 + day.month * 100 + day.day;
    return exceptions[date] ?? (date >= startDate && date <= endDate && (weekdays & (1 << (day.weekday - 1))) != 0);
  }
}

/// Read the Calcutta Transport schedule directly from its ZIP in memory.
/// No files are extracted to disk. Reject the entire update on broken
/// references or unsupported constraints so it cannot silently invent trips.
/// https://gtfs.org/documentation/schedule/reference/
GtfsFeed parseGtfs(Uint8List bytes) {
  if (bytes.isEmpty || bytes.length > 8 * 1024 * 1024) throw const FormatException('Unexpected GTFS download size');
  final decoder = ZipDecoder();
  final archive = decoder.decodeBytes(bytes, verify: true);
  if (decoder.directory.fileHeaders.length != archive.length) throw const FormatException('Duplicate GTFS file');
  var size = 0;
  for (final file in archive) {
    size += file.size;
    if (file.isSymbolicLink || file.size < 0 || size > 32 * 1024 * 1024) {
      throw const FormatException('Invalid GTFS ZIP');
    }
  }

  String? agencyZone;
  for (final agency in _rows(archive, 'agency', optional: true)) {
    final raw = agency.read('agency_timezone');
    final zone = raw == 'Asia/Calcutta' ? GtfsFeed.defaultZone : raw;
    if (agencyZone != null && agencyZone != zone) throw const FormatException('Conflicting agency timezones');
    _location(zone);
    agencyZone = zone;
  }
  final info = _rows(archive, 'feed_info');
  if (info.length != 1) throw const FormatException('Expected one GTFS feed');
  final start = info.single.date('feed_start_date'), end = info.single.date('feed_end_date');
  if (end < start) throw const FormatException('Invalid feed dates');

  final stopIndices = <String, int>{};
  final stops = <GtfsStop>[];
  for (final row in _rows(archive, 'stops')) {
    final id = row.read('stop_id');
    final lat = double.parse(row.read('stop_lat')), lng = double.parse(row.read('stop_lon'));
    if (!validCoordinates(lat, lng)) throw const FormatException('Invalid stop location');
    _insert(stopIndices, id, stops.length);
    stops.add(GtfsStop(id, row.read('stop_name'), lat, lng));
  }

  final routes = <String, ({String mode, String line})>{};
  for (final row in _rows(archive, 'routes')) {
    final id = row.read('route_id');
    final mode = switch (row.read('route_type')) {
      '0' => 'TRAM',
      '1' => 'METRO',
      '2' => 'TRAIN',
      '3' => id.startsWith('auto_') || row.optional('agency_id') == 'share_auto' ? 'AUTO' : 'BUS',
      '4' => 'FERRY',
      _ => 'OTHER',
    };
    _insert(routes, id, (mode: mode, line: row.optional('route_short_name') ?? row.read('route_long_name')));
  }

  final calendars = _calendars(archive);
  final fares = _fares(archive);
  final trips = <String, GtfsTrip>{};
  for (final row in _rows(archive, 'trips')) {
    final id = row.read('trip_id');
    final routeId = row.read('route_id');
    final route = routes[routeId] ?? (throw const FormatException('Unknown route'));
    final calendar = calendars[row.read('service_id')] ?? (throw const FormatException('Unknown service'));
    _insert(
      trips,
      id,
      GtfsTrip(
        id: id,
        routeId: routeId,
        directionId: row.optional('direction_id') == null ? null : row.nonNegative('direction_id'),
        sequences: [],
        mode: route.mode,
        line: route.line,
        headsign: row.optional('trip_headsign') ?? '',
        fare: fares[routeId],
        stops: [],
        arrivals: [],
        departures: [],
        frequencies: [],
        calendar: calendar,
      ),
    );
  }
  _readTimes(archive, trips, stopIndices);

  final transfers = <GtfsTransfer>[];
  for (final row in _rows(archive, 'transfers', optional: true)) {
    // This feed uses directed minimum-time interchanges only.
    if (row.read('transfer_type') != '2') throw const FormatException('Unsupported transfer restriction');
    transfers.add(
      GtfsTransfer(
        row.stop(stopIndices, 'from_stop_id'),
        row.stop(stopIndices, 'to_stop_id'),
        row.nonNegative('min_transfer_time'),
      ),
    );
  }
  return GtfsFeed(
    zone: agencyZone ?? GtfsFeed.defaultZone,
    stops: stops,
    trips: trips.values.toList(growable: false),
    transfers: transfers,
    version: info.single.optional('feed_version') ?? '$start',
    startDate: start,
    endDate: end,
  );
}

const _week = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];

Map<String, GtfsCalendar> _calendars(Archive archive) {
  final exceptions = <String, Map<int, bool>>{};
  for (final row in _rows(archive, 'calendar_dates', optional: true)) {
    final dates = exceptions.putIfAbsent(row.read('service_id'), () => {});
    final added = switch (row.read('exception_type')) {
      '1' => true,
      '2' => false,
      _ => throw const FormatException('Invalid calendar exception'),
    };
    _insert(dates, row.date('date'), added);
  }
  final calendars = <String, GtfsCalendar>{};
  for (final row in _rows(archive, 'calendar', optional: true)) {
    final id = row.read('service_id');
    final start = row.date('start_date'), end = row.date('end_date');
    if (end < start) throw const FormatException('Invalid calendar dates');
    var mask = 0;
    for (var i = 0; i < _week.length; i++) {
      final value = row.read(_week[i]);
      if (value != '0' && value != '1') throw const FormatException('Invalid weekday');
      if (value == '1') mask |= 1 << i;
    }
    _insert(calendars, id, GtfsCalendar(start, end, mask, exceptions: exceptions.remove(id) ?? const {}));
  }
  for (final entry in exceptions.entries) {
    // Some services run only on the explicitly listed dates.
    calendars[entry.key] = GtfsCalendar(0, 0, 0, exceptions: entry.value);
  }
  return calendars;
}

Map<String, int> _fares(Archive archive) {
  final prices = <String, int>{}, fares = <String, int>{};
  for (final row in _rows(archive, 'fare_attributes', optional: true)) {
    if (row.read('currency_type') != 'INR') continue;
    final price = double.parse(row.read('price'));
    if (!price.isFinite || price < 0) throw const FormatException('Invalid fare');
    _insert(prices, row.read('fare_id'), price.round());
  }
  for (final row in _rows(archive, 'fare_rules', optional: true)) {
    // Only flat, route-wide fares are represented by this app.
    if (['origin_id', 'destination_id', 'contains_id'].any((key) => row.optional(key) != null)) continue;
    final price = prices[row.read('fare_id')];
    final route = row.optional('route_id');
    if (price != null && route != null) _insert(fares, route, price);
  }
  return fares;
}

typedef _Call = ({int sequence, int stop, int arrival, int departure});

void _readTimes(Archive archive, Map<String, GtfsTrip> trips, Map<String, int> stops) {
  final calls = <String, List<_Call>>{};
  for (final row in _rows(archive, 'stop_times')) {
    final id = row.read('trip_id');
    if (!trips.containsKey(id)) throw const FormatException('Unknown stop_times trip');
    if ((row.optional('pickup_type') ?? '0') != '0' || (row.optional('drop_off_type') ?? '0') != '0') {
      throw const FormatException('Unsupported boarding restriction');
    }
    (calls[id] ??= []).add((
      sequence: row.nonNegative('stop_sequence'),
      stop: row.stop(stops, 'stop_id'),
      arrival: row.seconds('arrival_time'),
      departure: row.seconds('departure_time'),
    ));
  }

  for (final row in _rows(archive, 'frequencies', optional: true)) {
    final trip = trips[row.read('trip_id')] ?? (throw const FormatException('Unknown frequency trip'));
    final start = row.seconds('start_time'), end = row.seconds('end_time');
    final headway = row.nonNegative('headway_secs');
    final exact = row.optional('exact_times') ?? '0';
    if (start >= end || headway == 0 || (exact != '0' && exact != '1')) throw const FormatException('Bad frequency');
    trip.frequencies.add(GtfsFrequency(start, end, headway, exact == '1'));
  }

  for (final trip in trips.values) {
    final rows = calls[trip.id];
    if (rows == null || rows.length < 2) throw const FormatException('Trip needs at least two stops');
    rows.sort((a, b) => a.sequence.compareTo(b.sequence));
    var sequence = -1, departure = 0;
    for (final call in rows) {
      if (call.sequence == sequence || call.arrival < departure || call.departure < call.arrival) {
        throw const FormatException('Invalid stop order or time');
      }
      trip.stops.add(call.stop);
      trip.sequences.add(call.sequence);
      trip.arrivals.add(call.arrival);
      trip.departures.add(call.departure);
      sequence = call.sequence;
      departure = call.departure;
    }
    trip.frequencies.sort((a, b) => a.start.compareTo(b.start));
    var end = 0;
    for (final f in trip.frequencies) {
      if (f.start < end) throw const FormatException('Overlapping frequencies');
      end = f.end;
    }
  }
}

void _insert<K, V>(Map<K, V> map, K key, V value) {
  if (map.containsKey(key)) throw const FormatException('Duplicate GTFS identifier');
  map[key] = value;
}

List<CsvRow> _rows(Archive archive, String name, {bool optional = false}) {
  final file = archive.findFile('$name.txt');
  if (file == null && optional) return const [];
  if (file == null || !file.isFile) throw FormatException('Missing $name.txt');
  final text = utf8.decode(file.content);
  file.clear();
  // Never auto-detect types. IDs and service codes can start with zeros.
  const decoder = CsvDecoder(fieldDelimiter: ',', parseHeaders: true);
  final rows = decoder.convert(text).cast<CsvRow>();
  if (rows.isEmpty && !optional) throw FormatException('Empty $name.txt');
  if (rows.any((row) => row.headerMap.length != row.length)) throw FormatException('Bad row in $name.txt');
  return rows;
}

final _clock = RegExp(r'^(\d{1,2}):([0-5]\d):([0-5]\d)$');
final _date = RegExp(r'^\d{8}$');

extension on CsvRow {
  String? optional(String key) {
    final value = (this[key] as String?)?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  String read(String key) => optional(key) ?? (throw FormatException('Missing $key'));

  int stop(Map<String, int> stops, String key) => stops[read(key)] ?? (throw const FormatException('Unknown stop'));

  int nonNegative(String key) {
    final number = int.parse(read(key), radix: 10);
    if (number < 0) throw FormatException('Invalid $key');
    return number;
  }

  int date(String key) {
    final value = read(key);
    if (!_date.hasMatch(value)) throw FormatException('Invalid $key');
    final date = DateTime.parse('${value}T00:00:00Z');
    final ymd = int.parse(value);
    if (date.year * 10000 + date.month * 100 + date.day != ymd) throw FormatException('Invalid $key');
    return ymd;
  }

  int seconds(String key) {
    final time = _clock.firstMatch(read(key));
    if (time == null) throw FormatException('Invalid $key');
    return int.parse(time[1]!) * 3600 + int.parse(time[2]!) * 60 + int.parse(time[3]!);
  }
}
