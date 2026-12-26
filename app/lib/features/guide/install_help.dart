import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme.dart';
import 'install_stub.dart' if (dart.library.js_interop) 'install_web.dart';

Future<void> showInstallHelp(BuildContext context) async {
  if (kIsWeb && openWebChoices()) return;
  await showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Using less storage?', style: AppText.heading(23)),
            const SizedBox(height: 12),
            const Text(
              'Open Kal Route in Chrome to plan without another APK download. You can also choose Install web app.',
            ),
            const SizedBox(height: 12),
            const Text(
              'If Chrome offers only a shortcut, cancel and continue in the browser. Check Android Settings → Apps for the installed web app.',
            ),
            const SizedBox(height: 12),
            const Text(
              'Saved places and trips stay in each app separately. Only the Android app offers nightly notifications.',
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () async {
                final url = Uri.parse('https://abhranilp1998.github.io/kal-route/?install=1');
                try {
                  if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
                } catch (_) {
                  // Keep a selectable address for devices without a browser.
                }
                if (context.mounted) {
                  await showDialog<void>(
                    context: context,
                    builder: (_) => AlertDialog(
                      title: const Text('Open this link in Chrome'),
                      content: SelectableText(url.toString()),
                    ),
                  );
                }
              },
              child: const Text('Open web options'),
            ),
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
          ],
        ),
      ),
    ),
  );
}
