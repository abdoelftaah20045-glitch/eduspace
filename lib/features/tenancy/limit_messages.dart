import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import '../../core/l10n.dart';
import 'data/tenancy_repo.dart';

/// True when the failure is the phone's connection, not the server's answer.
///
/// The app talks to Supabase over one HTTP client, and a phone with no signal
/// fails in a few recognisable ways. Telling them apart matters: "something
/// went wrong" makes a person try the same thing again and again, while "no
/// connection" tells them what to fix. The message text is checked as well as
/// the type, because the Supabase client wraps some of these.
bool isOfflineError(Object error) {
  if (error is SocketException) return true;
  if (error is http.ClientException) return true;
  if (error is TimeoutException) return true;
  final m = error.toString().toLowerCase();
  return m.contains('sockettxception') ||
      m.contains('failed host lookup') ||
      m.contains('connection refused') ||
      m.contains('network is unreachable') ||
      m.contains('connection closed') ||
      m.contains('connection reset') ||
      m.contains('broken pipe') ||
      m.contains('temporary failure in name resolution') ||
      m.contains('xmlhttprequest') ||
      m.contains('timeoutexception') ||
      m.contains('clientexception');
}

/// The sentence to show when an action was refused.
///
/// The server enforces plan limits (part80), so the refusal arrives as a normal
/// database error. This turns it into something a person can act on instead of
/// a generic failure: which limit was hit and who can raise it. A phone with no
/// connection gets its own sentence before any of that, because no limit was
/// reached and retrying the same tap cannot work.
String limitOrGeneric(BuildContext context, Object error) {
  final s = S.of(context);
  if (isOfflineError(error)) return s.t('no_internet');
  switch (TenancyRepository.limitKind(error)) {
    case 'students':
      return s.t('limit_students_msg');
    case 'staff':
      return s.t('limit_staff_msg');
    case 'storage':
      return s.t('limit_storage_msg');
  }
  // A feature whose SQL file has not been run yet answers with a missing table
  // or function. "Something went wrong" sends the person to try the same tap
  // again; naming it tells them to ask an admin to run the file.
  if (TenancyRepository.isMissingSchema(error)) {
    return s.t('feature_not_installed');
  }
  return s.t('generic_error');
}
