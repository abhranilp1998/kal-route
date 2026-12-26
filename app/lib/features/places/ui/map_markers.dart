import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../data/map_marker.dart';
import 'emoji_picker.dart';

Future<void> editMarker(BuildContext context, LatLng point, {MapNote? note}) => showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  useSafeArea: true,
  isScrollControlled: true,
  builder: (_) => _MarkerEditor(point, note),
);

class PersonalMarkers extends ConsumerWidget {
  const PersonalMarkers({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notes = ref.watch(mapNotesProvider).value ?? const <MapNote>[];
    return MarkerLayer(
      markers: [
        for (final note in notes)
          Marker(
            point: LatLng(note.lat, note.lng),
            width: 48,
            height: 48,
            rotate: true,
            child: IconButton.filled(
              tooltip: 'Edit marker · ${note.name}',
              style: IconButton.styleFrom(
                backgroundColor: AppColors.card,
                side: const BorderSide(color: AppColors.amber, width: 2),
              ),
              onPressed: () => editMarker(context, LatLng(note.lat, note.lng), note: note),
              icon: FittedBox(child: Text(note.emoji, style: const TextStyle(fontSize: 23))),
            ),
          ),
      ],
    );
  }
}

class _MarkerEditor extends ConsumerStatefulWidget {
  const _MarkerEditor(this.point, this.note);
  final LatLng point;
  final MapNote? note;
  @override
  ConsumerState<_MarkerEditor> createState() => _MarkerEditorState();
}

class _MarkerEditorState extends ConsumerState<_MarkerEditor> {
  late String name = widget.note?.name ?? '';
  late String emoji = widget.note?.emoji ?? '📍';
  bool busy = false;
  String? error;

  Future<void> _save({bool delete = false}) async {
    if (busy) return;
    if (delete) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Remove this marker?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
          ],
        ),
      );
      if (!mounted || ok != true) return;
    }
    setState(() => busy = true);
    try {
      final point = widget.point;
      final note = MapNote(
        widget.note?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
        name.trim(),
        emoji,
        point.latitude,
        point.longitude,
      );
      await ref.read(mapNotesProvider.notifier).save(note, delete: delete);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'Could not update markers. Check available storage.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(18, 0, 18, 18 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.note == null ? 'Add marker' : 'Edit marker', style: AppText.heading(22)),
          const SizedBox(height: 6),
          Text('Saved on this device. Your route stays the same.', style: AppText.body(size: 13)),
          const SizedBox(height: 14),
          EmojiPicker(value: emoji, onChanged: (e) => setState(() => emoji = e)),
          const SizedBox(height: 16),
          TextFormField(
            initialValue: name,
            maxLength: 60,
            decoration: const InputDecoration(labelText: 'Marker name'),
            onChanged: (s) => setState(() => name = s),
          ),
          if (error != null) Text(error!, style: AppText.body(color: AppColors.amber)),
          FilledButton(
            onPressed: busy || name.trim().isEmpty || name.trim().length > 60 ? null : () => _save(),
            child: const Text('Save marker'),
          ),
          if (widget.note != null)
            TextButton(onPressed: busy ? null : () => _save(delete: true), child: const Text('Remove marker')),
        ],
      ),
    ),
  );
}
