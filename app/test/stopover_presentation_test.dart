import 'package:commute_planner/app/providers.dart';
import 'package:commute_planner/app/theme.dart';
import 'package:commute_planner/app/widgets.dart';
import 'package:commute_planner/core/utils/time_utils.dart';
import 'package:commute_planner/features/places/data/place.dart';
import 'package:commute_planner/features/plan/data/trip.dart';
import 'package:commute_planner/features/plan/ui/route_options.dart';
import 'package:commute_planner/features/plan/ui/tomorrow_screen.dart';
import 'package:commute_planner/features/route/data/route_result.dart';
import 'package:commute_planner/features/route/data/timeline.dart';
import 'package:commute_planner/features/route/ui/route_detail_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _leave = DateTime(2026, 12, 25, 23, 50);
DateTime _at(int minutes) => _leave.add(Duration(minutes: minutes));
final _journey = RouteResult(
  [
    const RouteLeg('WALK', null, 'Home', 'Market', 5, 0),
    RouteLeg('BREAK', null, 'Market', 'Market', 10, 0, departAt: _at(5), arriveAt: _at(20)),
    RouteLeg('BUS', '45B', 'Market', 'Work', 15, 12, departAt: _at(25), arriveAt: _at(40)),
  ],
  _leave,
  _at(40),
);
final _trip = Trip(
  id: 5,
  date: todayDate(_at(40)),
  leaveAt: _at(-5),
  bufferMinutes: 5,
  arriveBy: _at(45),
  fromPlaceId: 1,
  viaPlaceId: 2,
  toPlaceId: 3,
  breakMinutes: 10,
  cachedRouteJson: _journey.toJson(),
  routeSource: 'gtfs',
);
final _home = Place(id: 1, name: 'Home', lat: 22.5, lng: 88.3);
final _via = Place(id: 2, name: 'Market', lat: 22.51, lng: 88.31);
final _work = Place(id: 3, name: 'Work', lat: 22.55, lng: 88.35);

Future<void> _show(WidgetTester tester, Widget child, {bool withStop = true, double scale = 1.6}) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        tripProvider(5).overrideWith((ref) => Stream.value(_trip)),
        placesProvider.overrideWithValue([_home, if (withStop) _via, _work]),
      ],
      child: MaterialApp(
        theme: buildTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: child,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  final timeline = buildTimeline(
    route: _journey,
    leaveAt: _trip.leaveAt,
    bufferMinutes: _trip.bufferMinutes,
    startName: _home.name,
    endName: _work.name,
    arriveBy: _trip.arriveBy,
  );
  test('planned time, surplus at the stop and boarding wait remain distinct', () {
    expect(timeline.nodes.map((n) => n.title), ['Leave Home', 'Set off', 'Break at Market', 'Leave Market', 'Work']);
    expect(timeline.nodes.map((n) => n.time), [-5, 0, 5, 20, 40].map(_at));
    expect(timeline.segments.map((s) => s.durationMinutes), [5, 5, 15, 15]);
    expect(timeline.segments.map((s) => s.waitMinutes), [0, 0, 0, 5]);
  });
  testWidgets('timeline names the stop, both days, wait and spare minutes', (tester) async {
    await _show(
      tester,
      Scaffold(
        body: SingleChildScrollView(child: TimelineView(timeline: timeline, progress: 1)),
      ),
    );
    expect(find.text('Planned break'), findsOneWidget);
    expect(find.text('10 min at Market · 5 min spare'), findsOneWidget);
    expect(find.text('5 min for waiting and boarding'), findsOneWidget);
    expect(find.text('FRI 25 DEC'), findsOneWidget);
    expect(find.text('SAT 26 DEC'), findsOneWidget);
    expect(find.textContaining('Board Sat 26 Dec 0:15'), findsOneWidget);
    expect(find.textContaining('Market → Market'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('saved card shows the break, never a break transit chip', (tester) async {
    await _show(
      tester,
      Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: TripCard(trip: _trip, from: _home, via: _via, to: _work),
        ),
      ),
    );
    expect(find.text('10 min break at Market'), findsOneWidget);
    expect(find.text('45 min · ₹12'), findsOneWidget);
    expect(tester.widgetList<ModeDot>(find.byType(ModeDot)).map((m) => m.mode), ['WALK', 'BUS']);
    expect(find.textContaining('Sat 26 Dec 0:30', findRichText: true), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('comparison names the stop and the actual number of rides', (tester) async {
    final walk = RouteResult(
      [..._journey.legs.take(2), const RouteLeg('WALK', null, 'Market', 'Work', 20, 0)],
      _leave,
      _at(40),
    );
    await _show(
      tester,
      Scaffold(
        body: SingleChildScrollView(
          child: RouteOptions(routes: [_journey, walk], selectedIndex: 0, onSelected: (_) {}, bufferMinutes: 5),
        ),
      ),
    );
    expect(find.text('₹12 · 1 ride · 5 min walk'), findsOneWidget);
    expect(find.text('₹0 · Walk only'), findsOneWidget);
    expect(find.text('10 min break at Market'), findsNWidgets(2));
    expect(find.text('45 min'), findsNWidgets(2));
    expect(find.text('Arrive Sat 26 Dec'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });
  testWidgets('Maps shares the two selected pins only and chooses each travel mode separately', (tester) async {
    final sent = <Uri>[];
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent.add(Uri.parse(call.arguments['url'] as String));
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await _show(tester, const RouteDetailScreen(tripId: 5));
    expect(find.text('45 min total · includes 5 min buffer'), findsOneWidget);
    for (final part in ['Home → Market', 'Market → Work']) {
      await tester.tap(find.text('Choose leg for Google Maps'));
      await tester.pumpAndSettle();
      expect(find.text('Open part of your trip'), findsOneWidget);
      await tester.ensureVisible(find.text(part));
      await tester.pumpAndSettle();
      await tester.tap(find.text(part));
      await tester.pumpAndSettle();
    }
    expect(sent.map((u) => u.queryParameters), [
      {'api': '1', 'origin': '22.5,88.3', 'destination': '22.51,88.31', 'travelmode': 'walking'},
      {'api': '1', 'origin': '22.51,88.31', 'destination': '22.55,88.35', 'travelmode': 'transit'},
    ]);
    expect(tester.takeException(), isNull);
  });
  testWidgets('an unavailable stop never falls back to a direct Maps link', (tester) async {
    await _show(tester, const RouteDetailScreen(tripId: 5), withStop: false);
    final button = find.ancestor(of: find.text('Choose leg for Google Maps'), matching: find.byType(FilledButton));
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    expect(find.text('Open in Google Maps'), findsNothing);
  });
}
