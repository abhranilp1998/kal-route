import 'package:commute_planner/app/theme.dart';
import 'package:commute_planner/features/route/data/route_result.dart';
import 'package:commute_planner/features/route/ui/rider_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

RouteLeg _bus(String line, String trip, String headsign, {String from = 'Private pin'}) => RouteLeg(
  'BUS',
  line,
  from,
  'Other pin',
  25,
  null,
  headsign: headsign,
  ride: ScheduledRide(
    tripId: trip,
    serviceDate: 20261225,
    startTime: 68400,
    board: 1,
    alight: 2,
    estimated: true,
    calls: const [],
  ),
);

Future<List<String>> _open(
  WidgetTester tester,
  List<RouteLeg> legs, {
  String? version = '20261006',
  double scale = 1,
}) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final now = DateTime.utc(2026, 12, 25, 13);
  final route = RouteResult(legs, now, now.add(const Duration(minutes: 40)), feedVersion: version);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData.fromView(tester.view).copyWith(textScaler: TextScaler.linear(scale)),
          child: SingleChildScrollView(padding: const EdgeInsets.all(20), child: RiderLinks(route)),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Check with operators'));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  return tester.widgetList<RiderLink>(find.byType(RiderLink)).map((link) => link.url).toList();
}

void main() {
  testWidgets('exact private corridors open distinct passenger pages and never share pins', (tester) async {
    final urls = await _open(tester, [
      _bus('45', 'bus_45_d0', 'Baishnabghata'),
      _bus('45', 'bus_45_d1', 'Airport 1no'),
      _bus('45B', 'bus_45b_d1', 'Building More'),
      _bus('45B', 'bus_45b_d0', 'Garia Station'),
    ], scale: 1.7);
    expect(urls.where((url) => url.contains('busbusgo.in')), [
      'https://www.busbusgo.in/community/ref-route-1db5438c921b8922e84e',
      'https://www.busbusgo.in/community/ref-route-a8520d168d34a7e64010',
    ]);
    expect(urls, contains('https://www.calcuttatramways.com/notice/'));
    expect(
      urls,
      contains('https://www.calcuttatramways.com/wp-content/uploads/2026/07/control_room_order_of_3_stus.pdf'),
    );
    expect(urls.any((url) => url.contains('pin')), isFalse);
    expect(find.textContaining('missing report'), findsOneWidget);
  });

  testWidgets('airport route pages warn about Kaikhali and leave ambiguous routes searchable', (tester) async {
    final urls = await _open(tester, [
      _bus('VS-1', 'bus_vs1_d0', 'Esplanade L20', from: 'Kaikhali'),
      _bus('VS-2', 'bus_vs2_d1', 'Kaikhali'),
      _bus('AC-39', 'bus_ac39_d0', 'Howrah Station'),
    ]);
    expect(urls.where((url) => url.contains('busbusgo.in')), [
      'https://www.busbusgo.in/community/ref-route-02fef0f89b767d2ebfd1',
      'https://www.busbusgo.in/community/ref-route-2835e736f36a802d1efc',
      'https://www.busbusgo.in/',
    ]);
    expect(find.textContaining('Kaikhali'), findsOneWidget);
  });

  testWidgets('a matching label alone never selects an unverified line or direction', (tester) async {
    final urls = await _open(tester, [
      _bus('45B', 'bus_45_d0', 'Baishnabghata'),
      _bus('45B', 'bus_45b_d1', 'Garia Station'),
      _bus('45B', 'bus_45b_d0?a=b', 'Garia Station'),
      const RouteLeg('BUS', 'VS-1', 'A', 'B', 20, null),
    ]);
    expect(urls.where((url) => url.contains('busbusgo.in')), ['https://www.busbusgo.in/']);
  });

  for (final version in [null, '20271006']) {
    testWidgets('unknown timetable $version falls back to manual route lookup', (tester) async {
      final urls = await _open(tester, [_bus('45B', 'bus_45b_d0', 'Garia Station')], version: version);
      expect(urls.where((url) => url.contains('busbusgo.in')), ['https://www.busbusgo.in/']);
    });
  }

  testWidgets('bus references stay off unrelated journeys', (tester) async {
    final urls = await _open(tester, [const RouteLeg('TRAIN', '45', 'A', 'B', 10, null)]);
    expect(urls, isNotEmpty);
    expect(urls, everyElement(ntesUrl));
  });

  group('passenger app handoff', () {
    const passengerApps = MethodChannel('com.abhranil.commute_planner/passenger_apps');
    const browser = MethodChannel('plugins.flutter.io/url_launcher');
    const store = 'https://play.google.com/store/apps/details?id=in.juspay.jatrisaathi';
    final launched = <MethodCall>[];
    final links = <String>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    void mockApps(bool installed, {bool denied = false}) {
      messenger.setMockMethodCallHandler(passengerApps, (call) async {
        launched.add(call);
        if (denied) throw PlatformException(code: 'blocked');
        return installed;
      });
    }

    setUp(() {
      launched.clear();
      links.clear();
      mockApps(true);
      messenger.setMockMethodCallHandler(browser, (call) async {
        links.add(call.arguments['url'] as String);
        return true;
      });
    });
    tearDown(() {
      messenger.setMockMethodCallHandler(passengerApps, null);
      messenger.setMockMethodCallHandler(browser, null);
    });

    Future<void> tap(WidgetTester tester, String title) async {
      final button = find.text(title);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    testWidgets('installed apps only open on tap with no arguments and explicit web links bypass apps', (tester) async {
      await _open(tester, [
        const RouteLeg('TRAIN', 'Local', 'Private pin', 'Station', 9, null),
        _bus('45', 'bus_45_d0', 'Baishnabghata'),
      ]);
      expect(launched, isEmpty);
      expect(links, isEmpty);
      await tap(tester, 'Indian Railways · NTES');
      await tap(tester, 'Open Yatri Sathi');
      expect(launched.map((call) => call.method), ['openNtes', 'openYatriSathi']);
      expect(launched.map((call) => call.arguments), everyElement(isNull));
      expect(links, isEmpty);
      await tap(tester, 'NTES website');
      await tap(tester, 'Yatri Sathi · Google Play');
      expect(links, [ntesUrl, store]);
      expect(launched, hasLength(2));
    });

    testWidgets('missing or blocked apps use only official public URLs and copy only once', (tester) async {
      mockApps(false);
      var copies = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                RiderLink('Copy 00123 & open NTES', ntesUrl, primary: true, beforeOpen: () => copies++),
                const RiderLink('Bus app', store),
                const RiderLink('Other', '${ntesUrl}other'),
              ],
            ),
          ),
        ),
      );
      await tap(tester, 'Copy 00123 & open NTES');
      expect(copies, 1);
      mockApps(false, denied: true);
      await tap(tester, 'Bus app');
      await tap(tester, 'Other');
      expect(launched.map((call) => call.method), ['openNtes', 'openYatriSathi']);
      expect(links, [ntesUrl, store, '${ntesUrl}other']);
    });

    testWidgets('non-Android builds keep website and store links without a platform call', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        await _open(tester, [
          const RouteLeg('TRAIN', 'Local', 'Origin', 'Station', 9, null),
          _bus('45', 'bus_45_d0', 'Baishnabghata'),
        ]);
        expect(find.text('Open Yatri Sathi'), findsNothing);
        await tap(tester, 'Indian Railways · NTES');
        await tap(tester, 'Yatri Sathi · Google Play');
        expect(launched, isEmpty);
        expect(links, [ntesUrl, store]);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}
