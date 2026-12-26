import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../../core/api/gtfs_realtime.dart';
import '../../places/ui/map_markers.dart';
import '../data/journey_path.dart';

/// Stop-to-stop guide, with a separate position for a matched vehicle. Never
/// manufacture a vehicle position from the clock or the rider's location.
class JourneyMap extends StatefulWidget {
  const JourneyMap({super.key, required this.progress, this.vehicle, required this.onSelect});
  final JourneyProgress progress;
  final GtfsRealtimeStatus? vehicle;
  final ValueChanged<int> onSelect;
  @override
  State<JourneyMap> createState() => _JourneyMapState();
}

class _JourneyMapState extends State<JourneyMap> {
  final _controller = MapController();
  bool _adding = false, _follow = false, _ready = false;
  int _lastStop = 0;
  DateTime? _lastFix;
  late final _points = [for (final s in widget.progress.stops) LatLng(s.point.lat, s.point.lng)];
  CameraFit get _fit => CameraFit.bounds(
    bounds: LatLngBounds.fromPoints(_points),
    padding: const EdgeInsets.fromLTRB(26, 32, 64, 36),
    maxZoom: 16,
  );

  @override
  void didUpdateWidget(JourneyMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    final p = widget.progress;
    final fix = p.fix;
    final changedStop = p.current != _lastStop;
    _lastStop = p.current;
    if (fix == null) {
      _lastFix = null;
      _follow = false;
      // Manual progress and arrival have no phone fix. Show the selected
      // stop and the next leg instead of leaving the map at the last GPS fix.
      if (changedStop && !_adding) {
        final index = p.current;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_ready || _adding || p.current != index || p.fix != null) return;
          final at = _points[index], next = _points[p.target];
          if (at == next) {
            _controller.move(at, 16);
          } else {
            _controller.fitCamera(
              CameraFit.bounds(
                bounds: LatLngBounds(at, next),
                padding: const EdgeInsets.fromLTRB(26, 32, 64, 36),
                maxZoom: 16,
              ),
            );
          }
        });
      }
      return;
    }
    if (_lastFix == fix.at) return;
    if (_lastFix == null) _follow = true;
    _lastFix = fix.at;
    if (!_follow || _adding || fix.accuracy > 100) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _ready && _follow && widget.progress.fix == fix) {
        _controller.move(LatLng(fix.lat, fix.lng), _controller.camera.zoom.clamp(14.0, 18.0));
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _add(LatLng point) {
    setState(() {
      _adding = false;
      _follow = false;
    });
    editMarker(context, point);
  }

  @override
  Widget build(BuildContext context) {
    final progress = widget.progress;
    final fix = progress.fix;
    final vehicle = widget.vehicle;
    final target = progress.target;
    return Stack(
      children: [
        Positioned.fill(
          child: FlutterMap(
            mapController: _controller,
            options: MapOptions(
              initialCameraFit: _fit,
              backgroundColor: AppColors.bg,
              minZoom: 3,
              maxZoom: 19,
              onMapReady: () => _ready = true,
              onPositionChanged: (_, gesture) {
                if (gesture) _follow = false;
              },
              onLongPress: (_, p) => _add(p),
              onTap: (_, p) {
                if (_adding) _add(p);
              },
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.abhranil.commute_planner',
                panBuffer: 0,
                maxNativeZoom: 19,
                tileBuilder: darkModeTileBuilder,
                evictErrorTileStrategy: EvictErrorTileStrategy.dispose,
                errorTileCallback: (_, _, _) {
                  /* Stop markers and the list remain usable offline. */
                },
              ),
              PolylineLayer(
                polylines: [
                  for (var i = 1; i < _points.length; i++)
                    Polyline(
                      points: [_points[i - 1], _points[i]],
                      pattern: progress.stops[i].mode == 'WALK'
                          ? const StrokePattern.dotted()
                          : const StrokePattern.solid(),
                      color: i <= progress.current ? AppColors.muted : AppColors.forMode(progress.stops[i].mode),
                      strokeWidth: i == target ? 6 : 4,
                      borderStrokeWidth: 1,
                      borderColor: AppColors.bg,
                    ),
                ],
              ),
              MarkerLayer(
                markers: [
                  for (final i in [...List.generate(_points.length, (i) => i).where((i) => i != target), target])
                    Marker(
                      point: _points[i],
                      width: 30,
                      height: 30,
                      rotate: true,
                      child: GestureDetector(
                        onTap: () => _adding ? _add(_points[i]) : widget.onSelect(i),
                        child: Tooltip(
                          message: progress.stops[i].name,
                          child: Center(
                            child: Container(
                              height: i == target ? 21 : 12,
                              width: i == target ? 21 : 12,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: i == target ? AppColors.amber : AppColors.text,
                                border: Border.all(color: AppColors.bg, width: 2),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (vehicle?.lat != null && vehicle?.lng != null)
                    Marker(
                      point: LatLng(vehicle!.lat!, vehicle.lng!),
                      width: 32,
                      height: 32,
                      child: const Tooltip(
                        message: 'Reported vehicle',
                        child: CircleAvatar(
                          backgroundColor: AppColors.bus,
                          child: Icon(Icons.directions_transit, color: AppColors.bg, size: 20),
                        ),
                      ),
                    ),
                  if (fix != null && fix.accuracy <= 100)
                    Marker(
                      point: LatLng(fix.lat, fix.lng),
                      width: 26,
                      height: 26,
                      child: Tooltip(
                        message: 'You · ±${fix.accuracy.round()} m',
                        child: Container(
                          decoration: BoxDecoration(
                            color: AppColors.metro,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 3),
                            boxShadow: const [BoxShadow(color: Colors.blue, blurRadius: 12)],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const PersonalMarkers(),
            ],
          ),
        ),
        Positioned(
          top: 5,
          right: 6,
          child: Column(
            children: [
              _button(_adding ? 'Cancel marker' : 'Add marker', _adding ? Icons.close : Icons.add, () {
                setState(() => _adding = !_adding);
              }),
              _button('Show whole route', Icons.route_outlined, () {
                _follow = false;
                if (_ready) _controller.fitCamera(_fit);
              }),
              if (fix != null && fix.accuracy <= 100)
                _button('Follow me', Icons.my_location, () {
                  _follow = true;
                  if (_ready) _controller.move(LatLng(fix.lat, fix.lng), 16);
                }),
            ],
          ),
        ),
        if (_adding)
          Positioned(
            left: 8,
            top: 8,
            right: 66,
            child: Material(
              borderRadius: BorderRadius.circular(10),
              color: AppColors.amber,
              child: const Padding(
                padding: EdgeInsets.all(10),
                child: Text(
                  'Tap the map to place your marker',
                  style: TextStyle(color: AppColors.onAmber, fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ),
        const Positioned(
          left: 0,
          bottom: 0,
          child: IgnorePointer(
            child: ColoredBox(
              color: Colors.black87,
              child: Padding(
                padding: EdgeInsets.all(4),
                child: Text('© OpenStreetMap contributors', style: TextStyle(fontSize: 11, color: Colors.white)),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _button(String hint, IconData icon, VoidCallback tap) => IconButton.filled(
    tooltip: hint,
    style: IconButton.styleFrom(
      backgroundColor: AppColors.card,
      foregroundColor: AppColors.text,
      minimumSize: const Size.square(46),
    ),
    onPressed: tap,
    icon: Icon(icon, size: 22),
  );
}
