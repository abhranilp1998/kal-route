import 'dart:async';
import 'dart:convert';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../../../core/geo/coordinates.dart';
import '../../../core/api/gtfs_client.dart';
import '../../../core/api/directions_client.dart';

class IndiaSystem {
  const IndiaSystem(
    this.id,
    this.name,
    this.state,
    this.map, {
    required this.gps,
    required this.arrivals,
    required this.schedule,
    this.aliases = '',
  });
  final String id, name, state, map, aliases;
  final bool gps, arrivals, schedule;
  String get coverage => arrivals
      ? 'Bus GPS & arrivals'
      : gps
      ? 'Bus GPS'
      : 'Timetable only';
  List<IndiaQuery> get choices => [if (gps) IndiaQuery.route, if (schedule) IndiaQuery.stop, if (gps) IndiaQuery.bus];
  bool matches(String s) => '$name $id $state $aliases'.toLowerCase().contains(s.trim().toLowerCase());
  static Future<List<IndiaSystem>> list() async {
    final items = jsonDecode(await rootBundle.loadString('assets/india_transit.json')) as List;
    return [
      for (final row in items)
        IndiaSystem(
          row['id'],
          row['name'],
          row['state'] ?? '',
          row['map'],
          gps: row['live_buses'],
          arrivals: row['live_arrivals'],
          schedule: row['timetable_tools'],
          aliases: row['aliases'] ?? '',
        ),
    ];
  }
}

enum IndiaQuery { route, stop, bus }

String normaliseTransitQuery(String query) {
  const zeros = [0x966, 0x9e6, 0xa66, 0xae6, 0xb66, 0xbe6, 0xc66, 0xce6, 0xd66, 0x6f0, 0x660];
  return String.fromCharCodes(
    query.trim().runes.map((code) {
      for (final zero in zeros) {
        if (code >= zero && code < zero + 10) return 48 + code - zero;
      }
      return code;
    }),
  ).replaceAll(RegExp(r'\s+'), ' ');
}

typedef IndiaDeparture = ({String route, String towards, String at, String bus, int? delay, int? minutes});

class IndiaResult {
  IndiaResult(this.at, this.stop, this.vehicles, this.live, this.scheduled, this.feed);
  final DateTime at;
  final String stop;
  final List<NetworkVehicle> vehicles;
  final List<IndiaDeparture> live, scheduled;
  final DateTime? feed;
  bool fresh(DateTime now) => feed != null && !now.isBefore(at) && now.difference(feed!).inSeconds < 90;
  List<IndiaDeparture> arrivals(DateTime now) =>
      fresh(now) ? live.where((d) => now.difference(at).inSeconds < (d.minutes! + 1) * 60).toList() : [];
}

/// Public, rider-initiated Transit API lookups. Never send a phone position or
/// poll this service from each handset. No coordinates enter the trip store.
class IndiaTransit {
  IndiaTransit({this.client, DateTime Function()? clock}) : _clock = clock ?? DateTime.now;
  final http.Client? client;
  final DateTime Function() _clock;
  Future<IndiaResult> check(IndiaSystem system, IndiaQuery mode, String text) async {
    final query = normaliseTransitQuery(text);
    if (!system.choices.contains(mode) ||
        query.isEmpty ||
        query.length > 90 ||
        RegExp(r'^[-+]?\d+(\.\d+)?\s*,\s*[-+]?\d+(\.\d+)?$').hasMatch(query)) {
      throw const DirectionsException('BAD_SEARCH');
    }
    final stop = mode == IndiaQuery.stop;
    final uri = Uri.https('api.reclaim.city', '/transit/v1/${stop ? 'departures' : 'buses'}', {
      'system': system.id,
      mode.name: query,
    });
    final httpClient = client ?? http.Client();
    final sent = _clock();
    Future<IndiaResult> get() async {
      final response = await httpClient.send(http.Request('GET', uri)..followRedirects = false);
      if ([400, 404, 422].contains(response.statusCode)) throw const DirectionsException('NO_MATCH');
      if (response.statusCode != 200) throw DirectionsException('HTTP_${response.statusCode}');
      final buffer = BytesBuilder(copy: false);
      await for (final part in response.stream) {
        if (buffer.length + part.length > 1024 * 1024) throw const FormatException();
        buffer.add(part);
      }
      final data = jsonDecode(utf8.decode(buffer.takeBytes()));
      if (data is! Map<String, dynamic> || data['system'] != system.id) throw const FormatException();
      // The endpoint caches answers for up to 15s. Count the possible cache
      // age and network latency against freshness, even on CORS responses.
      return _decode(data, system, mode, query, sent);
    }

    try {
      return await get().timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw const DirectionsException('TIMEOUT');
    } finally {
      if (client == null) httpClient.close();
    }
  }
}

String _label(dynamic value) => value is String && value.length <= 360 ? value.trim() : '';
List<Map<String, dynamic>> _rows(dynamic v) => v is List ? v.whereType<Map<String, dynamic>>().take(100).toList() : [];
DateTime? _age(dynamic age, DateTime sent) =>
    age is num && age.isFinite && age >= 0 && age < 90 ? sent.subtract(Duration(seconds: age.ceil() + 15)) : null;

IndiaResult _decode(Map<String, dynamic> data, IndiaSystem system, IndiaQuery mode, String query, DateTime sent) {
  final vehicles = <String, NetworkVehicle>{};
  final scheduled = <IndiaDeparture>[], live = <IndiaDeparture>[];
  String stop = '';
  DateTime? feed;
  if (mode != IndiaQuery.stop) {
    if (data['buses'] is! List) throw const FormatException();
    feed = _age(data['feed_age_s'], sent);
    final ambiguous = <String>{};
    for (final row in _rows(data['buses'])) {
      final stamp = _age(row['fix_age_s'], sent);
      final lat = row['lat'], lng = row['lon'];
      final bus = _label(row['bus']);
      if (stamp == null ||
          feed == null ||
          bus.isEmpty ||
          lat is! num ||
          lng is! num ||
          !validCoordinates(lat.toDouble(), lng.toDouble()) ||
          (lat == 0 && lng == 0)) {
        continue;
      }
      if (mode == IndiaQuery.bus && bus.replaceAll(' ', '').toLowerCase() != query.replaceAll(' ', '').toLowerCase()) {
        continue;
      }
      if (vehicles.containsKey(bus)) ambiguous.add(bus);
      final details = [
        _label(row['service']),
        if (row['ac'] == true) 'AC',
        if (row['electric'] == true) 'Electric',
        if (row['low_floor'] == true) 'Low floor',
      ].where((s) => s.isNotEmpty);
      vehicles[bus] = NetworkVehicle(
        system.id,
        bus,
        bus,
        lat.toDouble(),
        lng.toDouble(),
        (id: _label(row['trip_id']), route: _label(row['route']), day: '', start: '', direction: ''),
        '',
        details.join(' · '),
        stamp,
        feed,
      );
    }
    vehicles.removeWhere((id, _) => ambiguous.contains(id));
  } else {
    if (data['stop'] is! Map || (stop = _label(data['stop']['name'])).isEmpty) throw const FormatException();
    final predictions = data['live'], timetable = data['timetable'];
    if (predictions is Map && system.arrivals) feed = _age(predictions['feed_age_s'], sent);
    void add(dynamic entries, bool predicted) {
      for (final row in _rows(entries)) {
        final at = _label(row['at']), route = _label(row['route']);
        final delay = row['delay_min'], minutes = row['in_min'];
        if (!RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(at) || route.isEmpty) continue;
        if (predicted && (minutes is! int || minutes < 0 || minutes > 180)) continue;
        (predicted ? live : scheduled).add((
          route: route,
          towards: _label(row['towards']),
          at: at,
          bus: _label(row['bus']),
          delay: predicted && delay is int && delay.abs() <= 360 ? delay : null,
          minutes: predicted ? minutes as int : null,
        ));
      }
    }

    if (predictions is Map && feed != null) add(predictions['buses'], true);
    if (timetable is Map) add(timetable['departures'], false);
  }
  final usable = vehicles.values.where((v) => v.fresh(sent)).toList()
    ..sort((a, b) => b.observedAt.compareTo(a.observedAt));
  return IndiaResult(sent, stop, usable, live, scheduled, feed);
}
