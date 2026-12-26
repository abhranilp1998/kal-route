import 'dart:async';

import 'package:commute_planner/app/providers.dart';
import 'package:commute_planner/app/theme.dart';
import 'package:commute_planner/core/api/directions_client.dart';
import 'package:commute_planner/core/api/gtfs_client.dart';
import 'package:commute_planner/core/api/mock_directions_client.dart';
import 'package:commute_planner/core/db/app_database.dart';
import 'package:commute_planner/core/geo/location_service.dart';
import 'package:commute_planner/core/geo/walk_links.dart' show Point;
import 'package:commute_planner/features/places/data/place.dart';
import 'package:commute_planner/features/places/data/place_repository.dart';
import 'package:commute_planner/features/places/ui/map_picker_screen.dart';
import 'package:commute_planner/features/plan/data/nearby_stops.dart';
import 'package:commute_planner/features/plan/ui/add_trip_sheet.dart';
import 'package:commute_planner/features/plan/ui/nearby_stops.dart';
import 'package:commute_planner/features/route/data/local_rail.dart';
import 'package:commute_planner/features/route/data/route_result.dart';
import 'package:commute_planner/features/route/data/train_checks.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _pin = (lat: 22.5645, lng: 88.351);

GtfsTrip _trip(String id, String mode, String line, int start, int end) => GtfsTrip(
  id: id,
  mode: mode,
  line: line,
  headsign: '',
  stops: [start, end],
  arrivals: const [1200, 2100],
  departures: const [1200, 2100],
  frequencies: const [],
  calendar: const GtfsCalendar(20260101, 20991231, 127),
);

final _feed = GtfsFeed(
  stops: const [
    GtfsStop('unused', 'Unused', 22.5645, 88.351),
    GtfsStop('far', 'Out of range', 22.60, 88.351),
    GtfsStop('other', 'Central station', 22.58, 88.35),
    GtfsStop('pier', 'ঘাট', 22.565, 88.351),
    GtfsStop('suburban', 'Central junction', 22.5646, 88.351),
  ],
  trips: [
    _trip('rail_34164', 'TRAIN', 'Kolkata local', 4, 1),
    _trip('rail_34165', 'TRAIN', 'Kolkata local', 1, 4),
    _trip('03', 'FERRY', 'East bank', 3, 1),
    _trip('04', 'BUS', 'A3', 2, 1),
    _trip('05', 'BUS', 'B', 2, 1),
    _trip('06', 'METRO', 'Blue', 1, 2),
  ],
  transfers: const [],
  version: 'sample',
  startDate: 20260101,
  endDate: 20991231,
);

class _Gps implements LocationService {
  int calls = 0;
  Future<Point> Function() fix = () async => _pin;
  @override
  Future<Point> current() {
    calls++;
    return fix();
  }
}

class _Client extends GtfsClient {
  int requests = 0;
  bool offline = false;
  Point? planned;
  @override
  Future<GtfsFeed> schedule({bool refresh = false}) async {
    requests++;
    if (offline) throw const DirectionsException('TIMEOUT');
    return _feed;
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
    planned = (lat: fromLat, lng: fromLng);
    return [];
  }
}

void main() {
  test('nearest first, limited to served stops, unique lines per mode and approximate distances', () {
    final matches = nearbyStops(_feed, _pin);
    expect(matches.map((s) => s.stop.id), ['suburban', 'pier', 'other']);
    expect(matches.first.lines, {
      'TRAIN': {'Kolkata local'},
    });
    expect(matches.last.lines, {
      'BUS': {'A3', 'B'},
      'METRO': {'Blue'},
    });
    expect(matches.map((m) => m.distanceLabel), ['Under 50 m', '60 m', '1.7 km']);
    expect(nearbyStops(_feed, (lat: 50, lng: 0)), isEmpty);
    expect(() => nearbyStops(_feed, (lat: double.nan, lng: 0)), throwsArgumentError);
  });

  late AppDatabase db;
  late PlaceRepository places;
  late _Gps gps;
  late _Client client;
  final locate = find.byKey(const Key('nearby-gps'));
  final save = find.byKey(const Key('nearby-save-suburban'));
  setUp(() async {
    gps = _Gps();
    client = _Client();
    db = AppDatabase(NativeDatabase.memory());
    places = PlaceRepository(db);
    await places.all();
  });
  tearDown(() => db.close());

  Future<void> open(WidgetTester tester, {double scale = 1, bool example = false}) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          locationServiceProvider.overrideWithValue(gps),
          directionsProvider.overrideWithValue(example ? const MockDirectionsClient() : client),
          stationCodesProvider.overrideWith((_) async => RailStations('sample', {})),
        ],
        child: MaterialApp(
          theme: buildTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(onPressed: () => showNearbyStops(context), child: const Text('Open')),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(gps.calls, 0);
    expect(client.requests, 0);
  }

  // Drift releases watched queries on a zero-length timer. Let it run
  // before the test binding disposes its fake clock.
  void checkSheet(String name, WidgetTesterCallback check) {
    testWidgets(name, (tester) async {
      try {
        await check(tester);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(Duration.zero);
      }
    });
  }

  Future<void> tap(WidgetTester tester, Finder button) async {
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  checkSheet('explicit location, mode filters, line details and area reset on a small phone', (tester) async {
    await open(tester, scale: 1.6);
    await tap(tester, locate);
    expect(gps.calls, 1);
    expect(client.requests, 1);
    expect(find.text('3 STOPS WITHIN 3 KM'), findsOneWidget);
    expect(find.textContaining('Approximate straight-line'), findsOneWidget);
    await tap(tester, find.widgetWithText(ChoiceChip, 'metro'));
    expect(find.text('1 STOP WITHIN 3 KM'), findsOneWidget);
    expect(find.text('Central junction'), findsNothing);
    await tap(tester, find.text('3 lines'));
    expect(find.text('A3 · B · Blue'), findsOneWidget);
    await tap(tester, find.text('Change area'));
    expect(locate, findsOneWidget);
    expect(gps.calls, 1);
    expect(await places.all(), isEmpty);
  });

  checkSheet('manual GPS results expire without requesting a second fix', (tester) async {
    await open(tester);
    await tap(tester, locate);
    expect(find.textContaining('Location checked at'), findsOneWidget);
    await tester.pump(LocationService.lifetime);
    await tester.pumpAndSettle();
    expect(find.textContaining('Location cleared'), findsOneWidget);
    expect(find.text('Central junction'), findsNothing);
    expect(locate, findsOneWidget);
    expect(gps.calls, 1);
    expect(await places.all(), isEmpty);
  });

  checkSheet('hide clears manual GPS results and ignores fixes that arrive after resume', (tester) async {
    await open(tester);
    Future<void> background() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
    }

    await tap(tester, locate);
    await background();
    expect(find.textContaining('Location checked at'), findsNothing);
    expect(find.textContaining('Location cleared'), findsOneWidget);
    final pending = Completer<Point>();
    gps.fix = () => pending.future;
    await tester.ensureVisible(locate);
    await tester.pumpAndSettle();
    await tester.tap(locate);
    await tester.pump();
    await background();
    pending.complete(_pin);
    await tester.pumpAndSettle();
    expect(client.requests, 1);
    expect(find.textContaining('Location cleared'), findsOneWidget);
    expect(find.textContaining('Location checked at'), findsNothing);
  });

  checkSheet('permission denied and disabled, invalid fixes and timeouts leave alternatives available', (tester) async {
    await open(tester);
    for (final message in ['Permission blocked', 'Device location disabled', 'Location timed out']) {
      gps.fix = () async => throw LocationUnavailable(message);
      await tap(tester, locate);
      expect(find.text(message), findsOneWidget);
      expect(find.text('Choose on map'), findsOneWidget);
    }
    gps.fix = () async => (lat: 0.0, lng: double.infinity);
    await tap(tester, locate);
    expect(find.textContaining('Invalid location'), findsOneWidget);
    expect(client.requests, 0);
    await tap(tester, find.text('Choose on map'));
    expect(find.byType(MapPickerScreen), findsOneWidget);
    await tap(tester, find.byKey(const Key('use-location')));
    expect(find.text('Map pin'), findsOneWidget);
    expect(find.text('Central junction'), findsOneWidget);
    expect(gps.calls, 4);
  });

  checkSheet('unavailable timetable, retry and outside the service area are distinct', (tester) async {
    await open(tester);
    client.offline = true;
    await tap(tester, locate);
    expect(find.textContaining('did not respond in time'), findsOneWidget);
    client.offline = false;
    gps.fix = () async => (lat: 10.0, lng: 88.0);
    await tap(tester, locate);
    expect(find.textContaining('No timetable stops'), findsOneWidget);
    expect(find.text('Save stop'), findsNothing);
    expect(client.requests, 2);
  });

  checkSheet('a dismissed location prompt and double tap never issue a late timetable request', (tester) async {
    final reading = Completer<Point>();
    gps.fix = () => reading.future;
    await open(tester);
    await tester.tap(locate);
    await tester.tap(locate);
    await tester.pump();
    expect(gps.calls, 1);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    reading.complete(_pin);
    await tester.pumpAndSettle();
    expect(client.requests, 0);
    expect(find.text('Open'), findsOneWidget);
  });

  checkSheet('save stores only the selected public stop and hands that start to the planner', (tester) async {
    await places.save(Place(name: 'Office', lat: 22.55, lng: 88.35));
    await open(tester);
    await tap(tester, locate);
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    final stored = await places.all();
    expect(stored, hasLength(2));
    expect(stored.last.name, 'Central junction');
    expect(stored.last.emoji, '🚆');
    expect(stored.last.lat, 22.5646);
    expect(stored.last.lat, isNot(_pin.lat));
    expect(save, findsNothing);
    await tap(tester, find.text('Plan from here'));
    final planner = tester.widget<AddTripSheet>(find.byType(AddTripSheet));
    expect(planner.initialFromId, stored.last.id);
    expect(client.planned, (lat: stored.last.lat, lng: stored.last.lng));
    expect(gps.calls, 1);
  });

  checkSheet('saved-place search avoids GPS and recognizes an existing pin with a different name', (tester) async {
    await places.save(Place(name: 'My station', lat: 22.5646, lng: 88.351));
    await open(tester);
    await tap(tester, find.byType(DropdownButton<Place>));
    await tap(tester, find.text('My station').last);
    expect(gps.calls, 0);
    expect(save, findsNothing);
    expect(find.text('Saved as My station'), findsOneWidget);
    expect(find.text('Save a second place to plan a trip.'), findsOneWidget);
    expect(find.text('Plan from here'), findsNothing);
  });

  checkSheet('unsupported direction source does not ask for permissions', (tester) async {
    await open(tester, example: true);
    await tap(tester, locate);
    expect(find.textContaining('Use the Kolkata timetable'), findsOneWidget);
    expect(gps.calls, 0);
  });

  checkSheet('cancelling the map keeps the sheet idle and does not ask for GPS', (tester) async {
    await open(tester);
    await tap(tester, find.text('Choose on map'));
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(locate, findsOneWidget);
    expect(gps.calls, 0);
    expect(client.requests, 0);
  });

  checkSheet('failed save is retryable without requesting a second fix', (tester) async {
    await db.customStatement("CREATE TRIGGER full BEFORE INSERT ON places BEGIN SELECT RAISE(FAIL, 'full'); END");
    await open(tester);
    await tap(tester, locate);
    await tap(tester, save);
    expect(find.textContaining('Couldn’t save this stop'), findsOneWidget);
    expect(await places.all(), isEmpty);
    await db.customStatement('DROP TRIGGER full');
    await tap(tester, save);
    expect(find.text('Saved as Central junction'), findsOneWidget);
    expect((await places.all()).single.name, 'Central junction');
    expect(gps.calls, 1);
  });

  checkSheet('rail shortcut opens station departures without saving or requesting live reports', (tester) async {
    await open(tester);
    await tap(tester, locate);
    await tap(tester, find.text('Departures'));
    expect(tester.widget<TextField>(find.byType(TextField)).controller?.text, 'Central junction');
    await tap(tester, find.text('Tomorrow'));
    expect(find.text('Central junction → Out of range'), findsOneWidget);
    expect(find.textContaining('Train 34164'), findsOneWidget);
    expect(find.textContaining('Train 34165'), findsNothing);
    final container = ProviderScope.containerOf(tester.element(find.byType(TextField)));
    expect(container.read(trainChecksProvider), isEmpty);
    await tap(tester, find.byTooltip('Close').last);
    expect(find.text('Nearby stops'), findsOneWidget);
    expect(await places.all(), isEmpty);
    expect(gps.calls, 1);
  });

  checkSheet('saved stops reflect the selected mode at an interchange', (tester) async {
    await open(tester);
    await tap(tester, locate);
    await tap(tester, find.widgetWithText(ChoiceChip, 'metro'));
    expect(find.text('Departures'), findsNothing);
    await tap(tester, find.text('Save stop'));
    expect((await places.all()).single.emoji, '🚇');
  });
}
