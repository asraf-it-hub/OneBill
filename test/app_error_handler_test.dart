import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:onebill/core/errors/app_error_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('AppErrorHandler.classify', () {
    test('classifies SQLite foreign key 787 as database and reportable', () {
      final result = AppErrorHandler.classify(
        Exception(
          'SqliteException(787): while executing statement, FOREIGN KEY constraint failed',
        ),
      );
      expect(result.category, AppErrorCategory.database);
      expect(result.shouldReport, isTrue);
      expect(
        result.userMessage,
        'This record cannot be deleted because it is linked to other records.',
      );
    });

    test('classifies SocketException as network and non-reportable', () {
      final result = AppErrorHandler.classify(
        const SocketException('Failed host lookup'),
      );
      expect(result.category, AppErrorCategory.network);
      expect(result.shouldReport, isFalse);
      expect(result.userMessage, contains('No internet connection'));
    });

    test('classifies user-cancelled Google Sign-In as cancelled and non-reportable', () {
      final result = AppErrorHandler.classify(
        Exception('PlatformException(sign_in_canceled, cancelled, null)'),
      );
      expect(result.category, AppErrorCategory.cancelled);
      expect(result.shouldReport, isFalse);
    });

    test('classifies expired auth session as auth and non-reportable', () {
      final result = AppErrorHandler.classify(
        const AuthException('JWT expired', statusCode: '401'),
      );
      expect(result.category, AppErrorCategory.auth);
      expect(result.shouldReport, isFalse);
      expect(
        result.userMessage,
        'Your session has expired. Please sign in again.',
      );
    });

    test('classifies PDF error as pdf and reportable', () {
      final result = AppErrorHandler.classify(
        Exception('PDF generation failed'),
      );
      expect(result.category, AppErrorCategory.pdf);
      expect(result.shouldReport, isTrue);
      expect(
        result.userMessage,
        'Unable to generate the PDF. Please try again.',
      );
    });

    test('classifies unexpected exception as unknown and reportable', () {
      final result = AppErrorHandler.classify(
        Exception('Unexpected programming error'),
      );
      expect(result.category, AppErrorCategory.unknown);
      expect(result.shouldReport, isTrue);
      expect(result.userMessage, 'Something went wrong. Please try again.');
    });
  });
}
