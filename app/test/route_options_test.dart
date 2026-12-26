import 'package:commute_planner/core/utils/time_utils.dart';
import 'package:commute_planner/features/plan/ui/route_options.dart';
import 'package:commute_planner/features/route/data/route_result.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final day = tomorrowDate();
  final routes = [
    RouteResult(
      const [
        RouteLeg('WALK', null, 'Home', 'A', 7, 0),
        RouteLeg('BUS', 'S-12', 'A', 'B', 11, 10),
        RouteLeg('METRO', 'Blue Line', 'B', 'C', 20, 15),
      ],
      atTime(day, 9, 12),
      atTime(day, 9, 50),
    ),
    RouteResult(const [RouteLeg('WALK', null, 'A', 'B', 12, 0)], atTime(day, 9, 40), atTime(day, 9, 52)),
    RouteResult(const [RouteLeg('FERRY', null, 'A', 'C', 30, null)], atTime(day, 9, 24), atTime(day, 9, 54)),
    RouteResult([RouteLeg('TRAIN', 'Express ' * 30, 'A', 'C', 25, 20)], atTime(day, 0, 2), atTime(day, 0, 27)),
  ];
  Finder card(int i) => find.byKey(ValueKey('route-option-$i'));

  Future<void> show(WidgetTester tester, {int initial = 0, int? count, double scale = 1}) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var value = initial;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: StatefulBuilder(
                builder: (context, setState) => RouteOptions(
                  routes: routes.take(count ?? routes.length).toList(),
                  selectedIndex: value,
                  onSelected: (index) => setState(() => value = index),
                  bufferMinutes: 5,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('hides the chooser when there are no alternatives', (tester) async {
    for (final count in [0, 1]) {
      await show(tester, count: count);
      expect(card(0), findsNothing);
      expect(find.byTooltip('Next route'), findsNothing);
    }
  });

  testWidgets('cards compare buffered times, lines, changes, walking and known or missing fares', (tester) async {
    await show(tester);
    expect(find.text('9:07 → 9:50'), findsOneWidget);
    expect(find.text('43 min'), findsOneWidget);
    expect(tester.widget<Semantics>(card(0)).properties.label, contains('43 min including 5 min buffer'));
    expect(find.text('₹25 · 1 change · 7 min walk'), findsOneWidget);
    expect(find.textContaining('Bus S-12', findRichText: true), findsOneWidget);
    expect(find.textContaining('Metro Blue Line', findRichText: true), findsOneWidget);
    expect(find.text('₹0 · Walk only'), findsOneWidget);
    expect(find.text('Fare unknown · Direct · No walk'), findsOneWidget);
    expect(find.text('Today 23:57 → 0:27'), findsOneWidget);
    expect(find.text('30 min'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('duration follows the displayed minutes across midnight and ignores hidden seconds', () {
    final start = DateTime(2026, 12, 25, 19, 58);
    expect(journeyDurationLabel(start, DateTime(2026, 12, 25, 20, 55)), '57 min');
    expect(journeyDurationLabel(start, DateTime(2026, 12, 25, 20, 55, 45)), '57 min');
    expect(journeyDurationLabel(start, DateTime(2026, 12, 26, 0, 1)), '243 min');
    expect(journeyDurationLabel(start, start.add(const Duration(seconds: 20))), 'Under 1 min');
    expect(journeyDurationLabel(start, start.subtract(const Duration(minutes: 1))), 'Duration unavailable');
  });

  testWidgets('swiping and tapping changes selection and the arrows bring it back into view', (tester) async {
    await show(tester);
    expect(find.text('ROUTES · 1/4'), findsOneWidget);
    await tester.drag(card(0), const Offset(-240, 0));
    await tester.pumpAndSettle();
    await tester.tap(card(1));
    await tester.pumpAndSettle();
    expect(find.text('ROUTES · 2/4'), findsOneWidget);
    expect(tester.widget<Semantics>(card(1)).properties.selected, isTrue);
    expect(tester.widget<Semantics>(card(0)).properties.selected, isFalse);
    await tester.tap(find.byTooltip('Previous route'));
    await tester.pumpAndSettle();
    expect(find.text('ROUTES · 1/4'), findsOneWidget);
    expect(tester.getTopLeft(card(0)).dx, closeTo(20, 1));
    await tester.tap(find.byTooltip('Next route'));
    await tester.pumpAndSettle();
    expect(find.text('ROUTES · 2/4'), findsOneWidget);
    expect(tester.getCenter(card(1)).dx, closeTo(160, 1));
  });

  testWidgets('a restored late selection and large text fit a narrow sheet', (tester) async {
    await show(tester, initial: 3, scale: 2);
    expect(tester.getTopRight(card(3)).dx, closeTo(300, 1));
    expect(tester.widget<Semantics>(card(3)).properties.label, contains('including 5 min buffer'));
    expect(tester.takeException(), isNull);
  });
}
