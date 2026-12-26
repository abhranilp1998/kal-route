// Exercise the real app with an isolated database, test pins and production
// transit and place feeds. No route or geocoding mocks.
// Web:     see README "Integration test" (chromedriver + flutter drive)
// Android: KAL_ROUTE_DEVICE_TEST=1 flutter test integration_test -d <device>
import 'package:commute_planner/core/db/app_database.dart';
import 'package:commute_planner/core/utils/time_utils.dart';
import 'package:commute_planner/features/places/data/place.dart';
import 'package:commute_planner/features/places/data/place_repository.dart';
import 'package:commute_planner/features/plan/data/plan_repository.dart';
import 'package:commute_planner/features/plan/data/trip.dart';
import 'package:commute_planner/features/plan/data/trip_planner.dart';
import 'package:commute_planner/features/plan/ui/tomorrow_screen.dart';
import 'package:commute_planner/features/route/data/local_rail.dart';
import 'package:commute_planner/features/route/ui/route_detail_screen.dart';
import 'package:commute_planner/features/route/ui/service_updates.dart';
import 'package:commute_planner/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> pumpUntil(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 40),
  String? reason,
}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 200));
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('Timed out waiting for ${reason ?? finder}');
}

/// Scrolls [finder] into view (sheets and lists overflow on 320x640 phones)
/// before tapping it, like a user would.
Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(finder);
}

Future<void> pumpFor(WidgetTester tester, Duration d) async {
  final end = DateTime.now().add(d);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('map picker → add place → add trip → route detail → nightly job updates DB', (tester) async {
    // Route keyboard input through the test text input (needed on web).
    binding.testTextInput.register();
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase(AppDatabase.openConnection(name: 'it_${DateTime.now().millisecondsSinceEpoch}'));
    addTearDown(db.close);
    final places = PlaceRepository(db);
    final plans = PlanRepository(db);

    await tester.pumpWidget(await bootstrap(db: db, seed: true, background: false));
    await pumpUntil(tester, find.text('Add trip'), reason: 'Tomorrow screen');
    expect(await places.all(), hasLength(4), reason: 'example places seeded');

    // Use the actual timetable. The provider button is only for rider taps.
    await tapVisible(tester, find.text('Local trains'));
    await pumpUntil(tester, find.byKey(const Key('train-search')));
    await tester.enterText(find.byKey(const Key('train-search')), '34164');
    await pumpUntil(tester, find.textContaining('Train 34164'));
    await tapVisible(tester, find.textContaining('Train 34164').first);
    await pumpUntil(tester, find.text('Check train'));
    expect(find.textContaining('Sealdah · SDAH'), findsOneWidget);
    expect(find.textContaining('KBGB'), findsOneWidget);
    expect(find.text('Train data by Loko'), findsOneWidget);
    expect(find.textContaining('Reported '), findsNothing);
    await tapVisible(tester, find.byTooltip('Close').first);
    await pumpFor(tester, const Duration(milliseconds: 600));

    // ---- Places → Add place → map picker -----------------------------------
    await tapVisible(tester, find.descendant(of: find.byType(NavigationBar), matching: find.text('Places')));
    await pumpUntil(tester, find.text('Add place'));
    await tapVisible(tester, find.text('Add place'));
    await pumpUntil(tester, find.byKey(const Key('place-name')));
    await tester.enterText(find.byKey(const Key('place-name')), 'Office');
    await tapVisible(tester, find.byKey(const Key('pick-on-map')));
    await pumpUntil(tester, find.byKey(const Key('map-search')), reason: 'map picker');

    // Search (live Kolkata index) and pick the first hit.
    await tester.enterText(find.byKey(const Key('map-search')), 'Park Street, Kolkata');
    await tapVisible(tester, find.byKey(const Key('map-search-go')));
    await pumpUntil(tester, find.byKey(const Key('search-result-0')), reason: 'search results');
    await tapVisible(tester, find.byKey(const Key('search-result-0')));
    await pumpFor(tester, const Duration(milliseconds: 500));

    // Drop the pin a little away from the search hit by tapping the map.
    final mapCenter = tester.getCenter(find.byKey(const Key('map')));
    await tester.tapAt(mapCenter + const Offset(40, 60));
    // Wait for the debounced reverse geocode to fill the address.
    final addressText = find.byKey(const Key('picked-address'));
    final end = DateTime.now().add(const Duration(seconds: 40));
    String current() => (tester.widget<Text>(addressText).data ?? '');
    await pumpFor(tester, const Duration(seconds: 2));
    while (DateTime.now().isBefore(end) &&
        (current().startsWith('Looking up') || find.textContaining('updating').evaluate().isNotEmpty)) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    final pickedAddress = current();
    expect(pickedAddress, isNot(startsWith('Looking up')));
    expect(pickedAddress, isNot(contains('failed')), reason: 'reverse geocoding should work');
    await tapVisible(tester, find.byKey(const Key('use-location')));
    await pumpUntil(tester, find.byKey(const Key('save-place')));
    expect(find.text('Pin set'), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('save-place')));
    await pumpUntil(tester, find.text('Office'), reason: 'Office tile');

    final office = (await places.all()).singleWhere((p) => p.name == 'Office');
    expect(office.lat, closeTo(22.55, 0.05));
    expect(office.lng, closeTo(88.35, 0.05));
    expect(office.address, pickedAddress);

    // ---- Tomorrow → Add trip Home → Office ----------------------------------
    await tapVisible(tester, find.descendant(of: find.byType(NavigationBar), matching: find.text('Plan')));
    await pumpUntil(tester, find.text('Add trip'));
    await tapVisible(tester, find.text('Add trip'));
    await pumpUntil(tester, find.text('Plan a trip'));
    await tapVisible(tester, find.text('Office').last); // "To" row
    await pumpUntil(tester, find.textContaining('Leave time includes'), reason: 'route preview');
    await tapVisible(tester, find.text('Plan it'));
    await pumpFor(tester, const Duration(seconds: 1));

    final tomorrow = await plans.tripsOn(tomorrowDate());
    final trip = tomorrow.singleWhere((t) => t.toPlaceId == office.id);
    expect(trip.leaveAt, isNotNull, reason: 'route planned and saved');
    expect(trip.cachedRouteJson, isNotNull);
    expect(trip.routeSource, 'gtfs');
    expect(trip.cachedRouteJson, contains('feedVersion'));
    expect(trip.bufferMinutes, 5);
    expect(trip.status, TripStatus.planned);

    // ---- Route detail --------------------------------------------------------
    await pumpUntil(tester, find.text('Office'));
    await tapVisible(tester, find.text('Office').first);
    await pumpUntil(tester, find.text('Leave Home'), reason: 'route detail timeline');
    expect(find.text('Buffer'), findsOneWidget);
    expect(find.text('Set off'), findsOneWidget);
    expect(find.text(fmtTime(trip.leaveAt!)), findsWidgets, reason: 'timeline starts at the card leave time');
    await tapVisible(tester, find.text('Start journey'));
    await pumpUntil(tester, find.text('Manual progress'));
    expect(find.text('Use live location'), findsOneWidget);
    await tapVisible(tester, find.text('Next stop'));
    await pumpUntil(tester, find.textContaining('STOP 2 /'));
    await tapVisible(tester, find.text('Choose stop'));
    await pumpUntil(tester, find.text('Where are you now?'));
    await tapVisible(tester, find.text('Start').first);
    await pumpUntil(tester, find.textContaining('STOP 1 /'));
    await tapVisible(tester, find.text('End'));
    await pumpUntil(tester, find.text('Start journey'));
    await pumpFor(tester, const Duration(milliseconds: 550));
    expect(
      (await plans.tripsOn(tomorrowDate())).singleWhere((t) => t.id == trip.id).cachedRouteJson,
      trip.cachedRouteJson,
    );
    await tapVisible(tester, find.descendant(of: find.byType(RouteDetailScreen), matching: find.byTooltip('Back')));
    // The list may be scrolled (ensureVisible above), so wait for the always-visible FAB.
    await pumpUntil(tester, find.text('Add trip'), reason: 'back on Tomorrow');

    // ---- Settings → Run nightly job now -> DB updated -------------------------
    await tapVisible(tester, find.descendant(of: find.byType(NavigationBar), matching: find.text('Settings')));
    await pumpUntil(tester, find.text('Settings').last);
    // Below the fold on short screens: scroll the settings list like a user would.
    await tester.scrollUntilVisible(find.text('Run nightly job now'), 200, scrollable: find.byType(Scrollable).first);
    await tapVisible(tester, find.text('Run nightly job now'));
    await pumpUntil(tester, find.textContaining('3 trips tomorrow'), reason: 'nightly result');

    final after = await plans.tripsOn(tomorrowDate());
    expect(after, hasLength(3));
    expect(after.every((t) => t.status == TripStatus.notified), isTrue);
    expect(after.every((t) => t.routeSource == 'gtfs'), isTrue);
    expect(after.every((t) => t.leaveAt != null && t.routeFetchedAt != null), isTrue);
  });

  testWidgets('Alipore Zoo to Dum Dum via Sealdah keeps the break after saving', (tester) async {
    binding.testTextInput.register();
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase(AppDatabase.openConnection(name: 'it_break_${DateTime.now().millisecondsSinceEpoch}'));
    addTearDown(db.close);
    final places = PlaceRepository(db);
    // Public stop pins only. Use the network timetable and no live provider calls.
    await places.save(Place(name: 'Alipore Zoo', lat: 22.536840, lng: 88.331830));
    await places.save(Place(name: 'Dum Dum Junction', lat: 22.621931, lng: 88.393188));
    final via = await places.save(Place(name: 'Sealdah', lat: 22.567966, lng: 88.371105));
    await tester.pumpWidget(await bootstrap(db: db, background: false));
    // The router can retain the last tab of a previous journey on this device.
    final tomorrow = find.descendant(of: find.byType(NavigationBar), matching: find.text('Plan'));
    await pumpUntil(tester, tomorrow);
    await tapVisible(tester, tomorrow);
    await pumpUntil(tester, find.text('Add trip'));
    await tapVisible(tester, find.text('Add trip'));
    final toggle = find.byKey(const Key('toggle-trip-stop'));
    await pumpUntil(tester, toggle);
    await tapVisible(tester, toggle);
    await pumpUntil(tester, find.text('Minimum break'));
    await pumpUntil(tester, find.textContaining('15 min break'), reason: 'both sections planned');
    final preview = tester.widget<ServiceUpdates>(find.byType(ServiceUpdates)).route;
    expect(preview.legs.any((leg) => leg.mode == 'TRAIN'), isTrue);
    final buses = preview.legs.where((leg) => leg.mode == 'BUS');
    expect(buses, isNotEmpty);
    expect(buses.every((leg) => leg.ride?.estimated == true), isTrue);
    await tapVisible(tester, find.text('All stops and times'));
    await pumpUntil(tester, find.textContaining('Frequency-based estimate'));
    await tapVisible(tester, find.text('Plan it'));
    final summary = find.descendant(of: find.byType(TomorrowScreen), matching: find.text('15 min break at Sealdah'));
    await pumpUntil(tester, summary);
    final trip = (await PlanRepository(db).tripsOn(tomorrowDate())).single;
    expect(trip.viaPlaceId, via.id);
    final route = cachedRoute(trip)!;
    final pause = route.legs.singleWhere((leg) => leg.isBreak);
    expect(pause.arriveAt!.difference(pause.departAt!).inMinutes, greaterThanOrEqualTo(15));
    expect(route.toJson(), preview.toJson());
    await tapVisible(tester, summary);
    await pumpUntil(tester, find.text('Choose leg for Google Maps'));
    await pumpFor(tester, const Duration(milliseconds: 650));
    final timeline = find.descendant(of: find.byType(RouteDetailScreen), matching: find.byType(Scrollable));
    await tester.scrollUntilVisible(find.text('Planned break'), 220, scrollable: timeline.first);
    expect(find.text('Break at Sealdah'), findsOneWidget);
    final train = route.legs.firstWhere((leg) => leg.mode == 'TRAIN');
    expect(find.text('🚆 ${boardingLabel(train)}'), findsOneWidget);
    debugPrint(
      'Timetable ${route.feedVersion} · ${fmtTime(trip.leaveAt!)} → ${fmtTime(route.arriveAt)} · '
      '${route.legs.map((leg) => trainNumber(leg) ?? leg.line ?? leg.mode).join(" → ")} · '
      'Sealdah ${fmtTime(pause.departAt!)}–${fmtTime(pause.arriveAt!)}',
    );
  });
}
