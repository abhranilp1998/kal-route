import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'coordinates.dart';
import 'geocoder.dart';
import 'kolkata_geocoder.dart';

export 'geocoder.dart';
export 'kolkata_geocoder.dart';

/// Public Nominatim has an app-wide rate limit. The app searches the
/// Kolkata index on device unless a dedicated Nominatim server is configured.
Geocoder geocoderFromEnv({String nominatimUrl = const String.fromEnvironment('NOMINATIM_URL')}) {
  if (nominatimUrl.isNotEmpty) return NominatimGeocoder(baseUrl: nominatimUrl);
  return KolkataGeocoder();
}

/// Per-client safeguards for Nominatim. Aggregate throttling has to be
/// enforced by the operator across all users of the public endpoint
/// (https://operations.osmfoundation.org/policies/nominatim/):
/// * at most 1 request per second (requests are serialised and spaced),
/// * identifies the app with a User-Agent on Android/iOS (browsers forbid
///   setting User-Agent, so on web the browser's UA + Referer identify it),
/// * no search-as-you-type: the UI only searches on submit,
/// * results are cached in memory.
class NominatimGeocoder implements Geocoder {
  NominatimGeocoder({
    this._client,
    this.baseUrl = 'https://nominatim.openstreetmap.org',
    this.minInterval = const Duration(milliseconds: 1100),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const userAgent = 'CommutePlanner (com.abhranil.commute_planner; +https://github.com/abhranilp1998/kal-route)';

  /// Kolkata metropolitan area, used to bias (not restrict) search results.
  static const kolkataViewbox = '88.20,22.75,88.55,22.40';

  final http.Client? _client;
  final String baseUrl;
  final Duration minInterval;
  final DateTime Function() _clock;
  final _cache = <String, Future<Object?>>{};
  Future<void> _queue = Future.value();
  DateTime? _last;
  DateTime? _retryAfter;

  Future<T> _cached<T>(String key, Future<T> Function() fetch) async {
    final hit = _cache[key];
    if (hit != null) return hit as Future<T>;
    if (_cache.length >= 128) _cache.remove(_cache.keys.first);
    final pending = _cache[key] = fetch();
    try {
      return await pending;
    } catch (_) {
      _cache.remove(key);
      rethrow;
    }
  }

  @override
  Future<List<GeoResult>> search(String query, {int limit = 6}) async {
    final q = query.trim();
    if (q.length < 3 || limit < 1) return const [];
    final key = 's:$limit:${q.toLowerCase()}';
    return _cached(key, () async {
      final body = await _get('/search', {
        'q': q,
        'format': 'jsonv2',
        'addressdetails': '1',
        'limit': '$limit',
        'countrycodes': 'in',
        'viewbox': kolkataViewbox,
        'bounded': '0',
        'accept-language': 'en',
      });
      return List.unmodifiable(parseSearch(body).take(limit));
    });
  }

  @override
  Future<GeoResult?> reverse(double lat, double lng) async {
    if (!validCoordinates(lat, lng)) throw GeocodingException('Invalid pin.');
    final key = 'r:${lat.toStringAsFixed(5)},${lng.toStringAsFixed(5)}';
    return _cached(key, () async {
      final body = await _get('/reverse', {
        'lat': lat.toStringAsFixed(6),
        'lon': lng.toStringAsFixed(6),
        'format': 'jsonv2',
        'zoom': '18',
        'addressdetails': '1',
        'accept-language': 'en',
      });
      return parseReverse(body, lat, lng);
    });
  }

  /// Serialises requests and spaces them by [minInterval].
  Future<String> _get(String path, Map<String, String> params) {
    final completer = Completer<String>();
    _queue = _queue.then((_) async {
      try {
        if (_retryAfter?.isAfter(_clock()) == true) throw GeocodingException('Try again later.');
        final last = _last;
        if (last != null) {
          final elapsed = _clock().difference(last);
          final wait = minInterval - (elapsed.isNegative ? Duration.zero : elapsed);
          if (wait > Duration.zero) await Future<void>.delayed(wait);
        }
        final base = Uri.parse(baseUrl);
        if (base.scheme != 'https' ||
            base.host.isEmpty ||
            base.userInfo.isNotEmpty ||
            base.hasQuery ||
            base.hasFragment) {
          throw GeocodingException('Invalid search endpoint.');
        }
        final uri = base.replace(path: '${base.path.replaceFirst(RegExp(r'/$'), '')}$path', queryParameters: params);
        final headers = {if (!kIsWeb) 'User-Agent': userAgent, 'Accept': 'application/json'};
        _last = _clock();
        final res = await (_client?.get(uri, headers: headers) ?? http.get(uri, headers: headers)).timeout(
          const Duration(seconds: 12),
        );
        if (res.statusCode == 429) {
          final seconds = int.tryParse(res.headers['retry-after'] ?? '') ?? 60;
          _retryAfter = _clock().add(Duration(seconds: seconds.clamp(1, 86400)));
        }
        if (res.statusCode != 200) {
          throw GeocodingException('Nominatim HTTP ${res.statusCode}');
        }
        completer.complete(utf8.decode(res.bodyBytes));
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  static List<GeoResult> parseSearch(String body) {
    final list = jsonDecode(body);
    if (list is! List) throw GeocodingException('Invalid search response.');
    final results = <GeoResult>[];
    for (final raw in list.whereType<Map<String, dynamic>>()) {
      final lat = double.tryParse('${raw['lat']}');
      final lng = double.tryParse('${raw['lon']}');
      final label = raw['display_name'];
      if (!validCoordinates(lat, lng) || label is! String || label.trim().isEmpty) continue;
      results.add(GeoResult(lat: lat!, lng: lng!, displayName: label, shortName: shortLabel(raw)));
    }
    if (list.isNotEmpty && results.isEmpty) throw GeocodingException('Invalid search response.');
    return results;
  }

  static GeoResult? parseReverse(String body, double lat, double lng) {
    final j = jsonDecode(body);
    if (j is! Map<String, dynamic>) throw GeocodingException('Invalid address response.');
    if (j.containsKey('error')) return null;
    final latitude = double.tryParse('${j['lat']}') ?? lat;
    final longitude = double.tryParse('${j['lon']}') ?? lng;
    if (!validCoordinates(latitude, longitude) || j['display_name'] is! String) return null;
    return GeoResult(lat: latitude, lng: longitude, displayName: j['display_name'] as String, shortName: shortLabel(j));
  }

  /// "Lake Road, Kalighat" style label from Nominatim address details.
  static String shortLabel(Map<String, dynamic> j) {
    final a = j['address'] is Map ? j['address'] as Map : const {};
    final name = j['name'];
    final first = [
      name,
      a['road'],
      a['pedestrian'],
      a['amenity'],
      a['building'],
    ].whereType<String>().where((s) => s.isNotEmpty).firstOrNull;
    final area = [
      a['neighbourhood'],
      a['suburb'],
      a['quarter'],
      a['city_district'],
      a['city'],
      a['town'],
    ].whereType<String>().where((s) => s.isNotEmpty && s != first).firstOrNull;
    final parts = [first, area].whereType<String>().toList();
    if (parts.isNotEmpty) return parts.join(', ');
    return (j['display_name'] as String? ?? '').split(',').take(2).map((s) => s.trim()).join(', ');
  }
}
