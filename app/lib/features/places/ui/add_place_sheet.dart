import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../app/theme.dart';
import '../../../core/geo/coordinates.dart';
import '../data/place.dart';
import 'emoji_picker.dart';
import 'map_picker_screen.dart';

Future<void> showPlaceSheet(BuildContext context, {Place? existing}) => showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => PlaceSheet(existing: existing),
);

class PlaceSheet extends ConsumerStatefulWidget {
  const PlaceSheet({super.key, this.existing});
  final Place? existing;
  @override
  ConsumerState<PlaceSheet> createState() => _PlaceSheetState();
}

class _PlaceSheetState extends ConsumerState<PlaceSheet> {
  late final name = TextEditingController(text: widget.existing?.name);
  late final address = TextEditingController(text: widget.existing?.address);
  late String emoji = widget.existing?.emoji ?? '📍';
  late double? lat = widget.existing?.lat, lng = widget.existing?.lng;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    name.dispose();
    address.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final picked = await openMapPicker(context, lat: lat, lng: lng);
    if (!mounted || picked == null) return;
    setState(() {
      final moved = lat != picked.lat || lng != picked.lng;
      if ((lat != null && moved) || address.text.trim().isEmpty) {
        address.text = picked.address ?? '';
      }
      lat = picked.lat;
      lng = picked.lng;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.existing != null;
    final hasLoc = validCoordinates(lat, lng);
    final moved = editing && (lat != widget.existing!.lat || lng != widget.existing!.lng);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 24 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(editing ? 'Edit place' : 'Add place', style: AppText.heading(22)),
            const SizedBox(height: 16),
            EmojiPicker(value: emoji, onChanged: (e) => setState(() => emoji = e)),
            const SizedBox(height: 14),
            TextField(
              key: const Key('place-name'),
              controller: name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Name, e.g. Office'),
            ),
            const SizedBox(height: 14),
            Text('LOCATION', style: AppText.eyebrow()),
            const SizedBox(height: 8),
            Material(
              color: AppColors.card2,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                key: const Key('pick-on-map'),
                borderRadius: BorderRadius.circular(14),
                onTap: _saving ? null : _pick,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: AppColors.amber.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(Icons.map_outlined, color: AppColors.amber),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              hasLoc ? 'Pin set' : 'Search or pick on map',
                              style: AppText.body(size: 15, w: FontWeight.w600),
                            ),
                            Text(
                              hasLoc
                                  ? '${lat!.toStringAsFixed(5)}, ${lng!.toStringAsFixed(5)}'
                                  : 'Search, drop a pin or use your location',
                              style: AppText.body(size: 12, color: AppColors.muted),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right, color: AppColors.muted),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('place-address'),
              controller: address,
              decoration: const InputDecoration(labelText: 'Address (optional)'),
            ),
            const SizedBox(height: 18),
            if (moved)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text('Refresh routes for this place after saving the new pin.', style: AppText.body(size: 13)),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(_error!, style: AppText.body(color: Theme.of(context).colorScheme.error)),
              ),
            FilledButton(
              key: const Key('save-place'),
              onPressed: _saving ? null : _save,
              child: Text(editing ? 'Save' : 'Add place'),
            ),
            if (editing) ...[
              const SizedBox(height: 8),
              Center(
                child: TextButton(
                  onPressed: _saving ? null : _delete,
                  child: const Text('Delete place (and its trips)', style: TextStyle(color: Color(0xFFFF8A80))),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete place?'),
        content: Text('This also deletes trips that start, stop or end at ${widget.existing!.name}.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _write(() => ref.read(planActionsProvider).deletePlace(widget.existing!.id));
  }

  void _save() {
    if (name.text.trim().isEmpty || !validCoordinates(lat, lng)) {
      setState(() => _error = 'Add a name and pick the location on the map.');
      return;
    }
    if (name.text.trim().length > 60) {
      setState(() => _error = 'Use a shorter name (up to 60 characters).');
      return;
    }
    _write(
      () => ref
          .read(planActionsProvider)
          .savePlace(
            Place(
              id: widget.existing?.id ?? 0,
              name: name.text.trim(),
              lat: lat!,
              lng: lng!,
              address: address.text.trim().isEmpty ? null : address.text.trim(),
              emoji: emoji,
            ),
          ),
    );
  }

  Future<void> _write(Future<void> Function() action) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await action();
      if (mounted && ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Couldn’t update this place. Close and try again.';
      });
    }
  }
}
