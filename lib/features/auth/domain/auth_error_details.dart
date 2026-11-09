import 'package:supabase_flutter/supabase_flutter.dart';

enum AuthErrorType {
  accountNotFound,
  incorrectPassword,
  connectionProblem,
  tooManyAttempts,
  somethingWentWrong,
}

class AuthErrorDetails {
  final AuthErrorType type;
  final String title;
  final String message;

  const AuthErrorDetails({
    required this.type,
    required this.title,
    required this.message,
  });

  factory AuthErrorDetails.fromError(Object error) {
    final str = error.toString();

    // Google Play services error 10 is DEVELOPER_ERROR. It means the
    // package/certificate is not registered for Google Sign-In (most often
    // the release SHA-1 is missing from the Android OAuth client).
    if (str.contains('ApiException: 10') || str.contains('DEVELOPER_ERROR')) {
      return const AuthErrorDetails(
        type: AuthErrorType.somethingWentWrong,
        title: 'Google sign-in setup problem',
        message:
            'Google sign-in is not configured for this app build. Please try again later or use email sign-in.',
      );
    }

    // 1. Connection/Network errors (including Google Sign-In offline network errors)
    if (str.contains('SocketException') ||
        str.contains('Failed host lookup') ||
        str.contains('ClientException') ||
        str.contains('HandshakeException') ||
        str.contains('TimeoutException') ||
        str.contains('No address associated with hostname') ||
        str.contains('network_error') ||
        str.contains('ApiException: 7') ||
        str.contains('ApiException: 8') ||
        str.contains('NETWORK_ERROR')) {
      return const AuthErrorDetails(
        type: AuthErrorType.connectionProblem,
        title: 'Connection problem',
        message:
            'No internet connection. Please check your network and try again.',
      );
    }

    // 1b. Expired or missing password reset link session
    if (str.contains('Auth session missing') ||
        str.contains('session_not_found') ||
        str.contains('session missing') ||
        str.contains('invalid_token') ||
        str.contains('token has expired') ||
        str.contains('Token has expired') ||
        str.contains('otp_expired') ||
        str.contains('Email link is invalid or has expired') ||
        str.contains('access_denied')) {
      return const AuthErrorDetails(
        type: AuthErrorType.somethingWentWrong,
        title: 'Reset link expired',
        message:
            'This password reset link has expired or has already been used. Please request a new link from the sign-in screen.',
      );
    }

    // 2. Supabase Auth Exceptions
    if (error is AuthException || error is AuthApiException) {
      final dynamic err = error;
      final code = (err.code as String?) ?? '';
      final status = (err.statusCode as String?) ?? '';
      final msg = (err.message as String?) ?? str;

      // Rate limiting / Too many attempts
      if (code == 'over_email_send_rate_limit' ||
          status == '429' ||
          str.contains('429') ||
          str.contains('rate limit') ||
          str.contains('Rate limit exceeded') ||
          str.contains('too_many_requests')) {
        return const AuthErrorDetails(
          type: AuthErrorType.tooManyAttempts,
          title: 'Too many attempts',
          message: 'Please wait a moment before trying again.',
        );
      }

      // Email / SMTP delivery failure
      if (msg.contains('Error sending recovery email') ||
          msg.contains('Error sending confirmation email') ||
          msg.contains('Error sending email') ||
          str.contains('Error sending recovery email')) {
        return const AuthErrorDetails(
          type: AuthErrorType.somethingWentWrong,
          title: 'Email delivery failed',
          message:
              'Could not send reset email. Please verify your Supabase SMTP settings (Gmail App Password and sender email) in the dashboard.',
        );
      }

      // Account not found (if safely provided by Supabase Auth response)
      final lowerCode = code.toLowerCase();
      final lowerMsg = msg.toLowerCase();
      if (lowerCode == 'user_not_found' ||
          lowerCode == 'email_not_found' ||
          lowerMsg.contains('user not found') ||
          lowerMsg.contains('no account found')) {
        return const AuthErrorDetails(
          type: AuthErrorType.accountNotFound,
          title: 'No account found',
          message:
              "We couldn't find a OneBill account with this email address. Please check your email or create a new account.",
        );
      }

      // Incorrect password / Invalid credentials
      if (code == 'invalid_credentials' ||
          code == 'invalid_grant' ||
          code == 'wrong_password' ||
          msg.contains('Invalid login credentials')) {
        return const AuthErrorDetails(
          type: AuthErrorType.incorrectPassword,
          title: 'Incorrect password',
          message: 'The password you entered is incorrect. Please try again.',
        );
      }

      // If it's another Supabase AuthException, display the actual message
      if (msg.trim().isNotEmpty) {
        return AuthErrorDetails(
          type: AuthErrorType.somethingWentWrong,
          title: 'Sign-in error',
          message: msg,
        );
      }
    }

    // 3. Platform / API / Fallback error
    return AuthErrorDetails(
      type: AuthErrorType.somethingWentWrong,
      title: 'Something went wrong',
      message: str
          .replaceAll('Exception: ', '')
          .replaceAll('PlatformException(', '')
          .replaceAll(')', ''),
    );
  }
}
