/// The name to show next to a discussion thread or reply.
///
/// A thread row carries `profiles(full_name)` from the embedded read, but a
/// student may only read their own profile row (profiles_select_own), so a
/// classmate's name comes back empty and the author line was blank - and on a
/// reply the subtitle started with the separator, " · 12 Dec". Falls back to a
/// neutral label instead of nothing.
String authorLabel(String? name, String fallback) {
  final n = (name ?? '').trim();
  return n.isEmpty ? fallback : n;
}
