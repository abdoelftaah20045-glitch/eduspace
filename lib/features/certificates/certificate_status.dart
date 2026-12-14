/// The word shown on the public verification page.
///
/// verify_certificate returns a status string. The page used to show
/// "cancelled" for anything that was neither valid nor missing, so a revoked
/// or expired certificate read as cancelled. Any status with its own
/// status_<name> word now shows that word, and anything unexpected still falls
/// back to the cancelled wording rather than printing a raw key.
String verifyStatusKey(
  String? status, {
  required bool found,
  required bool valid,
  required bool Function(String key) hasKey,
}) {
  if (!found) return 'cert_not_found';
  if (valid) return 'cert_valid';
  final s = (status ?? '').trim();
  if (s.isEmpty) return 'status_cancelled';
  final key = 'status_$s';
  return hasKey(key) ? key : 'status_cancelled';
}
