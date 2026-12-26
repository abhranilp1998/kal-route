import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';

const _presets = {
  '🏠': 'Home',
  '🎓': 'College',
  '🏢': 'Office',
  '🏋️': 'Gym',
  '👵': 'Family',
  '☕': 'Café',
  '🛒': 'Shopping',
  '🏥': 'Hospital',
  '📍': 'Pin',
};

/// Count grapheme clusters so flags, skin tones and family sequences stay intact.
bool isSingleEmoji(String value) {
  if (value.isEmpty || value.length > 48 || value.characters.length != 1) return false;
  final first = value.runes.first;
  if (first >= 0x1F1E6 && first <= 0x1F1FF) return value.runes.length == 2;
  if (value.endsWith('\u20E3')) return '0123456789#*'.contains(value[0]);
  return (first >= 0x1F000 && first <= 0x1FAFF) ||
      (first >= 0x2600 && first <= 0x27BF) ||
      (first >= 0x2300 && first <= 0x23FF) ||
      (first >= 0x2194 && first <= 0x21AA) ||
      (first >= 0x2B00 && first <= 0x2BFF) ||
      '©®‼⁉™ℹⓂ▪▫▶◀◻◼◽◾〰〽㊗㊙'.contains(String.fromCharCode(first));
}

class EmojiPicker extends StatelessWidget {
  const EmojiPicker({super.key, required this.value, required this.onChanged});
  final String value;
  final ValueChanged<String> onChanged;

  Future<void> _custom(BuildContext context) async {
    final chosen = await showDialog<String>(context: context, builder: (_) => const _CustomEmoji());
    if (chosen != null && context.mounted) onChanged(chosen);
  }

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final emoji in {..._presets.keys, value})
        Semantics(
          button: true,
          selected: value == emoji,
          label: _presets[emoji] ?? 'Custom emoji $emoji',
          child: InkWell(
            onTap: () => onChanged(emoji),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              width: 48,
              height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: value == emoji ? AppColors.amber.withValues(alpha: .14) : AppColors.card2,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: value == emoji ? AppColors.amber : Colors.transparent, width: 1.5),
              ),
              child: ExcludeSemantics(
                child: FittedBox(child: Text(emoji, style: const TextStyle(fontSize: 20))),
              ),
            ),
          ),
        ),
      IconButton.outlined(
        style: IconButton.styleFrom(minimumSize: const Size.square(48), foregroundColor: AppColors.amber),
        tooltip: 'Add custom emoji',
        onPressed: () => _custom(context),
        icon: const Icon(Icons.add),
      ),
    ],
  );
}

class _CustomEmoji extends StatefulWidget {
  const _CustomEmoji();
  @override
  State<_CustomEmoji> createState() => _CustomEmojiState();
}

class _CustomEmojiState extends State<_CustomEmoji> {
  String value = '';
  @override
  Widget build(BuildContext context) {
    final valid = isSingleEmoji(value);
    return AlertDialog(
      scrollable: true,
      title: const Text('Custom emoji'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Choose one below or enter an emoji from your keyboard.'),
          const SizedBox(height: 12),
          Wrap(
            children: [
              for (final emoji in ['🚌', '🚇', '🚦', '🌳', '🛕', '🧋', '🚲', '❤️'])
                TextButton(
                  onPressed: () => Navigator.pop(context, emoji),
                  child: Text(emoji, style: const TextStyle(fontSize: 22)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('custom-emoji'),
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (s) => setState(() => value = s.trim()),
            onSubmitted: (_) {
              if (valid) Navigator.pop(context, value);
            },
            decoration: InputDecoration(
              labelText: 'Enter one emoji',
              errorText: value.isNotEmpty && !valid ? 'Choose one emoji.' : null,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(onPressed: valid ? () => Navigator.pop(context, value) : null, child: const Text('Use emoji')),
      ],
    );
  }
}
