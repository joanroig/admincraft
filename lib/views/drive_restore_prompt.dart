import 'package:admincraft/controllers/google_drive_sync_controller.dart';
import 'package:admincraft/models/model.dart';
import 'package:admincraft/services/config_transfer.dart';
import 'package:admincraft/utils/dialog_utils.dart';
import 'package:admincraft/utils/toast_utils.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// Brings a new device's servers back from Google Drive in one flow.
///
/// Drive access is requested by the Restore tap itself, before any other
/// dialog: on the web Google keeps that access only for the running page and
/// may only ask for it in direct response to a tap. Pass [ask] false when the
/// caller's own button already was the request to restore.
Future<void> showDriveRestorePrompt(
  BuildContext context, {
  bool ask = true,
}) async {
  final drive = context.read<GoogleDriveSyncController>();
  final model = context.read<Model>();

  final restore = !ask || await _askToRestore(context, drive.email);
  if (!restore) {
    await drive.dismissRestoreOffer(remember: true);
    return;
  }

  try {
    final copy = await drive.findDriveCopy();
    if (copy == null) {
      await drive.dismissRestoreOffer();
      ToastUtils.showInfo(
        'Nothing to restore yet',
        'This Google Drive has no Admincraft servers. Add your server here, '
            'then turn on sync in Data & Sync to share it with other devices.',
      );
      return;
    }
  } catch (_) {
    await drive.dismissRestoreOffer();
    ToastUtils.showToastError(
      drive.error ?? 'Google Drive could not be reached. Try again.',
    );
    return;
  }

  String? problem;
  while (true) {
    if (!context.mounted) return;
    final passphrase = await DialogUtils.promptForPassphrase(
      context,
      title: 'Enter your sync passphrase',
      message:
          problem ??
          'Use the passphrase chosen on the device that first turned on sync.',
      confirm: false,
    );
    if (passphrase == null) {
      await drive.dismissRestoreOffer();
      return;
    }
    try {
      await drive.enableWithDownload(model, passphrase);
      final count = model.servers.length;
      ToastUtils.showToastSuccess(
        'Restored $count server${count == 1 ? '' : 's'} from Google Drive. '
        'Sync is on.',
      );
      return;
    } on ConfigTransferException catch (error) {
      problem = '${error.message} Try again.';
    } catch (_) {
      await drive.dismissRestoreOffer();
      ToastUtils.showToastError(
        drive.error ?? 'Restoring from Google Drive failed. Try again.',
      );
      return;
    }
  }
}

Future<bool> _askToRestore(BuildContext context, String? account) async {
  final answer = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      icon: const Icon(Icons.cloud_download_outlined),
      title: const Text('Restore your servers?'),
      content: Text(
        '${account == null ? 'You are signed in to Google.' : 'Signed in as $account.'} '
        'Admincraft can restore the encrypted server profiles saved in your '
        'Google Drive and keep this device in sync with them.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Not now'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Restore'),
        ),
      ],
    ),
  );
  return answer == true;
}
