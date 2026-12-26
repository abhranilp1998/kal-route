import 'dart:async';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/route/data/route_result.dart';
import '../geo/coordinates.dart';
import '../geo/walk_links.dart';
import 'directions_client.dart';
import 'directions_source.dart';
import 'gtfs_feed.dart';
import 'gtfs_router.dart';
import 'gtfs_realtime.dart';

export 'gtfs_feed.dart';
export 'gtfs_realtime.dart';

String feedMessage(Object e) => switch (e) {
  DirectionsException(status: 'INVALID_ENDPOINT') =>
    'Use a public HTTPS URL without credentials, query parameters or a fragment.',
  DirectionsException(status: 'TIMEOUT') => 'The provider did not respond in time.',
  DirectionsException(status: 'INVALID_REALTIME') =>
    'Expected a fresh, complete GTFS Realtime 2.0 feed in Protobuf or JSON. Check timestamps and format.',
  DirectionsException(status: 'INVALID_RESPONSE') => 'The feed is unreadable or too large.',
  DirectionsException(status: 'UNVERIFIED') => 'Test this address again to verify fresh matching data.',
  DirectionsException(status: 'PERSISTENCE') => 'Could not save feed settings on this device.',
  DirectionsException(status: 'CORS') => 'The endpoint does not allow reads from the web app.',
  DirectionsException(status: 'HTTP_429') => 'The provider is rate limiting requests. Try again later.',
  DirectionsException(status: final status) when status.startsWith('HTTP_') =>
    'Provider returned HTTP ${status.substring(5)}.',
  _ => 'Feed unavailable. Check your connection and provider settings.',
};

bool validFeedUrl(String url) {
  if (url.length > 2048 || url.contains(RegExp(r'[\s\\]')) || !url.startsWith('https://')) return false;
  final uri = Uri.tryParse(url);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.host.isEmpty ||
      uri.port != 443 ||
      url.substring(8).split('/').first.contains('@')) {
    return false;
  }
  final host = uri.host.toLowerCase();
  return host.length <= 253 &&
      host.contains('.') &&
      !host.endsWith('.local') &&
      !host.endsWith('.localhost') &&
      RegExp(r'\.[a-z]{2,}$').hasMatch(host) &&
      host.split('.').every((label) => RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$').hasMatch(label));
}

/// The same public schedule is requested for every journey. Neither the pins
/// nor the requested arrival time is sent to the server.
class GtfsClient implements DirectionsSource {
  GtfsClient({
    http.Client? httpClient,
    this.realtimeUrl = defaultRealtimeUrl,
    this.timeout = const Duration(seconds: 20),
    DateTime Function()? clock,
    this.endpoint = const String.fromEnvironment('GTFS_URL', defaultValue: defaultFeed),
  }) : _http = httpClient,
       _clock = clock ?? DateTime.now;

  static const defaultFeed =
      'https://raw.githubusercontent.com/arkodeepg/calcutta-transport/main/gtfs/calcutta-transport-gtfs.zip';
  static const defaultRealtimeUrl = String.fromEnvironment('GTFS_RT_URL');
  static const _pref = 'kal_route_gtfs_rt_url_v1';
  String realtimeUrl;
  DateTime? fetchedAt;
  GtfsRealtime? _verified;
  String? _verifiedUrl;
  Future<GtfsRealtime?>? _poll;
  int _generation = 0;
  GtfsRealtime? latest;
  String? realtimeError;
  DateTime? _polledAt;
  String? _snapshotVersion;

  Future<void> loadSettings() async {
    final sp = await SharedPreferences.getInstance();
    final saved = sp.get(_pref);
    if (saved is String && validFeedUrl(saved)) realtimeUrl = saved;
  }

  Future<GtfsFeed> schedule({bool refresh = false}) async {
    if (refresh) await this.refresh();
    return (await _network()).feed;
  }

  /// Reading a saved trip never initiates a timetable fetch just to label it.
  GtfsFeed? get loadedFeed => _router?.feed;

  Future<GtfsRealtime> testRealtime(String url, {String? webOrigin}) async {
    final data = await _fetchRealtime(url, webOrigin: webOrigin);
    _verified = data;
    _verifiedUrl = url;
    return data;
  }

  Future<GtfsRealtime> _fetchRealtime(String url, {String? webOrigin}) async {
    if (!validFeedUrl(url)) throw const DirectionsException('INVALID_ENDPOINT');
    final feed = await schedule();
    final client = _http ?? http.Client();
    try {
      final bytes = await _download(client, Uri.parse(url), webOrigin: webOrigin).timeout(const Duration(seconds: 10));
      try {
        return parseGtfsRealtime(bytes, feed, now: _clock());
      } catch (_) {
        throw const DirectionsException('INVALID_REALTIME');
      }
    } on TimeoutException {
      throw const DirectionsException('TIMEOUT');
    } finally {
      if (_http == null) client.close();
    }
  }

  Future<void> saveRealtime(String url, GtfsRealtime verified) async {
    if (url != _verifiedUrl ||
        !identical(verified, _verified) ||
        !verified.hasFreshData(_clock()) ||
        verified.feedVersion != _router?.feed.version ||
        _clock().difference(verified.timestamp) > const Duration(seconds: 90)) {
      throw const DirectionsException('UNVERIFIED');
    }
    final sp = await SharedPreferences.getInstance();
    if (!await sp.setString(_pref, url)) throw const DirectionsException('PERSISTENCE');
    realtimeUrl = url;
    _generation++;
    latest = verified;
    _snapshotVersion = latest?.feedVersion ?? _router?.feed.version;
    _polledAt = null;
    _poll = null;
    realtimeError = null;
  }

  Future<void> resetRealtime() async {
    final sp = await SharedPreferences.getInstance();
    if (!await sp.remove(_pref)) throw const DirectionsException('PERSISTENCE');
    realtimeUrl = defaultRealtimeUrl;
    _generation++;
    _verified = latest = null;
    _verifiedUrl = null;
    _poll = null;
    _polledAt = null;
    realtimeError = null;
  }

  /// Live data is ephemeral. Public URL only, no API keys or coordinates.
  Future<GtfsRealtime?> updates({bool force = false}) {
    if (realtimeUrl.isEmpty) return Future.value();
    if (_poll != null) return _poll!;
    final age = _polledAt == null ? null : _clock().difference(_polledAt!);
    if (!force &&
        age != null &&
        !age.isNegative &&
        age < const Duration(seconds: 30) &&
        _router != null &&
        _snapshotVersion == _router!.feed.version) {
      return Future.value(latest);
    }
    final url = realtimeUrl;
    final generation = _generation;
    final task = _fetchRealtime(url)
        .then<GtfsRealtime?>(
          (data) {
            if (_generation != generation || realtimeUrl != url || _router?.feed.version != data.feedVersion) {
              return null;
            }
            realtimeError = null;
            return latest = data;
          },
          onError: (Object e) {
            if (_generation == generation && realtimeUrl == url) {
              latest = null;
              realtimeError = feedMessage(e);
            }
            return null;
          },
        )
        .whenComplete(() {
          if (_generation == generation && realtimeUrl == url) {
            _snapshotVersion = latest?.feedVersion ?? _router?.feed.version;
            _polledAt = _clock();
            _poll = null;
          }
        });
    return _poll = task;
  }

  final String endpoint;
  final http.Client? _http;
  final Duration timeout;
  final DateTime Function() _clock;
  Future<GtfsRouter>? _pending;
  DateTime? _expires;
  GtfsRouter? _router;

  @override
  bool get isMock => false;

  // Standalone vehicle boards never load, replace or poll a saved trip's timetable.
  Future<NetworkBoard> board(String url, {required String source, String? webOrigin}) async {
    if (!validFeedUrl(url) || !validFeedUrl(source)) throw const DirectionsException('INVALID_ENDPOINT');
    final client = _http ?? http.Client();
    try {
      final bytes = await _download(
        client,
        Uri.parse(url),
        webOrigin: webOrigin,
        maxBytes: 4 * 1024 * 1024,
      ).timeout(const Duration(seconds: 12));
      return await compute(parseNetworkBoard, (bytes: bytes, source: source, now: _clock()));
    } on TimeoutException {
      throw const DirectionsException('TIMEOUT');
    } finally {
      if (_http == null) client.close();
    }
  }

  Future<Uint8List> _download(http.Client client, Uri url, {String? webOrigin, int maxBytes = 8 * 1024 * 1024}) async {
    final request = http.Request('GET', url)..followRedirects = false;
    if (webOrigin != null) request.headers['Origin'] = webOrigin;
    final response = await client.send(request);
    if (webOrigin != null && !{'*', webOrigin}.contains(response.headers['access-control-allow-origin'])) {
      throw const DirectionsException('CORS');
    }
    if (response.statusCode != 200) throw DirectionsException('HTTP_${response.statusCode}');
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > maxBytes) throw const DirectionsException('INVALID_RESPONSE');
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  Future<GtfsRouter> _load() async {
    final url = Uri.tryParse(endpoint);
    if (url == null || url.scheme != 'https' || url.host.isEmpty || url.userInfo.isNotEmpty) {
      throw const DirectionsException('INVALID_ENDPOINT');
    }
    final client = _http ?? http.Client();
    try {
      final bytes = await _download(client, url).timeout(timeout);
      try {
        final feed = await compute(parseGtfs, bytes);
        final water = WalkLinks.fromJson(await rootBundle.loadString('assets/kolkata_water.json'));
        fetchedAt = _clock();
        _expires = fetchedAt!.add(const Duration(hours: 1));
        return _router = GtfsRouter(feed, water);
      } catch (_) {
        throw const DirectionsException('INVALID_RESPONSE');
      }
    } on TimeoutException {
      throw const DirectionsException('TIMEOUT');
    } on DirectionsException {
      rethrow;
    } on Exception {
      throw const DirectionsException('NETWORK_ERROR');
    } finally {
      if (_http == null) client.close();
    }
  }

  /// Coalesce simultaneous previews and reuse a validated download for up to
  /// one hour. Failed updates never extend the expiry or erase saved trips.
  Future<GtfsRouter> _network() {
    if (_router != null && _clock().isBefore(_expires!)) return Future.value(_router);
    return _pending ??= _load().whenComplete(() {
      _pending = null;
    });
  }

  /// Always check the upstream timetable on an explicit refresh. Multiple
  /// trips in one nightly plan share a single fetch, including on outages.
  Future<void> refresh() async {
    _router = null;
    await _network();
  }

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
    if (fromLat == toLat && fromLng == toLng) throw const DirectionsException('SAME_PIN');
    final router = await _network();
    try {
      return router.plan(
        origin: (lat: fromLat, lng: fromLng),
        destination: (lat: toLat, lng: toLng),
        arriveBy: arriveBy,
        fromName: fromName ?? 'Start',
        toName: toName ?? 'Destination',
      );
    } on DirectionsException catch (e) {
      if (e.status == 'OUT_OF_SERVICE_DATES') _router = null;
      rethrow;
    }
  }
}
