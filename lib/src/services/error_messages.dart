import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// PostgREST reports a missing function or table with these codes, which
/// means an SQL migration has not been run on this Supabase project.
bool isMissingDatabaseSetup(Object error) =>
    error is PostgrestException &&
    const {'PGRST202', 'PGRST205', '42P01'}.contains(error.code);

/// Message for a missing migration. Debug builds name the SQL file for the
/// developer; release builds never show setup instructions to users.
String setupMessage(String feature, String sqlFile) => kDebugMode
    ? '$feature is not set up. Run $sqlFile in Supabase.'
    : '$feature is temporarily unavailable. Please try again later.';

/// Readable text for any error. Messages raised by our SQL functions are
/// written for users; anything else gets [fallback] instead of a raw dump
/// such as `PostgrestException(message: ..., code: ...)`.
String friendlyErrorMessage(
  Object error, {
  String fallback =
      'Something went wrong. Check your connection and try again.',
}) {
  if (error is AuthException) {
    return 'Your session expired. Please log in again.';
  }
  if (isMissingDatabaseSetup(error)) {
    return setupMessage('This feature', 'the latest supabase/*.sql files');
  }
  if (error is PostgrestException) return error.message;
  if (error is StorageException) return error.message;
  if (error is FormatException) return error.message;
  if (error is StateError) return error.message;
  return fallback;
}
