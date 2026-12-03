import 'dart:async';
import 'dart:io';

import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Meaningful error categories for OneBill.
enum AppErrorCategory {
  network,
  database,
  auth,
  supabase,
  sync,
  pdf,
  file,
  validation,
  cancelled,
  unknown,
}

/// Structured result produced by [AppErrorHandler.classify].
class ClassifiedAppError {
  const ClassifiedAppError({
    required this.category,
    required this.userMessage,
    required this.shouldReport,
    required this.technicalSummary,
  });

  final AppErrorCategory category;
  final String userMessage;
  final bool shouldReport;
  final String technicalSummary;
}

/// Centralized error classification, user-friendly messaging, and
/// PII-safe Firebase Crashlytics reporting for OneBill.
abstract final class AppErrorHandler {
  static bool _crashlyticsReady = false;
  static String? _appVersion;

  /// Marks Crashlytics as initialized (called from `main.dart` after
  /// `Firebase.initializeApp()`).
  static void markCrashlyticsReady({String? appVersion}) {
    _crashlyticsReady = true;
    _appVersion = appVersion;
  }

  /// Classifies [error] into an [AppErrorCategory], produces a safe
  /// user-facing message, and decides whether it should be reported.
  static ClassifiedAppError classify(
    Object error, {
    String? fallbackPrefix,
  }) {
    final raw = error.toString();
    final lower = raw.toLowerCase();

    // 1. User-cancelled actions (never report as bugs)
    if (lower.contains('sign_in_canceled') ||
        lower.contains('sign_in_cancelled') ||
        lower.contains('canceled') ||
        lower.contains('cancelled')) {
      return const ClassifiedAppError(
        category: AppErrorCategory.cancelled,
        userMessage: 'Action was cancelled.',
        shouldReport: false,
        technicalSummary: 'User cancelled operation',
      );
    }

    // 2. Network / connectivity errors (expected in offline-first app)
    if (error is SocketException ||
        error is TimeoutException ||
        error is HandshakeException ||
        raw.contains('SocketException') ||
        raw.contains('Failed host lookup') ||
        raw.contains('ClientException') ||
        raw.contains('HandshakeException') ||
        raw.contains('TimeoutException') ||
        raw.contains('NetworkImage') ||
        raw.contains('No address associated with hostname')) {
      return const ClassifiedAppError(
        category: AppErrorCategory.network,
        userMessage:
            'No internet connection. Your data is saved locally and will sync when you\'re online.',
        shouldReport: false,
        technicalSummary: 'Network connectivity unavailable',
      );
    }

    // 3. Temporary server availability (503 / connection pool)
    if (raw.contains('HTTP 503') ||
        raw.contains('503 Service') ||
        raw.contains('connection pool')) {
      return const ClassifiedAppError(
        category: AppErrorCategory.supabase,
        userMessage:
            'Server is temporarily busy. Your data is saved locally and will sync automatically.',
        shouldReport: true,
        technicalSummary: 'Supabase 503 / connection pool busy',
      );
    }

    // 4. Authentication errors
    if (error is AuthException || error is AuthApiException) {
      final dynamic err = error;
      final code = (err.code as String?) ?? '';
      final status = (err.statusCode as String?) ?? '';
      final msg = (err.message as String?) ?? raw;

      if (code == 'over_email_send_rate_limit' ||
          status == '429' ||
          raw.contains('429') ||
          lower.contains('rate limit') ||
          raw.contains('too_many_requests')) {
        return const ClassifiedAppError(
          category: AppErrorCategory.auth,
          userMessage:
              "We've temporarily limited this request for security. Please wait a little while and try again.",
          shouldReport: false,
          technicalSummary: 'Auth rate limit exceeded',
        );
      }
      if (code == 'invalid_credentials' ||
          code == 'invalid_grant' ||
          msg.contains('Invalid login credentials')) {
        return const ClassifiedAppError(
          category: AppErrorCategory.auth,
          userMessage:
              'Invalid email or password. Please check your credentials.',
          shouldReport: false,
          technicalSummary: 'Invalid login credentials',
        );
      }
      if (code == 'user_already_exists' ||
          code == 'email_exists' ||
          msg.contains('User already registered')) {
        return const ClassifiedAppError(
          category: AppErrorCategory.auth,
          userMessage:
              'An account with this email already exists. Please sign in instead.',
          shouldReport: false,
          technicalSummary: 'User already registered',
        );
      }
      if (code == 'session_expired' ||
          status == '401' ||
          lower.contains('jwt expired') ||
          lower.contains('refresh_token_not_found')) {
        return const ClassifiedAppError(
          category: AppErrorCategory.auth,
          userMessage: 'Your session has expired. Please sign in again.',
          shouldReport: false,
          technicalSummary: 'Auth session expired',
        );
      }
      return ClassifiedAppError(
        category: AppErrorCategory.auth,
        userMessage: msg.isNotEmpty
            ? msg
            : 'Authentication failed. Please try again.',
        shouldReport: true,
        technicalSummary: 'Auth error: $code ($status)',
      );
    }

    // 5. SQLite / Drift database errors
    if (lower.contains('sqliteexception') ||
        lower.contains('driftwrappedexception')) {
      if (raw.contains('787') ||
          lower.contains('foreign key constraint failed')) {
        return const ClassifiedAppError(
          category: AppErrorCategory.database,
          userMessage:
              'This record cannot be deleted because it is linked to other records.',
          shouldReport: true,
          technicalSummary: 'SQLite foreign key constraint failed (787)',
        );
      }
      if (lower.contains('unique constraint failed')) {
        return const ClassifiedAppError(
          category: AppErrorCategory.database,
          userMessage: 'A record with these details already exists.',
          shouldReport: false,
          technicalSummary: 'SQLite unique constraint failed',
        );
      }
      if (lower.contains('database or disk is full')) {
        return const ClassifiedAppError(
          category: AppErrorCategory.database,
          userMessage:
              'Device storage is full. Please free up some space and try again.',
          shouldReport: false,
          technicalSummary: 'SQLite disk full',
        );
      }
      return const ClassifiedAppError(
        category: AppErrorCategory.database,
        userMessage: 'Could not save or load local data. Please try again.',
        shouldReport: true,
        technicalSummary: 'SQLite database exception',
      );
    }

    // 6. Supabase Postgrest / Storage / Functions errors
    if (error is PostgrestException) {
      return ClassifiedAppError(
        category: AppErrorCategory.supabase,
        userMessage:
            'Could not sync with the cloud right now. Your local data is safe.',
        shouldReport: true,
        technicalSummary: 'PostgrestException(${error.code ?? 'unknown'})',
      );
    }
    if (error is StorageException) {
      return ClassifiedAppError(
        category: AppErrorCategory.supabase,
        userMessage: 'Could not upload or download file. Please try again.',
        shouldReport: true,
        technicalSummary: 'StorageException(${error.statusCode ?? 'unknown'})',
      );
    }
    if (error is FunctionException) {
      return ClassifiedAppError(
        category: AppErrorCategory.supabase,
        userMessage: 'Cloud service is currently unavailable. Please try again.',
        shouldReport: true,
        technicalSummary: 'FunctionException(${error.status})',
      );
    }

    // 7. File system / backup format errors
    if (error is FileSystemException) {
      return const ClassifiedAppError(
        category: AppErrorCategory.file,
        userMessage: 'Unable to access the file. Please check storage permissions.',
        shouldReport: true,
        technicalSummary: 'FileSystemException',
      );
    }
    if (error is FormatException) {
      return ClassifiedAppError(
        category: AppErrorCategory.file,
        userMessage: error.message.isNotEmpty
            ? error.message
            : 'Invalid file format.',
        shouldReport: false,
        technicalSummary: 'FormatException',
      );
    }

    // 8. PDF / Printing errors
    if (lower.contains('pdf') || lower.contains('printing')) {
      return const ClassifiedAppError(
        category: AppErrorCategory.pdf,
        userMessage: 'Unable to generate the PDF. Please try again.',
        shouldReport: true,
        technicalSummary: 'PDF generation/printing error',
      );
    }

    // 9. Platform exceptions (e.g. Google Sign-In, Biometrics, FilePicker)
    if (error is PlatformException) {
      if (error.code == 'network_error') {
        return const ClassifiedAppError(
          category: AppErrorCategory.network,
          userMessage:
              'No internet connection. Please check your network and try again.',
          shouldReport: false,
          technicalSummary: 'PlatformException(network_error)',
        );
      }
      return ClassifiedAppError(
        category: AppErrorCategory.unknown,
        userMessage: fallbackPrefix != null && fallbackPrefix.isNotEmpty
            ? fallbackPrefix
            : 'Something went wrong. Please try again.',
        shouldReport: true,
        technicalSummary: 'PlatformException(${error.code})',
      );
    }

    // 10. Validation / business rule errors (ArgumentError, StateError)
    if (error is ArgumentError || error is StateError) {
      var msg = raw;
      if (msg.startsWith('Invalid argument(s): ')) msg = msg.substring(21);
      if (msg.startsWith('Bad state: ')) msg = msg.substring(11);
      if (msg.startsWith('StateError: ')) msg = msg.substring(12);
      if (msg.startsWith('ArgumentError: ')) msg = msg.substring(15);
      if (msg.contains('\n')) msg = msg.split('\n').first;
      if (msg.length > 140) msg = '${msg.substring(0, 137)}...';
      return ClassifiedAppError(
        category: AppErrorCategory.validation,
        userMessage: msg.isNotEmpty
            ? msg
            : 'Please check your input and try again.',
        shouldReport: false,
        technicalSummary: 'Validation/State error',
      );
    }

    // 11. Fallback for unexpected programming exceptions
    return ClassifiedAppError(
      category: AppErrorCategory.unknown,
      userMessage: fallbackPrefix != null && fallbackPrefix.isNotEmpty
          ? fallbackPrefix
          : 'Something went wrong. Please try again.',
      shouldReport: true,
      technicalSummary: error.runtimeType.toString(),
    );
  }

  /// Returns a user-friendly message for [error] and, if [report] is true
  /// and the error is unexpected/reportable, records it to Crashlytics.
  static String userMessage(
    Object error, {
    String? fallbackPrefix,
    StackTrace? stackTrace,
    String? operation,
    bool report = false,
  }) {
    final classified = classify(error, fallbackPrefix: fallbackPrefix);
    if (report && classified.shouldReport) {
      unawaited(
        reportError(
          error,
          stackTrace ?? StackTrace.current,
          operation: operation,
        ),
      );
    }
    return classified.userMessage;
  }

  /// Reports [error] to Firebase Crashlytics with PII-safe diagnostic keys.
  /// Never throws.
  static Future<void> reportError(
    Object error,
    StackTrace? stack, {
    String? operation,
    bool fatal = false,
  }) async {
    final classified = classify(error);
    if (!classified.shouldReport && !fatal) return;

    if (kDebugMode) {
      debugPrint(
        '[OneBill:${classified.category.name}] '
        '${operation != null ? '($operation) ' : ''}'
        '${classified.technicalSummary}',
      );
    }

    if (!_crashlyticsReady) return;
    try {
      final crashlytics = FirebaseCrashlytics.instance;
      await crashlytics.setCustomKey('error_category', classified.category.name);
      if (operation != null && operation.isNotEmpty) {
        await crashlytics.setCustomKey('operation', operation);
      }
      if (_appVersion != null && _appVersion!.isNotEmpty) {
        await crashlytics.setCustomKey('app_version', _appVersion!);
      }
      await crashlytics.recordError(
        classified.technicalSummary,
        stack,
        reason: operation ?? classified.category.name,
        fatal: fatal,
      );
    } catch (_) {
      // Never let Crashlytics reporting crash the app.
    }
  }
}
