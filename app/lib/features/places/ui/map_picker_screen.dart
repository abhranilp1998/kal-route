import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/providers.dart';
import '../../../app/theme.dart';
import '../../../core/geo/coordinates.dart';
import '../../../core/geo/geocoding_service.dart';
import '../../../core/geo/location_service.dart';
import 'map_markers.dart';

/// Result of the map picker.
class PickedLocation {
  const PickedLocation(this.lat, this.lng, {this.address, this.fullAddress});
  final double lat, lng;
  final String? address, fullAddress;
}

/// Kolkata (Esplanade) – the default view when there's no better start point.
const kolkataCenter = LatLng(22.5646, 88.3510);

Future<PickedLocation?> openMapPicker(BuildContext context, {double? lat, double? lng}) =>
    Navigator.of(context, rootNavigator: true).push<PickedLocation>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => MapPickerScreen(initial: validCoordinates(lat, lng) ? LatLng(lat!, lng!) : null),
      ),
    );

/// Full-screen place picker on OpenStreetMap:
/// * pan the map or tap anywhere to drop the pin (pin stays in the centre),
/// * search an address or landmark on submit,
/// * jump to the current GPS / browser location,
/// * the pin is reverse-geocoded to fill the address.
class MapPickerScreen extends ConsumerStatefulWidget {
  const MapPickerScreen({super.key, this.initial});
  final LatLng? initial;

  @override
  ConsumerState<MapPickerScreen> createState() => _MapPickerScreenState();
}

class _MapPickerScreenState extends ConsumerState<MapPickerScreen> {
  final _map = MapController();
  final _search = TextEditingController();
  late LatLng _center = widget.initial ?? kolkataCenter;
  GeoResult? _address;
  bool _resolving = false;
  String? _addressError;
  List<GeoResult>? _results;
  bool _searching = false;
  bool _locating = false;
  Timer? _debounce;
  int _reverseReq = 0, _searchReq = 0;
  bool _tileErrorShown = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _map.dispose();
    _search.dispose();
    super.dispose();
  }

  void _onMoved(MapCamera camera, bool hasGesture) {
    if (camera.center == _center) return;
    // Invalidate the old reply now, before the new debounce timer fires.
    _reverseReq++;
    _center = camera.center;
    _debounce?.cancel();
    setState(() {
      _clearResults();
      _address = null;
      _resolving = true;
      _addressError = null;
    });
    // Wait until the user stops panning before resolving the pin.
    _debounce = Timer(const Duration(milliseconds: 900), _reverseGeocode);
  }

  Future<void> _reverseGeocode() async {
    final req = _reverseReq;
    try {
      final r = await ref.read(geocoderProvider).reverse(_center.latitude, _center.longitude);
      if (!mounted || req != _reverseReq) return;
      setState(() {
        _address = r;
        _resolving = false;
        _addressError = r == null ? 'No nearby match · you can still use the pin' : null;
      });
    } catch (_) {
      if (!mounted || req != _reverseReq) return;
      setState(() {
        _resolving = false;
        _address = null;
        _addressError = 'Address lookup failed · you can still use the pin';
      });
    }
  }

  void _clearResults() {
    _searchReq++;
    _searching = false;
    _results = null;
  }

  void _message(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _runSearch() async {
    final q = _search.text.trim();
    if (_searching) return;
    if (q.length < 3) {
      _message('Type at least 3 characters to search.');
      return;
    }
    FocusScope.of(context).unfocus();
    final req = ++_searchReq;
    setState(() => _searching = true);
    try {
      final pair = q.split(',');
      final latitude = double.tryParse(pair.first);
      final longitude = pair.length == 2 ? double.tryParse(pair.last) : null;
      final r = validCoordinates(latitude, longitude)
          ? [GeoResult(lat: latitude!, lng: longitude!, shortName: q, displayName: q)]
          : await ref.read(geocoderProvider).search(q);
      if (!mounted || req != _searchReq) return;
      setState(() => _results = r);
    } catch (_) {
      if (!mounted || req != _searchReq) return;
      _message('Search unavailable. Try again or tap the map.');
    } finally {
      if (mounted && req == _searchReq) setState(() => _searching = false);
    }
  }

  void _goTo(LatLng p, {double zoom = 17}) {
    FocusScope.of(context).unfocus();
    _map.move(p, zoom);
  }

  void _select(GeoResult result) {
    _goTo(LatLng(result.lat, result.lng));
    // A selected search result is already labelled. Reverse lookup could
    // replace it with another building across the road.
    _debounce?.cancel();
    _reverseReq++;
    setState(() {
      _clearResults();
      _address = result;
      _addressError = null;
      _resolving = false;
    });
  }

  Future<void> _myLocation() async {
    final req = _reverseReq;
    setState(() => _locating = true);
    try {
      final loc = await ref.read(locationServiceProvider).current();
      if (!mounted || req != _reverseReq) return;
      _goTo(LatLng(loc.lat, loc.lng));
    } catch (e) {
      if (mounted && req == _reverseReq) _message(e is LocationUnavailable ? e.message : 'Location unavailable.');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _showCredits() {
    final local = ref.read(geocoderProvider) is KolkataGeocoder;
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(title: Text('Map & place data', style: AppText.heading(20))),
            _credit('© OpenStreetMap contributors · ODbL 1.0', 'https://www.openstreetmap.org/copyright'),
            if (local) ...[
              _credit(
                'Calcutta Transport · Kolkata place index',
                'https://github.com/arkodeepg/calcutta-transport/blob/main/CREDITS.md',
              ),
              _credit('GeoNames', 'https://www.geonames.org/'),
              _credit('GeoNames licence · CC BY 4.0', 'https://creativecommons.org/licenses/by/4.0/'),
              _credit('Wikidata · CC0', 'https://www.wikidata.org/'),
            ] else
              _credit('Search by Nominatim', 'https://nominatim.org/'),
            _credit('Report a map issue', 'https://www.openstreetmap.org/fixthemap'),
          ],
        ),
      ),
    );
  }

  Widget _credit(String label, String url) => ListTile(
    title: Text(label),
    trailing: const Icon(Icons.open_in_new, size: 18),
    onTap: () async {
      try {
        if (await launchUrl(Uri.parse(url))) return;
      } catch (_) {
        /* Show the link if no browser is available. */
      }
      if (mounted) _message(url);
    },
  );

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.paddingOf(context);
    final top = safe.top;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final height = MediaQuery.sizeOf(context).height - top - safe.bottom - keyboard;
    final compact = height < 500 || MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final local = ref.read(geocoderProvider) is KolkataGeocoder;
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: FlutterMap(
              key: const Key('map'),
              mapController: _map,
              options: MapOptions(
                initialCenter: _center,
                initialZoom: widget.initial != null ? 16.5 : 13,
                minZoom: 4,
                maxZoom: 19,
                backgroundColor: AppColors.bg,
                onPositionChanged: _onMoved,
                onTap: (_, point) => _goTo(point, zoom: _map.camera.zoom),
                onLongPress: (_, point) => editMarker(context, point),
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
                    if (!mounted || _tileErrorShown) return;
                    _tileErrorShown = true;
                    _message('Some map tiles couldn’t load. Check your connection.');
                  },
                ),
                const PersonalMarkers(),
              ],
            ),
          ),
          // Centre pin (the map moves underneath it).
          const IgnorePointer(
            child: Center(
              child: Padding(
                padding: EdgeInsets.only(bottom: 44),
                child: Icon(
                  Icons.location_on,
                  size: 48,
                  color: AppColors.amber,
                  shadows: [Shadow(color: Colors.black54, blurRadius: 8, offset: Offset(0, 2))],
                ),
              ),
            ),
          ),
          // Search bar + results.
          Positioned(
            left: 16 + safe.left,
            right: 16 + safe.right,
            top: top + 12,
            child: Column(
              children: [
                Row(
                  children: [
                    Material(
                      color: AppColors.card,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => Navigator.of(context).pop(),
                        child: const SizedBox(width: 48, height: 48, child: Icon(Icons.close, color: AppColors.text)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        key: const Key('map-search'),
                        controller: _search,
                        textInputAction: TextInputAction.search,
                        onChanged: (_) => setState(_clearResults),
                        onSubmitted: (_) => _runSearch(),
                        style: AppText.body(size: 15),
                        decoration: InputDecoration(
                          hintText: local ? 'Kolkata or lat, lon' : 'Address or lat, lon',
                          hintStyle: AppText.body(size: 15, color: AppColors.muted),
                          fillColor: AppColors.card,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                          prefixIcon: const Icon(Icons.search, color: AppColors.muted),
                          suffixIcon: _searching
                              ? const Padding(
                                  padding: EdgeInsets.all(14),
                                  child: SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  ),
                                )
                              : _results != null
                              ? IconButton(
                                  icon: const Icon(Icons.close),
                                  tooltip: 'Close results',
                                  onPressed: () => setState(_clearResults),
                                )
                              : IconButton(
                                  key: const Key('map-search-go'),
                                  icon: const Icon(Icons.arrow_forward, color: AppColors.amber),
                                  onPressed: _runSearch,
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
                if (_results != null) ...[
                  const SizedBox(height: 8),
                  // A Material (not a coloured Container) so the ListTile ink
                  // splashes paint on it instead of being hidden underneath.
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: (height - 130).clamp(0, 300)),
                    child: Material(
                      color: AppColors.card,
                      borderRadius: BorderRadius.circular(14),
                      clipBehavior: Clip.antiAlias,
                      child: _results!.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.all(16),
                              child: Text(
                                'No match · try a nearby landmark',
                                style: AppText.body(color: AppColors.muted),
                              ),
                            )
                          : ListView.separated(
                              shrinkWrap: true,
                              padding: EdgeInsets.zero,
                              itemCount: _results!.length,
                              separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.line),
                              itemBuilder: (_, i) {
                                final r = _results![i];
                                return ListTile(
                                  key: Key('search-result-$i'),
                                  leading: const Icon(Icons.place_outlined, color: AppColors.amber),
                                  title: Text(
                                    r.shortName,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppText.body(size: 14, w: FontWeight.w600),
                                  ),
                                  subtitle: Text(
                                    r.displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppText.body(size: 12, color: AppColors.muted),
                                  ),
                                  onTap: () => _select(r),
                                );
                              },
                            ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          // Keep the licence visible even when search results or the keyboard
          // are open. Tap for the full source list and licence links.
          Positioned(
            left: safe.left,
            right: safe.right,
            bottom: safe.bottom,
            child: Center(
              child: Material(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(8),
                child: InkWell(
                  onTap: _showCredits,
                  child: SizedBox(
                    height: 32,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        local
                            ? '  © OpenStreetMap contributors · GeoNames · Info  '
                            : '  © OpenStreetMap contributors · Nominatim · Info  ',
                        style: AppText.body(size: 12),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          // Selected location card.
          if (_results == null && keyboard == 0)
            Positioned(
              left: 16 + safe.left,
              right: 16 + safe.right,
              bottom: 36 + safe.bottom,
              child: Container(
                padding: EdgeInsets.all(compact ? 8 : 16),
                decoration: BoxDecoration(
                  color: const Color(0xFF181B1E),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.line),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!compact) ...[Text('PIN LOCATION', style: AppText.eyebrow()), const SizedBox(height: 6)],
                    Text(
                      key: const Key('picked-address'),
                      _resolving && _address == null
                          ? 'Looking up address…'
                          : _address?.shortName ?? _addressError ?? 'Move the map to place the pin',
                      style: AppText.body(size: 16, w: FontWeight.w600),
                      maxLines: compact ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (!compact) ...[
                      const SizedBox(height: 2),
                      Text(
                        '${_center.latitude.toStringAsFixed(5)}, ${_center.longitude.toStringAsFixed(5)}'
                        '${_resolving ? ' · updating…' : ''}',
                        style: AppText.body(size: 12, color: AppColors.muted),
                      ),
                      const SizedBox(height: 12),
                    ] else
                      const SizedBox(height: 6),
                    Row(
                      children: [
                        IconButton(
                          key: const Key('my-location'),
                          tooltip: 'My location',
                          color: AppColors.text,
                          onPressed: _locating ? null : _myLocation,
                          icon: _locating
                              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.my_location),
                        ),
                        IconButton(
                          tooltip: 'Add marker at pin',
                          onPressed: () => editMarker(context, _center),
                          icon: const Icon(Icons.add, color: AppColors.amber),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton(
                            key: const Key('use-location'),
                            onPressed: () => Navigator.of(context).pop(
                              PickedLocation(
                                _center.latitude,
                                _center.longitude,
                                address: _resolving ? null : _address?.shortName,
                                fullAddress: _resolving ? null : _address?.displayName,
                              ),
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(compact ? 'Use pin' : 'Use this location'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
