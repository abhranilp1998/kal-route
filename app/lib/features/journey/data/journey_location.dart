import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../../core/geo/location_service.dart';

/// One cancellable subscription per visible, explicitly started session.
/// No foreground service, background permission, or location history.
final journeyLocationProvider = Provider<Stream<LocationFix> Function()>((_) => journeyLocations);
Stream<LocationFix> journeyLocations() async* {
  if (!kIsWeb) {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw LocationUnavailable('Location is off. Enable it or follow the stops manually.');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (permission != LocationPermission.whileInUse && permission != LocationPermission.always) {
      throw LocationUnavailable('Location denied. You can follow the stops manually.');
    }
  }
  final settings = !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? AndroidSettings(
          forceLocationManager: true,
          accuracy: LocationAccuracy.high,
          intervalDuration: const Duration(seconds: 6),
        )
      : const LocationSettings(accuracy: LocationAccuracy.high);
  yield* Geolocator.getPositionStream(locationSettings: settings)
      .map((p) => (lat: p.latitude, lng: p.longitude, accuracy: p.accuracy, at: p.timestamp));
}
