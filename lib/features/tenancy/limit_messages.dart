import 'package:flutter/widgets.dart';

import '../../core/l10n.dart';
import 'data/tenancy_repo.dart';

/// The sentence to show when an action was refused.
///
/// The server enforces plan limits (part80), so the refusal arrives as a normal
/// database error. This turns it into something a person can act on instead of
/// a generic failure: which limit was hit and who can raise it.
String limitOrGeneric(BuildContext context, Object error) {
  final s = S.of(context);
  switch (TenancyRepository.limitKind(error)) {
    case 'students':
      return s.t('limit_students_msg');
    case 'staff':
      return s.t('limit_staff_msg');
    case 'storage':
      return s.t('limit_storage_msg');
  }
  return s.t('generic_error');
}
