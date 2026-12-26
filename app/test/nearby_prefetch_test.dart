import 'dart:async';

import 'package:commute_planner/app/providers.dart';
import 'package:commute_planner/app/theme.dart';
import 'package:commute_planner/core/api/directions_client.dart';
import 'package:commute_planner/core/api/gtfs_client.dart';
import 'package:commute_planner/core/geo/location_service.dart';
import 'package:commute_planner/features/plan/data/nearby_prefetch.dart';
import 'package:commute_planner/features/plan/data/nearby_stops.dart';
import 'package:commute_planner/features/plan/ui/tomorrow_screen.dart';
import 'package:commute_planner/features/settings/data/prefs.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Position _position({int age = 0, double accuracy = 12, double lat = 22.56347}) => Position(
  longitude: 88.35,
  latitude: lat,
  timestamp: DateTime.now().subtract(Duration(seconds: age)),
  accuracy: accuracy,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

class _GPS extends GeolocatorPlatform {
  int checks = 0, prompts = 0, fixes = 0;
  LocationSettings? settings;
  LocationPermission granted = LocationPermission.whileInUse;
  bool enabled = true;
  Future<Position> Function() fetch = () async => _position();
  @override
  Future<bool> isLocationServiceEnabled() async => enabled;
  @override
  Future<LocationPermission> checkPermission() async {
    checks++;
    return granted;
  }

  @override
  Future<LocationPermission> requestPermission() async {
    prompts++;
    return granted;
  }

  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) {
    fixes++;
    settings = locationSettings;
    return fetch();
  }
}

GtfsTrip _trip(
  int time, {
  String id = 'rail_00123',
  int mask = 127,
  List<int> stops = const [0, 1],
  bool estimated = false,
}) => GtfsTrip(
  id: id,
  mode: 'TRAIN',
  line: 'Local',
  headsign: '',
  stops: stops,
  arrivals: [time, time + 1800],
  departures: [time, time + 1800],
  calendar: GtfsCalendar(20200101, 20990101, mask),
  frequencies: estimated ? [const GtfsFrequency(0, 86400, 600, false)] : const [],
);

GtfsFeed _timetable(List<GtfsTrip> trips) => GtfsFeed(
  stops: const [GtfsStop('A', 'Sealdah', 22.56350, 88.35), GtfsStop('B', 'Budge Budge', 22.46, 88.20)],
  trips: trips,
  transfers: const [],
  version: 'sample',
  startDate: 20200101,
  endDate: 20990101,
);

class _Client extends GtfsClient {
  int calls = 0;
  bool offline = false;
  Completer<GtfsFeed>? pending;
  @override
  Future<GtfsFeed> schedule({bool refresh = false}) async {
    calls++;
    if (offline) throw const DirectionsException('TIMEOUT');
    return pending?.future ?? _timetable([_trip(43200)]);
  }

  @override
  Future<GtfsRealtime?> updates({bool force = false}) => throw StateError('no live feed checks');
}

class _Ready extends NearbyPrefetch {
  @override
  NearbySnapshot build() {
    final now = DateTime.now();
    return NearbySnapshot(
      at: now,
      results: nearbyStops(_timetable([_trip(43200)]), (lat: 22.56347, lng: 88.35)),
      train: (
        number: '00123',
        station: 'Sealdah',
        destination: 'Budge Budge',
        distance: 'Under 50 m',
        at: now.add(const Duration(minutes: 15)),
      ),
    );
  }
}

void main() {
  late _GPS gps;
  late _Client client;
  late ProviderContainer container;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    gps = _GPS();
    final saved = GeolocatorPlatform.instance;
    GeolocatorPlatform.instance = gps;
    addTearDown(() => GeolocatorPlatform.instance = saved);
    client = _Client();
  });

  Future<void> open(WidgetTester tester, {bool enabled = true, double scale = 1, bool ready = false}) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          initialPrefsProvider.overrideWithValue(Prefs(prefetchNearby: enabled)),
          placesStreamProvider.overrideWith((_) => Stream.value([])),
          tomorrowTripsStreamProvider.overrideWith((_) => Stream.value([])),
          todayTripsProvider.overrideWith((_) => Stream.value([])),
          directionsProvider.overrideWithValue(client),
          if (ready) nearbyPrefetchProvider.overrideWith(_Ready.new),
        ],
        child: MaterialApp(
          theme: buildTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: const TomorrowScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    container = ProviderScope.containerOf(tester.element(find.byType(TomorrowScreen)));
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target.first);
    await tester.pumpAndSettle();
    await tester.tap(target.first);
    await tester.pumpAndSettle();
  }

  final toggle = find.byKey(const Key('prefetch-nearby'));
  final refresh = find.byTooltip('Refresh location');

  test('manual location and nearby preparation enforce the same age and accuracy', () async {
    for (final position in [
      _position(age: 120),
      _position(age: -12),
      _position(accuracy: 1001),
      _position(accuracy: double.nan),
      _position(accuracy: -1),
    ]) {
      gps.fetch = () async => position;
      await expectLater(const LocationService().current(), throwsA(isA<LocationUnavailable>()));
    }
    gps.fetch = () async => _position(accuracy: 1000);
    expect((await const LocationService().current()).lat, 22.56347);
  });

  test('missing, malformed and legacy preferences default to off', () {
    expect(Prefs().prefetchNearby, isFalse);
    for (final value in [null, 'true', 1, false]) {
      expect(Prefs.fromJson({'prefetchNearby': value}).prefetchNearby, isFalse);
    }
    expect(Prefs.fromJson({'prefetchNearby': true}).copyWith(priority: 'cheapest').prefetchNearby, isTrue);
  });

  test('a silent read requires foreground permission and respects cancellation', () async {
    for (final permission in [
      LocationPermission.denied,
      LocationPermission.deniedForever,
      LocationPermission.unableToDetermine,
    ]) {
      gps.granted = permission;
      await expectLater(
        LocationService.readFix(prompt: false, active: () => true),
        throwsA(isA<LocationUnavailable>()),
      );
    }
    gps.granted = LocationPermission.whileInUse;
    await expectLater(LocationService.readFix(prompt: false, active: () => false), throwsA(isA<LocationUnavailable>()));
    expect(gps.prompts, 0);
    expect(gps.fixes, 0);
  });

  testWidgets(
    'Android takes one bounded system fix without starting a foreground service',
    (tester) async {
      await LocationService.readFix(prompt: false, active: () => true);
      final settings = gps.settings! as AndroidSettings;
      expect(settings.forceLocationManager, isTrue);
      expect(settings.timeLimit, const Duration(seconds: 15));
      expect(settings.foregroundNotificationConfig, isNull);
      expect(gps.fixes, 1);
      expect(gps.prompts, 0);
    },
    skip: kIsWeb,
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  test('scheduled departure respects Kolkata midnight, service days, direction, horizon and frequency', () {
    final now = DateTime.utc(2026, 12, 25, 18, 31); // Saturday at 00:01 IST
    final feed = _timetable([
      _trip(86400 + 180, mask: 16), // Friday at 24:03
      _trip(120, mask: 16, id: 'rail_00444'), // Friday at 00:02
      _trip(360, mask: 32, id: 'rail_00777'), // Saturday at 00:06
      _trip(120, id: 'rail_00999', estimated: true),
      _trip(120, id: 'rail_00888', stops: [1, 0]),
    ]);
    final stops = nearbyStops(feed, (lat: 22.56347, lng: 88.35));
    final first = nextNearbyTrain(feed, stops, now)!;
    expect(first.number, '00123');
    expect(first.distance, 'Under 50 m');
    expect(first.at, now.add(const Duration(minutes: 2)));
    expect(first.destination, 'Budge Budge');
    expect(nextNearbyTrain(feed, stops, first.at)?.number, '00777');
    expect(nextNearbyTrain(feed, stops, now.add(const Duration(minutes: 6))), isNull);
    expect(nextNearbyTrain(_timetable([_trip(4000)]), stops, now), isNull);
    expect(nextNearbyTrain(feed, [], now), isNull);
  });

  testWidgets('off by default, opt-in from nearby, reuse on Home and clear without persisting coordinates', (
    tester,
  ) async {
    await open(tester, enabled: false, scale: 2);
    await tap(tester, find.text('Nearby stops'));
    expect(gps.checks, 0);
    expect(gps.fixes, 0);
    expect(client.calls, 0);
    await tap(tester, toggle);
    expect(gps.fixes, 1);
    expect(client.calls, 1);
    expect(find.text('1 STOP WITHIN 3 KM'), findsOneWidget);
    expect((await PrefsStore.load()).prefetchNearby, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), {'prefs_v1'});
    expect(prefs.getString('prefs_v1'), isNot(contains('22.56347')));
    await tap(tester, find.byTooltip('Close'));
    expect(find.textContaining('Sealdah · Under 50 m'), findsOneWidget);
    await tap(tester, find.text('View stops'));
    expect(gps.fixes, 1);
    expect(client.calls, 1);
    await tap(tester, toggle);
    expect(container.read(nearbyPrefetchProvider).results, isNull);
    expect((await PrefsStore.load()).prefetchNearby, isFalse);
    expect(find.text('Use my location'), findsOneWidget);
  });

  testWidgets('saved opt-in reuses a fresh fix for two minutes and expires without polling', (tester) async {
    gps.fetch = () async => _position(accuracy: 150);
    await open(tester);
    expect(gps.fixes, 1);
    expect(gps.prompts, 0);
    expect(find.textContaining('GPS accuracy about 150 m'), findsOneWidget);
    await container.read(nearbyPrefetchProvider.notifier).refresh(prompt: false);
    expect(gps.fixes, 1);
    await tester.pump(const Duration(minutes: 2, seconds: 1));
    await tester.pump();
    expect(find.textContaining('Location expired'), findsOneWidget);
    expect(find.textContaining('Sealdah'), findsNothing);
    expect(gps.fixes, 1);
    await tap(tester, refresh);
    expect(gps.fixes, 2);
  });

  testWidgets('a nearby departure is clearly scheduled, with a readable station link and no live lookup', (
    tester,
  ) async {
    await open(tester, scale: 2, ready: true);
    // A large text scale can push the departure link out of the initial viewport.
    await tester.scrollUntilVisible(find.text('Departures'), 140, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Scheduled today'), findsOneWidget);
    expect(find.text('00123 · Sealdah (Under 50 m) → Budge Budge'), findsOneWidget);
    expect(gps.fixes, 0);
    expect(client.calls, 0);
  });

  testWidgets('denied permission can only prompt on explicit opt-in or refresh', (tester) async {
    gps.granted = LocationPermission.denied;
    await open(tester, enabled: false);
    await tap(tester, find.text('Nearby stops'));
    await tap(tester, toggle);
    expect(gps.prompts, 1);
    expect(
      find.descendant(of: find.byType(BottomSheet), matching: find.text('Location permission denied.')),
      findsOneWidget,
    );
    await tap(tester, find.byTooltip('Close'));
    await container.read(nearbyPrefetchProvider.notifier).refresh(prompt: false);
    expect(gps.prompts, 1);
    await tap(tester, refresh);
    expect(gps.prompts, 2);
    expect(gps.fixes, 0);
    expect(client.calls, 0);
  });

  testWidgets('permission revoked, disabled and timed-out fixes offer manual alternatives', (tester) async {
    gps.granted = LocationPermission.denied;
    await open(tester);
    expect(gps.prompts, 0);
    expect(gps.fixes, 0);
    expect(find.textContaining('Allow location'), findsOneWidget);
    await tap(tester, find.text('Choose area'));
    expect(find.text('Choose on map'), findsOneWidget);
    await tap(tester, find.byTooltip('Close'));
    gps.enabled = false;
    await tap(tester, refresh);
    expect(find.textContaining('turned off'), findsOneWidget);
    gps.enabled = true;
    gps.granted = LocationPermission.whileInUse;
    gps.fetch = () async => throw TimeoutException('GPS');
    await tap(tester, refresh);
    expect(find.textContaining('timed out'), findsOneWidget);
    expect(client.calls, 0);
  });

  testWidgets('ignores old, invalid, future and very coarse fixes before downloading', (tester) async {
    gps.fetch = () async => _position(age: 121);
    await open(tester);
    expect(find.textContaining('out of date'), findsOneWidget);
    for (final sample in [_position(age: -30), _position(accuracy: 1400), _position(lat: double.infinity)]) {
      gps.fetch = () async => sample;
      await tap(tester, refresh);
    }
    expect(client.calls, 0);
    expect(gps.fixes, 4);
    gps.fetch = () async => _position(lat: 20);
    await tap(tester, refresh);
    expect(find.textContaining('No timetable stops'), findsOneWidget);
    client.offline = true;
    await tap(tester, refresh);
    expect(find.textContaining('did not respond in time'), findsOneWidget);
  });

  testWidgets('in-flight fixes coalesce, hide drops a late fix and a resumed Home gets a fresh one', (tester) async {
    final lateReading = Completer<Position>();
    gps.fetch = () => lateReading.future;
    await open(tester);
    await container.read(nearbyPrefetchProvider.notifier).refresh(prompt: true);
    expect(gps.fixes, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    lateReading.complete(_position());
    await tester.pump();
    expect(client.calls, 0);
    await container.read(nearbyPrefetchProvider.notifier).refresh(prompt: true);
    expect(gps.fixes, 1);
    gps.fetch = () async => _position();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(gps.fixes, 2);
    expect(client.calls, 1);
  });

  testWidgets('disabling removes an in-flight search and ignores the delayed timetable', (tester) async {
    final lateFeed = Completer<GtfsFeed>();
    client.pending = lateFeed;
    await open(tester);
    expect(client.calls, 1);
    await container.read(prefsProvider.notifier).update(Prefs(prefetchNearby: false));
    await tester.pump();
    lateFeed.complete(_timetable([_trip(43200)]));
    await tester.pumpAndSettle();
    expect(container.read(nearbyPrefetchProvider).results, isNull);
    expect(find.textContaining('Sealdah'), findsNothing);
  });
}
