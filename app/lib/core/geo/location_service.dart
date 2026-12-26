import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import 'coordinates.dart';

typedef LocationFix = ({double lat, double lng, DateTime at, double accuracy});

/// Current device location via geolocator (GPS on Android, the browser
/// Geolocation API on web). Throws [LocationUnavailable] with a user-facing
/// reason instead of failing silently.
class LocationService {
  const LocationService();
  static const lifetime = Duration(minutes: 2);
  static bool recent(DateTime at, DateTime now) =>
      now.difference(at) < lifetime && !at.isAfter(now.add(const Duration(seconds: 5)));

  Future<({double lat, double lng})> current() async {
    final fix = await readFix(prompt: true, active: () => true);
    return (lat: fix.lat, lng: fix.lng);
  }

  /// A prefetch may only use a permission the user has already granted.
  /// Check again after asynchronous permission work in case the trip screen
  /// has closed or the user has switched off nearby suggestions.
  static Future<LocationFix> readFix({required bool prompt, required bool Function() active}) async {
    try {
      // On the web getCurrentPosition prompts for permission. A separate
      // requestPermission would perform a second, unbounded GPS lookup.
      if (!kIsWeb || !prompt) await _requestPermission(prompt, active);
      if (!active()) throw LocationUnavailable('Location lookup stopped.');
      const timeout = Duration(seconds: 15);
      // Android's own provider also works when Play Services is installed
      // but fails to deliver a fix. Make just one bounded foreground request.
      final settings = !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? AndroidSettings(forceLocationManager: true, accuracy: LocationAccuracy.high, timeLimit: timeout)
          : const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: timeout);
      final pos = await Geolocator.getCurrentPosition(locationSettings: settings).timeout(timeout);
      if (!active()) throw LocationUnavailable('Location lookup stopped.');
      if (!validCoordinates(pos.latitude, pos.longitude)) {
        throw LocationUnavailable('Invalid location. Tap the map instead.');
      }
      if (!pos.accuracy.isFinite || pos.accuracy < 0 || !recent(pos.timestamp, DateTime.now())) {
        throw LocationUnavailable('Location unavailable or out of date. Try again.');
      }
      if (pos.accuracy > 1000) throw LocationUnavailable('Location is too approximate. Choose a pin on the map.');
      return (lat: pos.latitude, lng: pos.longitude, at: pos.timestamp, accuracy: pos.accuracy);
    } on LocationUnavailable {
      rethrow;
    } on PermissionDeniedException {
      throw LocationUnavailable('Location permission denied. Tap the map to choose a pin.');
    } on TimeoutException {
      throw LocationUnavailable('Location timed out. Try again or tap the map.');
    } catch (_) {
      throw LocationUnavailable('Location unavailable. Tap the map to choose a pin.');
    }
  }

  static Future<void> _requestPermission(bool prompt, bool Function() active) async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw LocationUnavailable('Location is turned off on this device.');
    }
    var perm = await Geolocator.checkPermission();
    if (prompt && active() && perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
    if (perm == LocationPermission.deniedForever) {
      throw LocationUnavailable('Location permission is blocked. Enable it in system settings.');
    }
    if (perm != LocationPermission.whileInUse && perm != LocationPermission.always) {
      throw LocationUnavailable(prompt ? 'Location permission denied.' : 'Allow location to see nearby stops.');
    }
  }
}

class LocationUnavailable implements Exception {
  LocationUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}
