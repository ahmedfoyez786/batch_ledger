import 'package:material_ui/material_ui.dart';

import '../services/app_update_service.dart';

Future<void> checkAndShowAppUpdate(
  BuildContext context, {
  bool showUpToDate = false,
}) async {
  final service = AppUpdateService();
  AppUpdateInfo? update;
  try {
    update = await service.checkForUpdate();
  } catch (error) {
    if (showUpToDate && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not check for updates: $error')),
      );
    }
    return;
  }
  if (!context.mounted) return;
  if (update == null || !update.isUpdateAvailable) {
    if (showUpToDate) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('BatchLedger is up to date.')),
      );
    }
    return;
  }

  final shouldUpdate = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Update available'),
      content: Text(
        'BatchLedger v${update!.latestVersion} is available. '
        'You are using v${update.currentVersion}.\n\n'
        'Tap Update now to download it inside the app. Android will ask '
        'you to confirm the installation.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Later'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Update now'),
        ),
      ],
    ),
  );
  if (shouldUpdate != true || !context.mounted) return;
  await _downloadAndInstall(context, service, update);
}

Future<void> _downloadAndInstall(
  BuildContext context,
  AppUpdateService service,
  AppUpdateInfo update,
) async {
  if (!await service.canInstallPackages()) {
    if (!context.mounted) return;
    final openSettings = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Allow BatchLedger to install updates'),
        content: const Text(
          'Android needs your permission before BatchLedger can install '
          'its own update. Allow “Install unknown apps” for BatchLedger, '
          'then return here and tap Update now again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Open settings'),
          ),
        ],
      ),
    );
    if (openSettings == true) await service.openInstallSettings();
    return;
  }
  if (!context.mounted) return;

  final progress = ValueNotifier<double>(0);
  var dialogOpen = true;
  final dialogFuture = showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => AlertDialog(
      title: Text('Downloading v${update.latestVersion}'),
      content: ValueListenableBuilder<double>(
        valueListenable: progress,
        builder: (_, value, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LinearProgressIndicator(value: value > 0 ? value : null),
            const SizedBox(height: 12),
            Text('${(value * 100).clamp(0, 100).toStringAsFixed(0)}%'),
          ],
        ),
      ),
    ),
  ).whenComplete(() => dialogOpen = false);

  try {
    final apk = await service.downloadUpdate(
      update,
      onProgress: (value) => progress.value = value,
    );
    if (context.mounted && dialogOpen) Navigator.of(context).pop();
    await dialogFuture;
    await service.installUpdate(apk);
  } catch (error) {
    if (context.mounted && dialogOpen) Navigator.of(context).pop();
    await dialogFuture;
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Update failed: $error')));
    }
  } finally {
    progress.dispose();
  }
}
