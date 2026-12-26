import 'dart:convert';

import 'package:commute_planner/app/providers.dart';
import 'package:commute_planner/app/theme.dart';
import 'package:commute_planner/core/api/gtfs_client.dart';
import 'package:commute_planner/core/utils/time_utils.dart';
import 'package:commute_planner/features/route/data/route_result.dart';
import 'package:commute_planner/features/route/ui/service_updates.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Client extends GtfsClient {
  _Client({bool enabled = true}) : super(realtimeUrl: enabled ? 'https://transit.example.org/live' : '');
  GtfsRealtime? next;
  int polls = 0;

  @override
  Future<GtfsRealtime?> updates({bool force = false}) async {
    polls++;
    return latest = next;
  }
}

// Start a synthetic run near the widget's wall clock so it remains fresh
// regardless of the machine's date or zone. Boarding is at the second stop.
class _Journey {
  final now = DateTime.now();
  late final start = DateTime.fromMillisecondsSinceEpoch((now.millisecondsSinceEpoch ~/ 60000 + 5) * 60000);
  late final ist = start.toUtc().add(const Duration(hours: 5, minutes: 30));
  late final date = ist.year * 10000 + ist.month * 100 + ist.day;
  late final seconds = ist.hour * 3600 + ist.minute * 60;
  DateTime at(int minutes) => start.add(Duration(minutes: minutes));

  late final route = RouteResult(
    [
      const RouteLeg('WALK', null, 'Home', 'Pier', 2, 0),
      RouteLeg(
        'FERRY',
        'F1',
        'Pier',
        'Harbour',
        12,
        6,
        headsign: 'East',
        stops: 3,
        departAt: at(4),
        arriveAt: at(16),
        ride: ScheduledRide(
          tripId: 'run',
          serviceDate: date,
          startTime: seconds,
          board: 1,
          alight: 4,
          estimated: false,
          calls: [(name: 'Market', at: at(8)), (name: 'Bridge', at: at(12))],
        ),
      ),
    ],
    at(0),
    at(16),
    feedVersion: 'fixture',
  );

  GtfsRealtime snapshot({bool canceled = false, String id = 'run', String version = 'fixture'}) {
    final times = [for (var i = 0; i < 5; i++) seconds + i * 240];
    final feed = GtfsFeed(
      version: version,
      startDate: date,
      endDate: date,
      transfers: const [],
      stops: [
        for (final name in ['Depot', 'Pier', 'Market', 'Bridge', 'Harbour']) GtfsStop(name, name, 22.50, 88.30),
      ],
      trips: [
        GtfsTrip(
          id: 'run',
          mode: 'FERRY',
          line: 'F1',
          headsign: 'East',
          stops: const [0, 1, 2, 3, 4],
          sequences: const [1, 10, 15, 17, 20],
          arrivals: times,
          departures: times,
          frequencies: const [],
          calendar: GtfsCalendar(date, date, 127),
        ),
      ],
    );
    final stamp = now.millisecondsSinceEpoch ~/ 1000;
    final trip = {'tripId': id, 'startDate': '$date'};
    final bytes = utf8.encode(
      jsonEncode({
        'header': {'gtfsRealtimeVersion': '2.0', 'timestamp': stamp, 'feedVersion': version},
        'entity': [
          {
            'id': 'gps',
            'vehicle': {
              'trip': trip,
              'timestamp': stamp,
              'position': {'latitude': 22.50123, 'longitude': 88.30456},
            },
          },
          {
            'id': 'times',
            'tripUpdate': {
              'trip': {...trip, if (canceled) 'scheduleRelationship': 'CANCELED'},
              'timestamp': stamp,
              if (!canceled)
                'stopTimeUpdate': [
                  {
                    'stopSequence': 10,
                    'departure': {'delay': 120},
                  },
                  {'stopSequence': 15, 'scheduleRelationship': 'SKIPPED'},
                  {
                    'stopSequence': 20,
                    'arrival': {'delay': 180},
                  },
                ],
            },
          },
        ],
      }),
    );
    return parseGtfsRealtime(bytes, feed, now: now);
  }
}

Future<void> _preview(WidgetTester tester, _Client client, RouteResult route) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [directionsProvider.overrideWithValue(client)],
      child: MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ServiceUpdates(route: route, arriveBy: route.arriveAt),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _expand(WidgetTester tester) async {
  await tester.tap(find.text('All stops and times'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('short rail connection counts spare minutes once and allows for the walk', (tester) async {
    final j = _Journey();
    final client = _Client(enabled: false);
    RouteResult journey(int boarding, {int walk = 0, String mode = 'TRAIN'}) => RouteResult(
      [
        RouteLeg('TRAIN', '31339', 'Sealdah', 'Dum Dum', 11, null, departAt: j.at(0), arriveAt: j.at(11)),
        RouteLeg('BREAK', null, 'Dum Dum', 'Dum Dum', 15, 0, departAt: j.at(11), arriveAt: j.at(27)),
        if (walk > 0) RouteLeg('WALK', null, 'Dum Dum', 'Dum Dum Junction', walk, 0),
        RouteLeg(
          mode,
          '30123',
          'Dum Dum Junction',
          'Barrackpore',
          21,
          null,
          departAt: j.at(boarding),
          arriveAt: j.at(boarding + 21),
        ),
      ],
      j.at(0),
      j.at(boarding + 21),
      feedVersion: 'fixture',
    );
    await _preview(tester, client, journey(29));
    expect(find.textContaining('3 min to board at Dum Dum Junction after your break.'), findsOneWidget);
    await _preview(tester, client, journey(31, walk: 2));
    expect(find.textContaining('3 min to board at Dum Dum Junction after your break and walk.'), findsOneWidget);
    await _preview(tester, client, journey(31));
    expect(find.textContaining('Tight connection'), findsNothing);
    await _preview(tester, client, journey(29, mode: 'BUS'));
    expect(find.textContaining('Tight connection'), findsNothing);
  });

  testWidgets('a matching observation shows boarding, arrival, position, skipped and predicted intermediate stops', (
    tester,
  ) async {
    final j = _Journey();
    final original = j.route.toJson();
    final client = _Client()..next = j.snapshot();
    await _preview(tester, client, j.route);
    expect(client.polls, 1);
    expect(find.textContaining('Board ${fmtTime(j.at(6))} (2 min late)'), findsOneWidget);
    expect(find.textContaining('Arrive ${fmtTime(j.at(19))} (3 min late)'), findsOneWidget);
    expect(find.textContaining('Observed '), findsOneWidget);
    expect(find.text('Vehicle 22.50123, 88.30456'), findsOneWidget);
    expect(find.textContaining('misses your arrival time'), findsOneWidget);
    await _expand(tester);
    expect(find.text('Pier · Expected ${fmtTime(j.at(6))}'), findsOneWidget);
    expect(find.text('Market · Skipped'), findsOneWidget);
    expect(find.text('Bridge · Expected ${fmtTime(j.at(14))}'), findsOneWidget);
    expect(find.text('Harbour · Expected ${fmtTime(j.at(19))}'), findsOneWidget);
    expect(find.text('Depot'), findsNothing);
    expect(j.route.toJson(), original);
  });

  testWidgets('without a provider, the preview still explains every stop, walk, wait and fare', (tester) async {
    final j = _Journey();
    final client = _Client(enabled: false)..latest = j.snapshot();
    await _preview(tester, client, j.route);
    expect(find.textContaining('Timetable only'), findsOneWidget);
    await _expand(tester);
    expect(find.text('Walk 2 min · Home → Pier'), findsOneWidget);
    expect(find.text('2 min for waiting and boarding at Pier'), findsOneWidget);
    expect(find.text('F1 towards East'), findsOneWidget);
    for (final (name, minutes) in [('Pier', 4), ('Market', 8), ('Bridge', 12), ('Harbour', 16)]) {
      expect(find.text(name), findsOneWidget);
      expect(find.text(fmtTime(j.at(minutes))), findsOneWidget);
    }
    expect(find.text('12 min · 3 stops · ₹6'), findsOneWidget);
    await tester.pump(const Duration(seconds: 60));
    expect(client.polls, 0);
    expect(find.textContaining('Observed '), findsNothing);
    expect(find.textContaining('Expected '), findsNothing);
  });

  testWidgets('polling replaces a prediction with cancellation, then clears it for an unknown trip', (tester) async {
    final j = _Journey();
    final client = _Client()..next = j.snapshot();
    await _preview(tester, client, j.route);
    expect(find.textContaining('Board '), findsOneWidget);
    client.next = j.snapshot(canceled: true);
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.text('F1 is canceled.'), findsOneWidget);
    expect(find.textContaining('Vehicle '), findsNothing);
    expect(find.textContaining('Board '), findsNothing);
    client.next = j.snapshot(id: 'unknown');
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(client.polls, 3);
    expect(find.textContaining('No fresh update'), findsOneWidget);
    expect(find.textContaining('on time'), findsNothing);
    expect(find.textContaining('canceled'), findsNothing);
    expect(find.textContaining('Observed '), findsNothing);
  });

  testWidgets('a different timetable version never overlays a matching trip ID', (tester) async {
    final j = _Journey();
    final client = _Client()..next = j.snapshot(version: 'newer');
    await _preview(tester, client, j.route);
    expect(find.textContaining('Timetable changed'), findsOneWidget);
    expect(find.textContaining('Observed '), findsNothing);
    await _expand(tester);
    expect(find.text('Market'), findsOneWidget);
    expect(find.textContaining('Expected '), findsNothing);
  });
}
