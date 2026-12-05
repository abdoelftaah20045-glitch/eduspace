import 'package:flutter/material.dart';

import 'l10n.dart';

/// Supabase Free allows 50 MB per file (and 1 GB in total). Anything bigger is
/// stopped before the upload starts, with a message that points to a link.
class UploadLimit {
  UploadLimit._();

  static const int maxBytes = 50 * 1024 * 1024;

  static void warn(BuildContext context) {
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(S.of(context).t('upload_too_big'))));
  }
}
