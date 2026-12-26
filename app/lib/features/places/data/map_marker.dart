import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/geo/coordinates.dart';

class MapNote {
  const MapNote(this.id, this.name, this.emoji, this.lat, this.lng);
  final String id, name, emoji;
  final double lat, lng;
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'emoji': emoji, 'lat': lat, 'lng': lng};
  static MapNote? parse(Object? data) {
    if (data is! Map<String, dynamic>) return null;
    final id = data['id'], name = data['name'], emoji = data['emoji'], lat = data['lat'], lng = data['lng'];
    if (id is! String ||
        id.isEmpty ||
        name is! String ||
        name.trim().isEmpty ||
        name.length > 60 ||
        emoji is! String ||
        emoji.isEmpty ||
        emoji.length > 48 ||
        lat is! num ||
        lng is! num ||
        !validCoordinates(lat.toDouble(), lng.toDouble())) {
      return null;
    }
    return MapNote(id, name, emoji, lat.toDouble(), lng.toDouble());
  }
}

/// These are local annotations. They never change the place list or trip plans.
final mapNotesProvider = AsyncNotifierProvider<MapNotes, List<MapNote>>(MapNotes.new);

class MapNotes extends AsyncNotifier<List<MapNote>> {
  static const key = 'map_notes_v1';
  @override
  Future<List<MapNote>> build() async {
    final json = (await SharedPreferences.getInstance()).getString(key);
    if (json == null) return const [];
    return (jsonDecode(json) as List).map(MapNote.parse).whereType<MapNote>().toList();
  }

  Future<void> save(MapNote note, {bool delete = false}) async {
    final current = await future;
    final updated = [
      for (final n in current)
        if (n.id != note.id) n,
      if (!delete) note,
    ];
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(key, jsonEncode(updated))) throw StateError('Storage unavailable');
    if (ref.mounted) state = AsyncData(updated);
  }
}
