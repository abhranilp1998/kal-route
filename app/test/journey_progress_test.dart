import 'dart:convert';

import 'package:commute_planner/core/api/gtfs_feed.dart';
import 'package:commute_planner/core/geo/location_service.dart';
import 'package:commute_planner/features/journey/data/journey_path.dart';
import 'package:commute_planner/features/places/data/map_marker.dart';
import 'package:commute_planner/features/places/data/place.dart';
import 'package:commute_planner/features/places/ui/emoji_picker.dart';
import 'package:commute_planner/features/route/data/route_result.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final time = DateTime(2026, 12, 26, 14, 30);
  final a = Place(id: 1, name: 'Start', lat: 22.56, lng: 88.34);
  final b = Place(id: 2, name: 'End', lat: 22.56, lng: 88.38);
  final via = Place(id: 3, name: 'Break', lat: 22.56, lng: 88.35);
  final stops = [
    for (var i = 0; i < 5; i++)
      JourneyStop(
        'Stop $i',
        (lat: 22.56, lng: 88.34 + i * .01),
        i == 0
            ? StopKind.start
            : i == 4
            ? StopKind.destination
            : StopKind.pass,
        time,
      ),
  ];
  LocationFix fix(double lng, int seconds, {double lat = 22.56, double accuracy = 9}) =>
      (lat: lat, lng: lng, at: time.add(Duration(seconds: seconds)), accuracy: accuracy);
  void send(JourneyProgress p, LocationFix f) => p.observe(f, f.at);
  test('joining midway, moving, passing a previous stop and reaching the destination', () {
    final p = JourneyProgress(stops);
    send(p, fix(88.36, 0));
    expect(p.current, 2);
    expect(p.target, 3);
    send(p, fix(88.364, 5));
    expect(p.status, AlignmentStatus.between);
    send(p, fix(88.35, 10));
    expect(p.current, 2);
    send(p, fix(88.38, 15));
    expect(p.finished, isTrue);
    expect(p.status, AlignmentStatus.arrived);
    p.select(1);
    expect(p.finished, isFalse);
  });
  test('drift, stale fixes, imprecise readings and out-of-order fixes cannot move progress', () {
    final p = JourneyProgress(stops);
    p.observe(fix(88.38, -45), time);
    p.observe(fix(88.38, 10), time);
    p.observe(fix(88.38, 0, lat: double.nan), time);
    expect(p.fix, isNull);
    send(p, fix(88.36, 10, accuracy: 340));
    expect(p.status, AlignmentStatus.weak);
    send(p, fix(88.36, 9));
    expect(p.current, 0);
    p.clearFix();
    expect(p.fix, isNull);
  });
  test('repeated deviations and recovery, no false warning on a single fix', () {
    final p = JourneyProgress(stops);
    for (final seconds in [0, 2]) {
      send(p, fix(88.36, seconds, lat: 22.58));
      expect(p.status, AlignmentStatus.uncertain);
    }
    send(p, fix(88.36, 7, lat: 22.58));
    expect(p.status, AlignmentStatus.away);
    send(p, fix(88.36, 12));
    expect(p.current, 2);
    expect(p.status, AlignmentStatus.nearby);
    send(p, fix(88.36, 17, lat: 22.58));
    send(p, fix(88.36, 99, lat: 22.58));
    expect(p.status, AlignmentStatus.uncertain);
  });
  test('GPS cannot skip a break or silently choose a later visit to the same stop', () {
    final paused = JourneyProgress([
      stops.first,
      JourneyStop('Market', stops[1].point, StopKind.pause, time),
      stops.last,
    ]);
    send(paused, fix(88.38, 1));
    expect(paused.current, 0);
    send(paused, fix(88.35, 2));
    expect(paused.waitingForBreak, isTrue);
    send(paused, fix(88.38, 10));
    expect(paused.current, 1);
    paused.continueAfterBreak();
    send(paused, fix(88.38, 15));
    expect(paused.finished, isTrue);
    final loop = JourneyProgress([...stops, stops[1]]);
    send(loop, fix(88.35, 0));
    expect(loop.current, 0);
    expect(loop.status, AlignmentStatus.uncertain);
  });
  test('scheduled stop positions survive offline, old caches require a verified feed', () {
    final ride = ScheduledRide(
      tripId: 't',
      serviceDate: 20261226,
      startTime: 100,
      board: 0,
      alight: 2,
      estimated: false,
      calls: [(name: 'B', at: time)],
      stopPoints: [for (final s in stops.skip(1).take(3)) s.point],
    );
    final journey = RouteResult(
      [RouteLeg('BUS', 'X', 'A', 'C', 12, null, ride: ride, departAt: time, arriveAt: time)],
      time,
      time,
      feedVersion: 'V',
    );
    final saved = RouteResult.fromJson(journey.toJson());
    expect(journeyPath(saved, a, b)!.map((s) => s.name), ['Start', 'A', 'B', 'C', 'End']);
    final json = jsonDecode(journey.toJson());
    json['legs'][0]['ride'].remove('points');
    final legacy = RouteResult.fromJson(jsonEncode(json));
    expect(journeyPath(legacy, a, b), isNull);
    GtfsFeed feed(String version, String middle) => GtfsFeed(
      version: version,
      startDate: 20260101,
      endDate: 20270101,
      transfers: const [],
      stops: [GtfsStop('1', 'A', 22.56, 88.35), GtfsStop('2', middle, 22.56, 88.36), GtfsStop('3', 'C', 22.56, 88.37)],
      trips: [
        const GtfsTrip(
          id: 't',
          mode: 'BUS',
          line: 'X',
          headsign: 'C',
          stops: [0, 1, 2],
          arrivals: [],
          departures: [],
          frequencies: [],
          calendar: GtfsCalendar(20260101, 20270101, 127),
        ),
      ],
    );
    expect(journeyPath(legacy, a, b, feed: feed('V', 'B'))![2].point.lng, 88.36);
    expect(journeyPath(legacy, a, b, feed: feed('V', 'wrong')), isNull);
    expect(journeyPath(legacy, a, b, feed: feed('old', 'B')), isNull);
  });
  test('walk and stopover preserve saved pin identity', () {
    final r = RouteResult(
      [
        const RouteLeg('WALK', null, 'Start', 'Break', 10, 0),
        RouteLeg('BREAK', null, 'Break', 'Break', 15, 0, viaPlaceId: 3, departAt: time),
        const RouteLeg('WALK', null, 'Break', 'End', 9, 0),
      ],
      time,
      time,
    );
    expect(journeyPath(r, a, b), isNull);
    expect(journeyPath(r, a, b, via: via)!.map((s) => s.name), ['Start', 'Break', 'End']);
  });
  test('local markers survive restart and deletion without saving places', () async {
    SharedPreferences.setMockInitialValues({});
    final c = ProviderContainer(), reopened = ProviderContainer();
    addTearDown(c.dispose);
    addTearDown(reopened.dispose);
    const first = MapNote('m', 'Food', '🥙', 22.6, 88.33);
    const changed = MapNote('m', 'Cafe', '☕', 22.6, 88.33);
    await c.read(mapNotesProvider.notifier).save(first);
    await c.read(mapNotesProvider.notifier).save(changed);
    final saved = await reopened.read(mapNotesProvider.future);
    expect(saved.single.name, 'Cafe');
    await reopened.read(mapNotesProvider.notifier).save(changed, delete: true);
    expect(await reopened.read(mapNotesProvider.future), isEmpty);
    expect((await SharedPreferences.getInstance()).getKeys(), {MapNotes.key});
    expect(MapNote.parse({'lat': 300, 'lng': 0, 'name': 'Bad', 'emoji': '📍', 'id': 'j'}), isNull);
  });
  test('compound emoji and flags use one character', () {
    for (final e in ['🌏', '👨‍👩‍👧‍👦', '🧑🏾‍⚕️', '🇮🇳', '1️⃣', '❤️', '🚲']) {
      expect(isSingleEmoji(e), isTrue, reason: e);
    }
    for (final bad in ['A', '🌳🌳', '', ' ', '52', '🇮']) {
      expect(isSingleEmoji(bad), isFalse);
    }
  });
  testWidgets('custom emoji can be entered or selected without losing the old value on cancellation', (tester) async {
    String chosen = '🏥';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EmojiPicker(value: chosen, onChanged: (e) => chosen = e),
        ),
      ),
    );
    Future<void> open() async {
      await tester.tap(find.byTooltip('Add custom emoji'));
      await tester.pumpAndSettle();
    }

    await open();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(chosen, '🏥');
    await open();
    await tester.enterText(find.byKey(const Key('custom-emoji')), '🧑🏾‍⚕️');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use emoji'));
    await tester.pumpAndSettle();
    expect(chosen, '🧑🏾‍⚕️');
    await open();
    await tester.tap(find.text('🚲'));
    await tester.pumpAndSettle();
    expect(chosen, '🚲');
  });
}
