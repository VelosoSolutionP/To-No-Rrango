import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/format.dart';
import '../core/widgets.dart';
import 'kit.dart';

/// Hands a file from the server to whatever app the person chooses (WhatsApp, e-mail, Drive).
Future<void> shareFile(BuildContext context, Panel panel, String path, String name, String mime) =>
    attempt(context, () async => shareBytes(await panel.api.file(path), name, mime));

/// The same, for a file already in memory.
Future<void> shareBytes(Uint8List bytes, String name, String mime) => SharePlus.instance.share(
  ShareParams(
    files: [XFile.fromData(bytes, mimeType: mime)],
    fileNameOverrides: [name],
  ),
);

Future<void> openLink(String url) => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

Future<void> openWhatsApp(String phone, [String? message]) {
  var number = digits(phone);
  if (number.length <= 11) number = '55$number';
  return launchUrl(Uri.https('wa.me', '/$number', message == null ? null : {'text': message}), mode: LaunchMode.externalApplication);
}

Future<void> copy(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) toast(context, 'Copiado.');
}
