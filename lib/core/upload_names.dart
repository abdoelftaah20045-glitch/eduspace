/// The next free name for a file being uploaded over one that is already there.
///
/// Storage turns an upload to an existing path into an update, which needs a
/// rule the submissions bucket does not have yet - only an insert rule. Rather
/// than fail the student's re-upload, the app stores the same answer under the
/// next name: 'essay.pdf' becomes 'essay-2.pdf', and a name that already ends in
/// a number goes up by one, so a third attempt does not collide with the second.
///
/// Kept as a plain function so the naming is tested on its own: 'my.file.name.pdf'
/// must keep both dots, a file with no extension must still get a suffix, and a
/// folder-less name must not lose a leading dot.
String nextUploadName(String fileName) {
  final dot = fileName.lastIndexOf('.');
  final hasExt = dot > 0 && dot < fileName.length - 1;
  final stem = hasExt ? fileName.substring(0, dot) : fileName;
  final ext = hasExt ? fileName.substring(dot) : '';
  final m = RegExp(r'^(.*)-(\d+)$').firstMatch(stem);
  if (m != null) {
    final n = int.tryParse(m.group(2) ?? '') ?? 1;
    return '${m.group(1)}-${n + 1}$ext';
  }
  return '$stem-2$ext';
}
