import 'dart:async';

import 'package:commute_planner/app/providers.dart';
import 'package:commute_planner/core/geo/geocoding_service.dart';
import 'package:commute_planner/core/geo/location_service.dart';
import 'package:commute_planner/features/places/ui/map_picker_screen.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

class _Geocoder implements Geocoder {
  final queries = <String, Completer<List<GeoResult>>>{};
  final pins = <Completer<GeoResult?>>[];

  @override
  Future<List<GeoResult>> search(String query, {int limit = 6}) =>
      (queries[query] = Completer<List<GeoResult>>()).future;

  @override
  Future<GeoResult?> reverse(double lat, double lng) {
    final result = Completer<GeoResult?>();
    pins.add(result);
    return result.future;
  }
}

class _Location implements LocationService {
  final result = Completer<({double lat, double lng})>();
  @override
  Future<({double lat, double lng})> current() => result.future;
}

void main() {
  const first = GeoResult(lat: 22.55, lng: 88.35, displayName: 'Old hit', shortName: 'Old');
  const second = GeoResult(lat: 22.58, lng: 88.4, displayName: 'New hit', shortName: 'New');
  final search = find.byKey(const Key('map-search'));
  final submit = find.byKey(const Key('map-search-go'));

  late _Geocoder geocoder;
  late _Location gps;
  Future<MapController> open(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    geocoder = _Geocoder();
    gps = _Location();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [geocoderProvider.overrideWithValue(geocoder), locationServiceProvider.overrideWithValue(gps)],
        child: const MaterialApp(home: MapPickerScreen()),
      ),
    );
    return tester.widget<FlutterMap>(find.byKey(const Key('map'))).mapController!;
  }

  testWidgets('late search responses cannot replace the latest selection on a small phone', (tester) async {
    final map = await open(tester, const Size(320, 640));
    await tester.enterText(search, 'Old');
    await tester.tap(submit);
    await tester.pump();
    await tester.enterText(search, 'New');
    await tester.pump();
    await tester.tap(submit);
    geocoder.queries['New']!.complete([second]);
    await tester.pump();
    geocoder.queries['Old']!.complete([first]);
    await tester.pump();
    expect(find.text('New hit'), findsOneWidget);
    expect(find.text('Old hit'), findsNothing);
    await tester.tap(find.byKey(const Key('search-result-0')));
    await tester.pump(const Duration(seconds: 1));
    expect(map.camera.center, LatLng(second.lat, second.lng));
    expect(tester.widget<Text>(find.byKey(const Key('picked-address'))).data, 'New');
    expect(geocoder.pins, isEmpty);
  });

  testWidgets('moving a pin rejects obsolete phone location and reverse results immediately', (tester) async {
    final map = await open(tester, const Size(640, 320));
    await tester.tap(find.byKey(const Key('my-location')));
    map.move(LatLng(first.lat, first.lng), 16);
    await tester.pump(const Duration(seconds: 1));
    map.move(LatLng(second.lat, second.lng), 16);
    geocoder.pins.single.complete(first);
    gps.result.complete((lat: first.lat, lng: first.lng));
    await tester.pump(const Duration(milliseconds: 100));
    expect(map.camera.center, LatLng(second.lat, second.lng));
    expect(find.text('Old'), findsNothing);
    expect(find.text('Looking up address…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    geocoder.pins.last.completeError(Exception('offline'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('you can still use the pin'), findsOneWidget);
    expect(find.byKey(const Key('use-location')), findsOneWidget);
  });
}
