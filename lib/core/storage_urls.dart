import 'package:supabase_flutter/supabase_flutter.dart';

/// How long a lesson video's signed URL lives. Long on purpose: the player
/// renews it in the background, and a longer window means fewer renewals to get
/// right on a slow connection.
const int kLessonMediaUrlSeconds = 6 * 60 * 60;

/// Resolve a stored file reference to something openable: private storage
/// references (`storage://bucket/path`) become signed URLs, anything else
/// passes through unchanged.
///
/// [seconds] is the lifetime of that URL. The default stays short for one-off
/// opens (a document, an attachment); the video player asks for a longer one
/// and renews it while playing.
Future<String> resolveStorageUrl(String fileUrl, {int seconds = 300}) async {
  if (!fileUrl.startsWith('storage://')) return fileUrl;
  final rest = fileUrl.substring('storage://'.length);
  final slash = rest.indexOf('/');
  if (slash <= 0) return fileUrl;
  final bucket = rest.substring(0, slash);
  final path = rest.substring(slash + 1);
  return Supabase.instance.client.storage
      .from(bucket)
      .createSignedUrl(path, seconds);
}
