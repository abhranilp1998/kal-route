import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../app/theme.dart';
import '../../../app/widgets.dart';
import '../../../core/utils/time_utils.dart';
import '../../compare/ui/compare_screen.dart';
import '../../guide/trip_guide.dart';
import '../../live/ui/live_transit.dart';
import '../../places/data/place.dart';
import '../../places/ui/add_place_sheet.dart';
import '../data/trip.dart';
import '../data/trip_planner.dart';
import 'add_trip_sheet.dart';
import 'route_options.dart' show journeyDurationLabel;
import 'nearby_stops.dart';
import 'nearby_prefetch.dart';
import '../../route/ui/local_trains.dart';

class TomorrowScreen extends ConsumerWidget {
  const TomorrowScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tripsAsync = ref.watch(tomorrowTripsStreamProvider);
    final trips = tripsAsync.value ?? const <Trip>[];
    final places = {for (final p in ref.watch(placesProvider)) p.id: p};
    final tomorrow = ref.watch(tomorrowProvider);
    final today = ref.watch(todayTripsProvider).value ?? const <Trip>[];
    final needsPlaces = places.length < 2;
    final first =
        trips.isEmpty ||
            cachedRoute(trips.first) == null ||
            trips.first.routeSource == 'example' ||
            trips.first.routeSource == null
        ? null
        : trips.first.leaveAt;

    final empty = trips.isEmpty && today.isEmpty;
    final action = needsPlaces ? 'Add place' : 'Add trip';
    void add() => needsPlaces ? showPlaceSheet(context) : showAddTripSheet(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: EdgeInsets.fromLTRB(20, 12, 20, empty ? 0 : 96),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('TOMORROW', style: AppText.eyebrow()),
                      const SizedBox(height: 4),
                      Text(fmtDayHeader(tomorrow), style: AppText.heading(28)),
                      const SizedBox(height: 4),
                      Text.rich(
                        TextSpan(
                          style: AppText.body(color: AppColors.muted),
                          children: [
                            TextSpan(
                              text: trips.isEmpty
                                  ? 'No trips yet'
                                  : '${trips.length} trip${trips.length > 1 ? 's' : ''}',
                            ),
                            if (first != null) ...[
                              const TextSpan(text: ' · first leave '),
                              TextSpan(
                                text: '${fmtTime(first)}${first.isBefore(tomorrow) ? " today" : ""}',
                                style: AppText.body(color: AppColors.amber, w: FontWeight.w600),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Semantics(
                  container: true,
                  child: IconSquare(
                    icon: Icons.settings_outlined,
                    tooltip: 'Settings',
                    onTap: () => context.go('/settings'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                _shortcut(Icons.near_me_outlined, 'Nearby stops', () => showNearbyStops(context)),
                _shortcut(Icons.train_outlined, 'Local trains', () => showLocalTrains(context)),
                _shortcut(Icons.sensors, 'Live transit', () => openLiveTransit(context)),
                _shortcut(Icons.compare_arrows, 'Compare trips', () => openCompareTrips(context)),
              ],
            ),
            if (ref.watch(prefsProvider.select((p) => p.prefetchNearby)))
              NearbyOverview(open: () => showNearbyStops(context)),
            if (today.isNotEmpty) ...[
              const SizedBox(height: 14),
              ExpansionTile(
                initiallyExpanded: today.any((t) => t.arriveBy.isAfter(DateTime.now())),
                title: Text(
                  'Today · ${today.length} trip${today.length == 1 ? "" : "s"}',
                  style: AppText.body(w: FontWeight.w600),
                ),
                leading: const Icon(Icons.directions_transit, color: AppColors.bus),
                subtitle: const Text('Open a trip for service updates'),
                children: [
                  for (final t in today)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: TripCard(
                        trip: t,
                        from: places[t.fromPlaceId],
                        via: places[t.viaPlaceId],
                        to: places[t.toPlaceId],
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 4),
            if (tripsAsync.isLoading && trips.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 60),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (tripsAsync.hasError)
              Padding(
                padding: const EdgeInsets.only(top: 40),
                child: Text(
                  'Could not read saved trips. Reopen the app to try again.',
                  style: AppText.body(color: AppColors.amber),
                ),
              )
            else if (trips.isEmpty)
              _EmptyState(
                saved: places.length,
                hasToday: today.isNotEmpty,
                offerGuide: ref.watch(placesStreamProvider).hasValue && !ref.watch(guideSeen),
                openGuide: () => showTripGuide(context, ref),
              )
            else
              for (var i = 0; i < trips.length; i++)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: FadeSlideIn(
                    delay: i * 80,
                    child: TripCard(
                      trip: trips[i],
                      from: places[trips[i].fromPlaceId],
                      via: places[trips[i].viaPlaceId],
                      to: places[trips[i].toPlaceId],
                    ),
                  ),
                ),
          ],
        ),
      ),
      // Reserve the action's height on first launch. On short phones a
      // floating button otherwise covers the timetable warning and tour.
      bottomNavigationBar: empty
          ? Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: FilledButton.icon(onPressed: add, icon: const Icon(Icons.add), label: Text(action)),
            )
          : null,
      floatingActionButton: empty
          ? null
          : FloatingActionButton.extended(
              heroTag: 'add-trip',
              onPressed: add,
              icon: const Icon(Icons.add),
              label: Text(action),
            ),
    );
  }

  Widget _shortcut(IconData icon, String text, VoidCallback action) => OutlinedButton.icon(
    onPressed: action,
    style: OutlinedButton.styleFrom(
      foregroundColor: AppColors.text,
      backgroundColor: AppColors.card,
      side: const BorderSide(color: AppColors.line),
      padding: const EdgeInsets.symmetric(horizontal: 11),
      minimumSize: const Size(0, 48),
    ),
    icon: Icon(icon, size: 17, color: AppColors.amber),
    label: Text(text, style: AppText.body(size: 13, w: FontWeight.w600)),
  );
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.saved, required this.hasToday, required this.offerGuide, required this.openGuide});
  final bool offerGuide;
  final VoidCallback openGuide;
  final int saved;
  final bool hasToday;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 12),
    child: Column(
      children: [
        Icon(saved < 2 ? Icons.route_outlined : Icons.nightlight_outlined, size: 44, color: AppColors.amber),
        const SizedBox(height: 10),
        Text(
          switch (saved) {
            0 => 'When should I leave?',
            1 => 'Add a destination',
            _ => hasToday ? 'Plan for tomorrow' : 'Plan your first trip',
          },
          style: AppText.heading(21),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          switch (saved) {
            0 => 'Save two places and set an arrival time for today or tomorrow.',
            1 => 'Save one more place to plan a route between your pins.',
            _ => 'Choose two saved places and the time you need to arrive.',
          },
          textAlign: TextAlign.center,
          style: AppText.body(color: AppColors.muted),
        ),
        if (saved == 0 && offerGuide && !hasToday) ...[
          const SizedBox(height: 14),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 48),
              side: const BorderSide(color: AppColors.amber),
            ),
            icon: const Icon(Icons.route_outlined, size: 18),
            label: const Text('Try a sample trip', textAlign: TextAlign.center),
            onPressed: openGuide,
          ),
        ],
        const SizedBox(height: 18),
        AppCard(
          child: Row(
            children: [
              const Icon(Icons.schedule_outlined, color: AppColors.bus),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  'Leave times are estimates. Check for delays before travelling.',
                  style: AppText.body(size: 13, color: AppColors.muted),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class TripCard extends ConsumerWidget {
  const TripCard({super.key, required this.trip, this.from, this.via, this.to});
  final Trip trip;
  final Place? from, via, to;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final route = cachedRoute(trip);
    final leave = route == null ? null : trip.leaveAt ?? route.leaveAt.subtract(Duration(minutes: trip.bufferMinutes));
    final pause = route?.legs.where((leg) => leg.isBreak).firstOrNull;
    final travel = route?.legs.where((leg) => !leg.isBreak).toList();
    final arrival = route?.arriveAt ?? trip.arriveBy;
    final arrivalDay = !DateUtils.isSameDay(leave ?? trip.date, arrival) || !DateUtils.isSameDay(arrival, trip.date);
    return Dismissible(
      key: ValueKey('trip-${trip.id}'),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        decoration: BoxDecoration(color: const Color(0xFF3A1D1D), borderRadius: BorderRadius.circular(16)),
        child: const Icon(Icons.delete_outline, color: Color(0xFFFF8A80)),
      ),
      onDismissed: (_) => ref.read(planActionsProvider).deleteTrip(trip.id),
      child: AppCard(
        onTap: () => context.push('/route/${trip.id}'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Hero(
                  tag: 'leave-${trip.id}',
                  child: Material(
                    type: MaterialType.transparency,
                    child: Text(leave != null ? fmtTime(leave) : '--:--', style: AppText.leave()),
                  ),
                ),
                Text(
                  leave?.isBefore(trip.date) == true ? 'LEAVE ${fmtShortDay(leave!).toUpperCase()}' : 'LEAVE',
                  style: AppText.eyebrow(AppColors.amber.withValues(alpha: 0.8)),
                ),
                if (trip.bufferMinutes > 0 && leave != null)
                  Text(
                    'incl. ${trip.bufferMinutes} min buffer',
                    style: AppText.body(size: 11.5, color: AppColors.muted),
                  ),
                if (trip.status == TripStatus.notified) ...[
                  const SizedBox(width: 8),
                  const Tooltip(
                    message: 'Nightly plan refreshed',
                    child: Icon(Icons.update, size: 16, color: AppColors.muted),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Flexible(
                  flex: 3,
                  child: Text(
                    from?.name ?? '?',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.body(size: 17, w: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(flex: 1, child: _Arrow()),
                const SizedBox(width: 10),
                Flexible(
                  flex: 3,
                  child: Text(
                    to?.name ?? '?',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.body(size: 17, w: FontWeight.w600),
                  ),
                ),
              ],
            ),
            if (trip.viaPlaceId != null || pause != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(Icons.free_breakfast_outlined, size: 17, color: AppColors.amber),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      '${pause?.minutes ?? trip.breakMinutes} min break at ${via?.name ?? pause?.from ?? "saved stop"}',
                      style: AppText.body(size: 13, color: AppColors.amber, w: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ],
            if (route != null && travel != null) ...[
              const SizedBox(height: 14),
              ModeBar(legs: travel),
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 10,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Wrap(
                    spacing: 10,
                    children: [for (final m in modesOf(travel)) ModeDot(mode: m, label: modeLabel(m))],
                  ),
                  Text(
                    '${journeyDurationLabel(leave!, route.arriveAt)} · ${route.fareLabel}',
                    style: AppText.body(size: 13, w: FontWeight.w600),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                [
                  sourceLabel(trip.routeSource),
                  if (trip.routeFetchedAt != null)
                    'saved ${fmtShortDay(trip.routeFetchedAt!)} at ${fmtTime(trip.routeFetchedAt!)}',
                  if (trip.routeSource == 'example' || trip.routeSource == null) 'refresh before using',
                ].join(' · '),
                style: AppText.body(size: 12, color: trip.routeSource == 'gtfs' ? AppColors.muted : AppColors.amber),
              ),
            ] else ...[
              const SizedBox(height: 12),
              Text('Route unavailable · open to retry', style: AppText.body(size: 13, color: AppColors.muted)),
            ],
            const SizedBox(height: 12),
            const Divider(height: 1, color: AppColors.line),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      style: AppText.body(size: 13, color: AppColors.muted),
                      children: [
                        TextSpan(text: route == null ? 'arrive by ' : 'arrive '),
                        TextSpan(
                          text: '${arrivalDay ? "${fmtShortDay(arrival)} " : ""}${fmtTime(arrival)}',
                          style: AppText.body(size: 13, w: FontWeight.w600),
                        ),
                        if (route != null) TextSpan(text: '  ·  need to be there by ${fmtTime(trip.arriveBy)}'),
                      ],
                    ),
                  ),
                ),
                const Icon(Icons.chevron_right, color: AppColors.muted, size: 20),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Arrow extends StatelessWidget {
  const _Arrow();
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 10,
    child: Row(
      children: [
        Expanded(
          child: Container(
            height: 1,
            decoration: const BoxDecoration(gradient: LinearGradient(colors: [AppColors.line, AppColors.muted])),
          ),
        ),
        const Icon(Icons.play_arrow_rounded, size: 10, color: AppColors.muted),
      ],
    ),
  );
}
