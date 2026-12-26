import 'dart:convert';
import 'dart:typed_data';

import 'package:commute_planner/core/api/directions_client.dart';
import 'package:commute_planner/core/api/gtfs_client.dart';
import 'package:commute_planner/core/geo/walk_links.dart';
import 'package:commute_planner/features/live/data/india_transit.dart';
import 'package:commute_planner/features/live/data/networks.dart';
import 'package:commute_planner/features/live/ui/live_transit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures/gtfs_sample.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.utc(2026, 12, 26, 12);
  final stamp = now.millisecondsSinceEpoch ~/ 1000;
  const city = IndiaSystem(
    'delhi',
    'Delhi',
    'Delhi',
    'https://maps.reclaim.city/delhi/',
    gps: true,
    arrivals: true,
    schedule: true,
  );
  final bus = {'bus': 'BUS1', 'route': '534', 'lat': 28.1, 'lon': 77.2, 'fix_age_s': 9, 'ac': true};
  IndiaTransit api(Map<String, dynamic> data, {int code = 200, void Function(Uri)? seen}) => IndiaTransit(
    clock: () => now,
    client: MockClient((req) async {
      seen?.call(req.url);
      return http.Response.bytes(utf8.encode(jsonEncode(data)), code);
    }),
  );
  test('India networks and optional international directory contain public URLs and explicit coverage', () async {
    final india = await IndiaSystem.list();
    expect(india.first.id, 'kolkata');
    expect(india.first.matches('কলকাতা'), isTrue);
    expect(india.singleWhere((s) => s.matches('दिल्ली')).id, 'delhi');
    expect(india.singleWhere((s) => s.matches('ಬೆಂಗಳೂರು')).id, 'bengaluru');
    expect(india.first.choices, [IndiaQuery.stop]);
    expect(india.where((n) => n.gps).length, greaterThan(10));
    expect(india.every((n) => n.choices.isNotEmpty && validFeedUrl(n.map)), isTrue);
    expect(india.map((i) => i.id).toSet(), hasLength(india.length));
    expect((await Network.list()).where((n) => !n.directory).length, greaterThan(3));
  });
  test('Indian numerals, explicit route query, fresh positions only and expiry', () async {
    expect(normaliseTransitQuery(' KIA-८ '), 'KIA-8');
    expect(normaliseTransitQuery('৫৩৪'), '534');
    expect(normaliseTransitQuery('೧೨೩'), '123');
    late Uri sent;
    final app = api({
      'system': 'delhi',
      'feed_age_s': 8,
      'buses': [
        bus,
        {...bus, 'bus': 'old', 'fix_age_s': 76},
        {...bus, 'bus': 'bad', 'lat': 100},
        {...bus, 'bus': 'empty', 'lat': 0, 'lon': 0},
        {...bus, 'bus': 'no age', 'fix_age_s': null},
      ],
    }, seen: (u) => sent = u);
    final data = await app.check(city, IndiaQuery.route, '५३४');
    expect(sent.toString(), 'https://api.reclaim.city/transit/v1/buses?system=delhi&route=534');
    expect(data.vehicles.single.id, 'BUS1');
    expect(data.vehicles.single.fresh(now.add(const Duration(seconds: 70))), isFalse);
    expect((await app.check(city, IndiaQuery.bus, 'BUS2')).vehicles, isEmpty);
    expect((await app.check(city, IndiaQuery.bus, 'bus 1')).vehicles.single.id, 'BUS1');
  });
  test('stale reports, duplicate bus IDs, wrong networks, quota limits and location text', () async {
    for (final i in [0, 120]) {
      final result = await api({
        'system': 'delhi',
        'feed_age_s': i,
        'buses': [bus, if (i == 0) bus],
      }).check(city, IndiaQuery.route, '534');
      expect(result.vehicles, isEmpty);
    }
    await expectLater(api({'system': 'pune'}).check(city, IndiaQuery.stop, 'Market'), throwsFormatException);
    await expectLater(api({}, code: 429).check(city, IndiaQuery.route, '1'), throwsA(isA<DirectionsException>()));
    await expectLater(api({}).check(city, IndiaQuery.stop, '22.5,88.3'), throwsA(isA<DirectionsException>()));
  });
  test('predictions expire separately from weekday times and cannot override a timetable-only area', () async {
    final row = {'at': '17:45', 'towards': 'Centre', 'route': '8', 'in_min': 15, 'delay_min': 3};
    final data = {
      'system': 'delhi',
      'stop': {'name': 'Central'},
      'live': {
        'feed_age_s': 8,
        'buses': [
          row,
          {...row, 'in_min': -1},
        ],
      },
      'timetable': {
        'departures': [row],
      },
    };
    final r = await api(data).check(city, IndiaQuery.stop, 'Central');
    expect(r.arrivals(now).single.delay, 3);
    expect(r.arrivals(now.add(const Duration(seconds: 80))), isEmpty);
    expect(r.scheduled.single.delay, isNull);
    final local = (await IndiaSystem.list()).first;
    expect((await api({...data, 'system': local.id}).check(local, IndiaQuery.stop, 'Central')).live, isEmpty);
  });
  test('agency time follows daylight saving and distance works at high latitude and the dateline', () {
    final f = parseGtfs(gtfsSample(overrides: {'agency': 'agency_id,agency_timezone\nA,America/New_York\n'}));
    expect(f.serviceOrigin(DateTime.utc(2026, 3, 8)), DateTime.utc(2026, 3, 8, 4));
    expect(f.serviceOrigin(DateTime.utc(2026, 11, 1)), DateTime.utc(2026, 11, 1, 5));
    expect(metres((lat: 60, lng: 179.999), (lat: 60, lng: -179.999)), closeTo(111.2, .2));
  });
  test('network predictions cannot cross provider, trip, vehicle or date', () {
    final trip = {'tripId': 'AB', 'routeId': '12', 'startDate': '20261226'};
    final desc = {
      'trip': trip,
      'timestamp': stamp,
      'vehicle': {'id': 'R'},
    };
    final vp = {
      'id': 'v',
      'vehicle': {
        ...desc,
        'position': {'latitude': 60, 'longitude': 2},
      },
    };
    final tu = {
      'id': 't',
      'tripUpdate': {
        ...desc,
        'stopTimeUpdate': [
          {
            'stopId': 'XYZ',
            'arrival': {'time': stamp + 120},
          },
        ],
      },
    };
    NetworkBoard read(List<Object> rows, {String source = 'one'}) => parseNetworkBoard((
      source: source,
      now: now,
      bytes: Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'header': {'gtfsRealtimeVersion': '2.0', 'timestamp': stamp},
            'entity': rows,
          }),
        ),
      ),
    ));
    final v = read([vp]).vehicles.single;
    final predictions = read([tu]);
    expect(predictions.match(v, now)!.calls.single.stop, 'XYZ');
    expect(read([tu], source: 'two').match(v, now), isNull);
    expect(predictions.match(v, now.add(const Duration(seconds: 95))), isNull);
    expect(read([vp, vp]).vehicles, isEmpty);
    expect(
      read([
        tu,
        {...tu, 'id': 'dup'},
      ]).match(v, now),
      isNull,
    );
    for (final change in [
      {
        'trip': {...trip, 'startDate': '20261225'},
      },
      {
        'trip': {...trip, 'tripId': 'other'},
      },
      {
        'vehicle': {'id': 'old'},
      },
    ]) {
      expect(
        read([
          {
            'id': 't',
            'tripUpdate': {...(tu['tripUpdate'] as Map), ...change},
          },
        ]).match(v, now),
        isNull,
      );
    }
  });
  testWidgets('phone starts in India and never sends a search just by choosing a network', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final systems = await tester.runAsync(IndiaSystem.list);
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var requests = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: LiveTransit(
          systems: systems!,
          client: api({'system': 'delhi', 'feed_age_s': 0, 'buses': []}, seen: (_) => requests++),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('INDIA'), findsOneWidget);
    await tester.tap(find.byKey(const Key('choose-india-network')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Delhi');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delhi (DTC and cluster buses)'));
    await tester.pumpAndSettle();
    expect(requests, 0);
    await tester.enterText(find.byKey(const Key('transit-query')), '534');
    await tester.pump();
    await tester.tap(find.text('Find buses'));
    await tester.pumpAndSettle();
    expect(requests, 1);
    await tester.drag(find.byType(ListView), const Offset(0, -350));
    await tester.pumpAndSettle();
    expect(find.textContaining('No fresh bus'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
