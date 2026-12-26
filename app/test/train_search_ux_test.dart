import 'dart:io';

import 'package:commute_planner/app/providers.dart';
import 'package:commute_planner/app/theme.dart';
import 'package:commute_planner/core/api/gtfs_client.dart';
import 'package:commute_planner/features/route/data/local_rail.dart';
import 'package:commute_planner/features/route/data/train_checks.dart';
import 'package:commute_planner/features/route/ui/local_trains.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Schedule extends GtfsClient {
  _Schedule(this.feed);
  final GtfsFeed feed;
  int reads = 0;
  @override
  GtfsFeed get loadedFeed => feed;
  @override
  Future<GtfsFeed> schedule({bool refresh = false}) async {
    reads++;
    return feed;
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  if (target.hitTestable().evaluate().isEmpty) await tester.ensureVisible(target.first);
  await tester.pumpAndSettle();
  await tester.tap(target.first);
  await tester.pumpAndSettle();
}

Future<void> _open(WidgetTester tester, _Schedule client, RailStations stations, {double scale = 1}) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        directionsProvider.overrideWithValue(client),
        stationCodesProvider.overrideWith((ref) async => stations),
        ntesProvider.overrideWithValue(null),
        lokoProvider.overrideWith((ref) => fail('Browsing must never request a live report')),
        railcoreProvider.overrideWithValue(null),
      ],
      child: MaterialApp(
        theme: buildTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) =>
                TextButton(onPressed: () => showLocalTrains(context), child: const Text('Open trains')),
          ),
        ),
      ),
    ),
  );
  await _tap(tester, find.text('Open trains'));
}

const _search = Key('train-search');
const _destination = Key('train-destination');
const _stopSearch = Key('search-train-stop');
const _codes = {
  's': 'SDAH',
  'd': 'DDJ',
  'c': 'DDC',
  'r': 'RIS',
  'p': 'SEP',
  'b': 'BP',
  'k': 'KNJ',
  'n': 'NBE',
  'm': 'X',
};
final _stations = RailStations('sample', _codes);
final _now = DateTime.utc(2026, 12, 25, 10); // 15:30 IST

GtfsTrip _trip(String number, int start, List<int> stops, {bool partial = false, bool zero = false}) {
  final dep = [for (int i = 0; i < stops.length; i++) start + 300 * i];
  final arr = [...dep];
  if (partial) {
    arr.first -= 60;
    dep.last += 60;
  }
  if (zero) arr[2] = dep[1];
  return GtfsTrip(
    id: 'rail_$number',
    mode: 'TRAIN',
    line: 'Local',
    headsign: '',
    stops: stops,
    arrivals: arr,
    departures: dep,
    frequencies: const [],
    calendar: const GtfsCalendar(20200101, 20991231, 127),
  );
}

GtfsFeed _fixture() => GtfsFeed(
  stops: const [
    GtfsStop('s', 'Sealdah', 22.55, 88.35),
    GtfsStop('d', 'Dum Dum Junction', 22.57, 88.34),
    GtfsStop('c', 'Dum Dum Cantonment', 22.58, 88.37),
    GtfsStop('r', 'Rishra', 22.72, 88.38),
    GtfsStop('p', 'Sodpur', 22.77, 88.38),
    GtfsStop('b', 'Barrackpore', 22.81, 88.38),
    GtfsStop('k', 'Krishnanagar City Junction', 22.86, 88.38),
    GtfsStop('n', 'New Barrackpore', 22.80, 88.38),
    GtfsStop('m', 'Madhabpur', 22.81, 88.38),
  ],
  trips: [
    _trip('00123', 15 * 3600 + 25 * 60, [0, 1, 2, 3, 4, 5, 6], partial: true, zero: true),
    _trip('00234', 15 * 3600 + 40 * 60, [8, 7, 4, 6]),
    _trip('00345', 15 * 3600 + 50 * 60, [0, 3, 4, 6]),
    _trip('00346', 15 * 3600 + 50 * 60, [0, 3, 4, 6]),
    _trip('00456', 23 * 3600 + 58 * 60, [0, 4, 5, 6]),
  ],
  transfers: const [],
  version: 'sample',
  startDate: 20200101,
  endDate: 20991231,
);

Future<void> _type(WidgetTester tester, String text, [Key key = _search]) async {
  await tester.enterText(find.byKey(key), text);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('exact names, codes, whitespace and number forms never substitute a different station', () {
    final feed = _fixture();
    List<LocalRun> search(String text) => searchLocalTrains(feed, _stations, _now, text);
    for (final query in ['BP', ' bp ', 'Barrackpore']) {
      expect(search(query).map((r) => r.name(r.board)), everyElement('Barrackpore'));
      expect(search(query), hasLength(1));
    }
    expect(search('Dum  Dum  Jn.').single.name(1), 'Dum Dum Junction');
    expect(search('dumdum').map((r) => r.board), [1, 2]);
    for (final query in ['00123', '  Train No. 00123  ', '#00123', '০০১২৩', '००१२३']) {
      expect(search(query).single.trip.id, 'rail_00123');
    }
    expect(search('001234'), isEmpty);
    expect(search('...'), isEmpty);
  });

  test('upcoming departures precede earlier runs, past trains remain searchable by number', () {
    final feed = _fixture();
    List<String> numbers(String q) => searchLocalTrains(feed, _stations, _now, q).map((r) => r.trip.id).toList();
    expect(numbers(''), ['rail_00234', 'rail_00345', 'rail_00346', 'rail_00456']);
    expect(numbers('00').last, 'rail_00123');
    expect(numbers('00123'), ['rail_00123']);
    expect(numbers('SDAH'), ['rail_00345', 'rail_00346', 'rail_00456']);
    expect(searchLocalTrains(feed, _stations, _now.add(const Duration(seconds: 1)), 'dumdum').single.board, 2);
  });

  test('both ends of a direct trip must be in order, with a positive scheduled duration', () {
    final feed = _fixture();
    List<LocalRun> direct(String from, String to) => searchLocalTrains(feed, _stations, _now, from, destination: to);
    expect(direct('DDJ', 'DDC'), isEmpty);
    expect(direct('BP', 'DDJ'), isEmpty);
    expect(direct('BP', 'BP'), isEmpty);
    final run = direct('DDJ', 'BP').single;
    expect(run.partialStart && run.partialEnd, isTrue);
    expect(run.board, 1);
    expect(run.alight, 5);
    expect(run.leg(run.board, run.alight).minutes, 20);
    expect(run.arrival, run.at(run.trip.arrivals[5]));
  });

  test('midnight results use the boarding date and preserve the earlier start date', () {
    final midnight = DateTime.utc(2026, 12, 25, 18, 31);
    final feed = _fixture();
    final run = searchLocalTrains(feed, _stations, midnight, 'SEP', destination: 'BP').first;
    expect(run.trip.id, 'rail_00456');
    expect(railDate(run.day), 20261225);
    expect(railDate(railClock(run.departure)), 20261226);
    expect(searchLocalTrains(feed, _stations, midnight, '00456').first.day, run.day);
  });

  testWidgets('direct trip picks both stations, shows clipping, searches calls and preserves filters on back', (
    tester,
  ) async {
    final client = _Schedule(_fixture());
    await _open(tester, client, _stations);
    await _tap(tester, find.text('Tomorrow'));
    await _type(tester, 'SDAH');
    await _tap(tester, find.byTooltip('Filter by destination'));
    await _type(tester, 'BP', _destination);
    expect(find.textContaining('Partial timetable'), findsOneWidget);
    await _tap(tester, find.textContaining('Train 00123'));
    expect(find.text('Barrackpore'), findsOneWidget);
    expect(find.textContaining('covers part of the run'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('rail-exit')));
    await _type(tester, 'SEP', _stopSearch);
    await _tap(tester, find.text('Sodpur · SEP'));
    expect(find.text('Sodpur'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('rail-board')));
    await _type(tester, 'DDJ', _stopSearch);
    await _tap(tester, find.text('Dum Dum Junction · DDJ'));
    await _tap(tester, find.byKey(const Key('rail-exit')));
    expect(find.text('Dum Dum Cantonment · DDC'), findsNothing);
    await _tap(tester, find.byTooltip('Close station list'));
    await _tap(tester, find.byTooltip('Back to trains'));
    expect(find.text('Sealdah → Barrackpore'), findsWidgets);
    await _tap(tester, find.byTooltip('Remove destination'));
    expect(find.byKey(_destination), findsNothing);
    expect(client.reads, 1);
  });

  testWidgets('narrow large text, day switching and an open keyboard never require provider requests', (tester) async {
    final client = _Schedule(_fixture());
    await _open(tester, client, _stations, scale: 1.7);
    await _type(tester, '#00123');
    await _tap(tester, find.text('Tomorrow'));
    await tester.pump(const Duration(minutes: 2));
    await tester.scrollUntilVisible(
      find.textContaining('Train 00123'),
      150,
      scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first,
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.textContaining('Train 00123'));
    await _tap(tester, find.byKey(const Key('rail-board')));
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();
    await _type(tester, 'missing', _stopSearch);
    expect(find.textContaining('No matching stop'), findsOneWidget);
    await _type(tester, 'DDJ', _stopSearch);
    expect(find.text('Dum Dum Junction · DDJ'), findsOneWidget);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip('Close station list'));
    await _tap(tester, find.byTooltip('Back to trains'));
    expect(client.reads, 1);
  });

  const path = String.fromEnvironment('RAIL_TEST_FEED');
  if (path.isNotEmpty) {
    testWidgets('downloaded Kolkata timetable: exact codes open only the right boarding station', (tester) async {
      final feed = parseGtfs(File(path).readAsBytesSync());
      final stations = await RailStations.load();
      final client = _Schedule(feed);
      await _open(tester, client, stations);
      await _tap(tester, find.text('Tomorrow'));
      for (final (code, name) in [
        ('BP', 'Barrackpore'),
        ('SEP', 'Sodpur'),
        ('RIS', 'Rishra'),
        ('DH', 'Diamond Harbour'),
      ]) {
        await _type(tester, code);
        final displayed = tester.widgetList<ListTile>(find.byType(ListTile)).map((t) => (t.title! as Text).data!);
        expect(displayed, isNotEmpty);
        expect(displayed, everyElement(startsWith('$name → ')), reason: code);
      }
      await _type(tester, '৩১৮৩১');
      await _tap(tester, find.byTooltip('Filter by destination'));
      await _type(tester, 'BP', _destination);
      expect(find.textContaining('15:25 → 15:58'), findsOneWidget);
      await _tap(tester, find.textContaining('Train 31831'));
      expect(find.text('Barrackpore'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('rail-exit')));
      await _type(tester, 'DDJ', _stopSearch);
      await _tap(tester, find.text('Dum Dum Junction · DDJ'));
      expect(find.text('Dum Dum Junction'), findsOneWidget);
      await _tap(tester, find.byTooltip('Back to trains'));
      await _tap(tester, find.byTooltip('Remove destination'));
      await _type(tester, '38721');
      expect(find.textContaining('Partial timetable'), findsOneWidget);
      await _tap(tester, find.textContaining('Train 38721'));
      expect(find.textContaining('covers part of the run'), findsOneWidget);
      await _tap(tester, find.byTooltip('Back to trains'));
      await _type(tester, '32238');
      await _tap(tester, find.textContaining('Train 32238'));
      await _tap(tester, find.byKey(const Key('rail-board')));
      await _type(tester, 'BLYH', _stopSearch);
      await _tap(tester, find.text('Bally Halt · BLYH'));
      await _tap(tester, find.byKey(const Key('rail-exit')));
      expect(find.text('Bally Ghat · BLYG'), findsNothing);
      expect(find.text('Dum Dum Junction · DDJ'), findsOneWidget);
      expect(client.reads, 1);
    });
  }
}
