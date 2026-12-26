import '../../features/route/data/route_result.dart';

/// Arrive-by routing. Example sources are injected explicitly by tests.
abstract class DirectionsSource {
  bool get isMock;

  Future<List<RouteResult>> transitRoutes({
    required double fromLat,
    required double fromLng,
    required double toLat,
    required double toLng,
    required DateTime arriveBy,
    String? fromName,
    String? toName,
  });
}
