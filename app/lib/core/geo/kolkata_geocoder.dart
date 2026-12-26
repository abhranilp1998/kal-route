import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import 'coordinates.dart';
import 'geocoder.dart';

/// Calcutta Transport's Kolkata place index (ODbL 1.0). Download once on
/// demand, then match locally. Queries and GPS coordinates stay out of the URL.
class KolkataGeocoder implements Geocoder {
  KolkataGeocoder({this._client});

  static final indexUrl = Uri.https('arkodeepg.github.io', '/calcutta-transport/data/places.json');
  final http.Client? _client;
  Future<List<_Entry>>? _index;

  Future<List<_Entry>> _load() async {
    try {
      final response = await (_client?.get(indexUrl) ?? http.get(indexUrl)).timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) throw GeocodingException('Place index unavailable.');
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data case {'meta': {'types': List types}, 'p': List rows}) {
        final entries = <_Entry>[];
        for (final row in rows) {
          if (row case [String name, num lat, num lng, int type, int rank, int areaId, ...]) {
            if (name.trim().isEmpty || !validCoordinates(lat.toDouble(), lng.toDouble())) continue;
            final typeName = type >= 0 && type < types.length && types[type] is String
                ? types[type] as String
                : 'Place';
            final area = areaId >= 0 && areaId < rows.length ? rows[areaId] : null;
            final label = area is List && area.isNotEmpty && area.first is String && area.first != name
                ? '$name, ${area.first}'
                : name;
            final aliases = row.length > 6 && row[6] is String ? (row[6] as String).split('|') : const <String>[];
            entries.add(
              _Entry(
                GeoResult(
                  lat: lat.toDouble(),
                  lng: lng.toDouble(),
                  displayName: '$typeName · $label',
                  shortName: label,
                ),
                [name, ...aliases].map(_normalize).toList(),
                rank.clamp(0, 9),
              ),
            );
          }
        }
        if (entries.isNotEmpty) return entries;
      }
      throw GeocodingException('No valid Kolkata places in the index.');
    } catch (_) {
      _index = null; // A transient outage must not poison later searches.
      rethrow;
    }
  }

  @override
  Future<List<GeoResult>> search(String query, {int limit = 6}) async {
    final q = _normalize(query).replaceFirst(RegExp(r' (kolkata|calcutta)$'), '');
    if (q.length < 3 || limit < 1) return const [];
    final matches = <({int score, GeoResult hit})>[];
    for (final entry in await (_index ??= _load())) {
      final score = entry.matchScore(q);
      if (score > 0) matches.add((score: score, hit: entry.hit));
    }
    matches.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      return a.hit.shortName.compareTo(b.hit.shortName);
    });
    return matches.take(limit).map((m) => m.hit).toList();
  }

  @override
  Future<GeoResult?> reverse(double lat, double lng) async {
    if (!validCoordinates(lat, lng)) throw GeocodingException('Invalid pin.');
    // This index contains landmarks, not street addresses. Keep the pin
    // precise and only offer a "Near" label within 250 m of a named place.
    final metresPerLngDegree = 111320 * math.cos(lat * math.pi / 180);
    var bestSquared = 250.0 * 250;
    GeoResult? nearest;
    for (final entry in await (_index ??= _load())) {
      final dy = (entry.hit.lat - lat) * 111320;
      if (dy.abs() > 250) continue;
      final dx = (entry.hit.lng - lng) * metresPerLngDegree;
      final squared = dx * dx + dy * dy;
      if (squared >= bestSquared) continue;
      bestSquared = squared;
      nearest = entry.hit;
    }
    if (nearest == null) return null;
    return GeoResult(
      lat: lat,
      lng: lng,
      shortName: 'Near ${nearest.shortName}',
      displayName: 'Near ${nearest.displayName}',
    );
  }
}

final _separators = RegExp(r'[\s,./_()\-]+');
String _normalize(String text) => text.toLowerCase().replaceAll(_separators, ' ').trim();

class _Entry {
  const _Entry(this.hit, this.names, this.rank);
  final GeoResult hit;
  final List<String> names;
  final int rank;

  int matchScore(String query) {
    var score = 0;
    for (final name in names) {
      if (name == query) return 50 + rank;
      if (name.startsWith('$query ')) {
        score = math.max(score, 40 + rank);
      } else if (name.startsWith(query)) {
        score = math.max(score, 30 + rank);
      } else if (name.contains(' $query')) {
        score = math.max(score, 20 + rank);
      } else if (name.contains(query)) {
        score = math.max(score, 10 + rank);
      }
    }
    return score;
  }
}
