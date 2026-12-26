import 'package:commute_planner/features/guide/trip_guide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<void> tap(WidgetTester tester, Finder target) async {
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        target,
        150,
        scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
      );
    }
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> start(WidgetTester tester, {double scale = 1, Size size = const Size(320, 640)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                final result = await showModalBottomSheet<GuideAction>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => const TripGuide(),
                );
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result?.name ?? 'done')));
                }
              },
              child: const Text('Start'),
            ),
          ),
        ),
      ),
    );
    await tap(tester, find.text('Start'));
  }

  testWidgets('arrival, route changes, system back, retained selection and final handoff', (tester) async {
    await start(tester);
    await tap(tester, find.text('09:30'));
    await tap(tester, find.text('See routes'));
    expect(find.text('Howrah → Bandel by 09:30'), findsOneWidget);
    await tap(tester, find.byTooltip('Next route'));
    await tap(tester, find.text('View journey'));
    expect(find.text('8:13'), findsOneWidget);
    expect(find.textContaining('10 min to spare'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('ROUTES · 2/2'), findsOneWidget);
    await tap(tester, find.byTooltip('Previous route'));
    await tap(tester, find.text('View journey'));
    expect(find.text('8:28'), findsOneWidget);
    await tap(tester, find.text('Next'));
    await tap(tester, find.text('Plan my trip'));
    expect(find.text('plan'), findsOneWidget);
  });

  for (final pair in [('Nearby stops', 'nearby'), ('Local trains', 'trains')]) {
    testWidgets('large text on a small phone reaches ${pair.$1}', (tester) async {
      await start(tester, scale: 2);
      for (final action in ['See routes', 'View journey', 'Next', pair.$1]) {
        await tap(tester, find.text(action));
        expect(tester.takeException(), isNull);
      }
      expect(find.text(pair.$2), findsOneWidget);
    });
  }

  testWidgets('skip from a later step closes the sample with no real action', (tester) async {
    await start(tester, size: const Size(640, 320));
    await tap(tester, find.text('See routes'));
    await tap(tester, find.text('Skip'));
    expect(find.text('done'), findsOneWidget);
  });

  test('dismissing the invitation persists only a separate preference', () async {
    SharedPreferences.setMockInitialValues({'prefs_v1': 'existing'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(guideSeen), isFalse);
    await container.read(guideSeen.notifier).dismiss();
    expect(container.read(guideSeen), isTrue);
    final sp = await SharedPreferences.getInstance();
    expect(sp.getBool(guideSeenKey), isTrue);
    expect(sp.getString('prefs_v1'), 'existing');
    expect(sp.getKeys(), {'prefs_v1', guideSeenKey});
  });
}
