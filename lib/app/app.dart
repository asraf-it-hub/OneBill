import 'package:file_picker/file_picker.dart';
import '../core/ui/app_toast.dart';
import '../features/customers/services/contact_service.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:drift/drift.dart'
    show BooleanExpressionOperators, Expression, OrderingTerm, Value;
import 'package:share_plus/share_plus.dart';
import 'package:app_links/app_links.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:intl/intl.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../core/config/app_environment.dart';
import '../core/database/app_database.dart';
import '../core/providers.dart';
import '../features/invoices/data/invoice_repository.dart';
import '../features/invoices/services/invoice_file_name_service.dart';
import 'theme/app_theme.dart';
import 'theme/theme_provider.dart';
import '../features/notifications/data/notification_constants.dart';
import '../features/notifications/ui/notification_ui.dart';
import '../features/business/ui/business_profile_screen.dart';
import '../features/business/ui/confirm_delete_business_dialog.dart';
import '../features/business/ui/post_creation_guidance_sheet.dart';
import '../features/auth/domain/auth_error_details.dart';
import '../features/auth/services/app_credential_manager.dart';
import '../features/auth/ui/confirm_delete_account_dialog.dart';
import '../core/localization/app_localizations.dart';
import '../core/localization/app_language_provider.dart';

part 'sections/auth_section.dart';
part 'sections/home_section.dart';
part 'sections/income_expenses_section.dart';
part 'sections/reports_recycle_section.dart';
part 'sections/customers_section.dart';
part 'sections/invoices_dialogs_section.dart';

class OneBillApp extends ConsumerWidget {
  const OneBillApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider).valueOrNull;
    final savedLang = ref.watch(appLanguageProvider);
    final isSigningOut = ref.watch(isSigningOutProvider);
    final authSession = ref.watch(authSessionProvider).valueOrNull;
    final useSessionLanguage =
        !isSigningOut &&
        session != null &&
        session.activeBusinessId != null &&
        session.localeCode.isNotEmpty &&
        (!AppEnvironment.cloudConfigured || authSession != null);
    final effectiveLang = savedLang.isNotEmpty
        ? savedLang
        : (useSessionLanguage ? session.localeCode : 'en');
    final locale = {'en', 'hi', 'te'}.contains(effectiveLang)
        ? effectiveLang
        : 'en';
    final themeMode = ref.watch(themeModeProvider);
    return MaterialApp(
      title: 'OneBill',
      debugShowCheckedModeBanner: false,
      theme: OneBillTheme.light,
      darkTheme: OneBillTheme.dark,
      themeMode: themeMode,
      locale: Locale(locale),
      supportedLocales: const [Locale('en'), Locale('hi'), Locale('te')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: const _StartupGate(),
    );
  }
}

String _tr(BuildContext context, String key) => tr(context, key);

String _cleanErrorMessage(Object error, [String? fallbackPrefix]) {
  final str = error.toString();
  if (str.contains('SocketException') ||
      str.contains('Failed host lookup') ||
      str.contains('ClientException') ||
      str.contains('HandshakeException') ||
      str.contains('TimeoutException') ||
      str.contains('NetworkImage') ||
      str.contains('No address associated with hostname')) {
    return 'No internet connection. Please check your network and try again.';
  }
  if (str.contains('HTTP 503') ||
      str.contains('503 Service') ||
      str.contains('connection pool')) {
    return 'Server is temporarily busy. Your data is saved locally and will sync automatically.';
  }
  if (error is AuthException || error is AuthApiException) {
    final dynamic err = error;
    final code = (err.code as String?) ?? '';
    final status = (err.statusCode as String?) ?? '';
    final msg = (err.message as String?) ?? str;

    if (code == 'over_email_send_rate_limit' ||
        status == '429' ||
        str.contains('429') ||
        str.contains('rate limit') ||
        str.contains('Rate limit exceeded') ||
        str.contains('too_many_requests')) {
      return "We've temporarily limited this request for security. Please wait a little while and try again.";
    }
    if (code == 'invalid_credentials' ||
        code == 'invalid_grant' ||
        msg.contains('Invalid login credentials')) {
      return 'Invalid email or password. Please check your credentials.';
    }
    if (code == 'user_already_exists' ||
        code == 'email_exists' ||
        msg.contains('User already registered')) {
      return 'An account with this email already exists. Please sign in instead.';
    }
    if (msg.isNotEmpty) return msg;
  }
  var cleaned = str;
  if (cleaned.startsWith('Exception: ')) cleaned = cleaned.substring(11);
  if (cleaned.startsWith('AuthException: ')) cleaned = cleaned.substring(15);
  if (cleaned.startsWith('AuthApiException: ')) cleaned = cleaned.substring(18);
  if (cleaned.startsWith('StateError: ')) cleaned = cleaned.substring(12);
  if (cleaned.startsWith('ArgumentError: ')) cleaned = cleaned.substring(15);
  if (cleaned.contains('\n')) cleaned = cleaned.split('\n').first;
  if (cleaned.length > 120) cleaned = '${cleaned.substring(0, 117)}...';

  if (fallbackPrefix != null && fallbackPrefix.isNotEmpty) {
    return '$fallbackPrefix: $cleaned';
  }
  return cleaned;
}

Future<bool> _showDiscardChangesDialog(BuildContext context) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(_tr(context, 'Discard changes?')),
      content: Text(_tr(context, "Your changes haven't been saved.")),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(_tr(context, 'Keep Editing')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(_tr(context, 'Discard')),
        ),
      ],
    ),
  );
  return result ?? false;
}

class _StartupGate extends ConsumerStatefulWidget {
  const _StartupGate();
  @override
  ConsumerState<_StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends ConsumerState<_StartupGate> {
  StreamSubscription<Uri>? _appLinksSub;
  StreamSubscription<AuthState>? _authSub;
  bool _hadAuthenticatedSession = false;
  bool _checkingUnexpectedSignOut = false;
  String? _validatedUserId;
  String? _restoringUserId;
  String? _restoreError;

  @override
  void initState() {
    super.initState();
    _initStartupGate();
  }

  Future<void> _initStartupGate() async {
    await _checkDanglingRecoverySession();
    if (!mounted) return;
    _setupDeepLinks();
    if (AppEnvironment.cloudConfigured) {
      final currentSession = Supabase.instance.client.auth.currentSession;
      if (currentSession != null) {
        unawaited(_restoreForUser(currentSession.user.id));
      }
    }
  }

  Future<void> _restoreForUser(String userId) async {
    if (_validatedUserId == userId || _restoringUserId == userId) return;
    final currentUserId = Supabase.instance.client.auth.currentUser?.id;
    if (currentUserId != userId) return;

    if (mounted) {
      setState(() {
        _restoringUserId = userId;
        _restoreError = null;
      });
    }
    try {
      await ref
          .read(syncWorkerProvider)
          .restoreAccount(expectedUserId: userId, cloudFetch: false);
      if (Supabase.instance.client.auth.currentUser?.id == userId) {
        ref.invalidate(sessionProvider);
        // The business/session language belongs to this account. Apply it
        // after account restore so a previous account's global preference
        // cannot make a Telugu/Hindi workspace open in English.
        final restoredSession = await ref.read(sessionProvider.future);
        final restoredLanguage = restoredSession?.localeCode;
        if (restoredLanguage != null &&
            {'en', 'hi', 'te'}.contains(restoredLanguage)) {
          await ref
              .read(appLanguageProvider.notifier)
              .setLanguage(restoredLanguage);
        }
        if (mounted) {
          setState(() {
            _validatedUserId = userId;
            _restoringUserId = null;
            _restoreError = null;
          });
        }
      } else {
        if (mounted) setState(() => _restoringUserId = null);
      }
    } catch (e) {
      // restoreAccount keeps local data available when the network is down.
      // Do not expose a session unless the account-specific restore completed.
      if (mounted) {
        setState(() {
          _restoringUserId = null;
          _restoreError = _cleanErrorMessage(
            e,
            'Failed to load account workspace',
          );
        });
      }
    }
  }

  Future<void> _checkDanglingRecoverySession() async {
    try {
      final storage = FlutterSecureStorage();
      final inRecovery = await storage.read(
        key: 'onebill.auth.in_password_recovery',
      );
      if (inRecovery == 'true') {
        // App was closed or killed while in password recovery. Force the
        // session back to the auth screen, but preserve offline financial data.
        await storage.delete(key: 'onebill.auth.in_password_recovery');
        _hadAuthenticatedSession = false;
        ref.read(isSigningOutProvider.notifier).state = true;
        try {
          await ref.read(notificationServiceProvider).cancelAll();
        } catch (_) {}
        try {
          await ref.read(authServiceProvider).signOut();
        } catch (_) {}
        try {
          await ref.read(securityServiceProvider).clearPin();
        } catch (_) {}
        ref.read(isPasswordRecoveryProvider.notifier).state = false;
        ref.read(passwordRecoveryErrorProvider.notifier).state = null;
        ref.read(passwordRecoveryUriProvider.notifier).state = null;
        ref.read(isSigningOutProvider.notifier).state = false;
        ref.invalidate(authSessionProvider);
        ref.invalidate(sessionProvider);
      }
    } catch (_) {}
  }

  void _setupDeepLinks() {
    final appLinks = AppLinks();

    // Check initial launch link (cold start)
    appLinks
        .getInitialLink()
        .then((uri) {
          if (uri != null) _handleUri(uri);
        })
        .catchError((_) {});

    // Listen to deep links while app is open / foregrounded / backgrounded
    _appLinksSub = appLinks.uriLinkStream.listen((uri) {
      _handleUri(uri);
    }, onError: (_) {});

    // Listen to Supabase auth state changes for recovery events
    if (AppEnvironment.cloudConfigured) {
      _authSub = Supabase.instance.client.auth.onAuthStateChange.listen((data) {
        if (data.event == AuthChangeEvent.signedIn ||
            data.event == AuthChangeEvent.initialSession) {
          final userId = data.session?.user.id;
          if (userId != null) {
            _hadAuthenticatedSession = true;
            // Auth callbacks can arrive just after the sign-in form continues.
            // Keep the startup gate closed until this UID's local session has
            // been restored and its active business has been validated.
            unawaited(_restoreForUser(userId));
          }
        }
        // A remote account deletion invalidates the cached refresh token. The
        // SDK emits signedOut while the app may still have the old local
        // workspace. Keep the selected language and explain what happened
        // before presenting the sign-in screen.
        if (data.event == AuthChangeEvent.signedOut) {
          _validatedUserId = null;
          _restoringUserId = null;
        }
        if (data.event == AuthChangeEvent.signedOut &&
            _hadAuthenticatedSession &&
            !ref.read(isSigningOutProvider)) {
          _checkingUnexpectedSignOut = true;
          unawaited(_showUnexpectedAccountDeletion());
        }
        if (data.event == AuthChangeEvent.passwordRecovery) {
          if (mounted) {
            ref.read(passwordRecoveryErrorProvider.notifier).state = null;
            ref.read(isPasswordRecoveryProvider.notifier).state = true;
            try {
              FlutterSecureStorage().write(
                key: 'onebill.auth.in_password_recovery',
                value: 'true',
              );
            } catch (_) {}
          }
        }
      });
    }
  }

  Future<void> _showUnexpectedAccountDeletion() async {
    if (ref.read(accountDeletedProvider)) return;
    final localSession = await ref.read(sessionProvider.future);
    if (!mounted || localSession?.accountId == null) {
      if (mounted) setState(() => _checkingUnexpectedSignOut = false);
      return;
    }
    ref.read(accountDeletedProvider.notifier).state = true;
    // The cloud account is already gone. Remove only its local records so a
    // later sign-in cannot expose stale data, while retaining language choice.
    try {
      await ref
          .read(databaseProvider)
          .deleteAccountData(localSession!.accountId!);
    } catch (_) {}
    try {
      await ref.read(notificationServiceProvider).cancelAll();
    } catch (_) {}
    try {
      await ref.read(securityServiceProvider).clearPin();
    } catch (_) {}
    ref.invalidate(sessionProvider);
    if (mounted) setState(() => _checkingUnexpectedSignOut = false);
  }

  Future<void> _handleUri(Uri uri) async {
    Map<String, String> query = const {};
    try {
      query = uri.queryParameters;
    } catch (_) {}
    Map<String, String> fragmentParams = const {};
    try {
      if (uri.hasFragment && uri.fragment.isNotEmpty) {
        fragmentParams = Uri.splitQueryString(uri.fragment);
      }
    } catch (_) {}

    final error = query['error'] ?? fragmentParams['error'];
    final errorDesc =
        query['error_description'] ??
        fragmentParams['error_description'] ??
        query['error_code'] ??
        fragmentParams['error_code'];

    final isRecovery =
        uri.host == 'reset-password' ||
        uri.path.contains('reset-password') ||
        uri.fragment.contains('type=recovery') ||
        query['type'] == 'recovery' ||
        (error != null &&
            (uri.path.contains('reset-password') ||
                uri.host == 'reset-password'));

    final isLoginCallback =
        uri.host == 'login-callback' ||
        uri.path.contains('login-callback');

    if (isLoginCallback && AppEnvironment.cloudConfigured) {
      try {
        await Supabase.instance.client.auth.getSessionFromUrl(uri);
      } catch (_) {}
    }

    final email = query['email'] ?? fragmentParams['email'];
    if (email != null && email.isNotEmpty) {
      ref.read(lastAuthEmailProvider.notifier).state = email;
    }

    if (isRecovery && mounted) {
      if (error != null || errorDesc != null) {
        ref.read(passwordRecoveryErrorProvider.notifier).state =
            errorDesc ?? error ?? 'Auth session missing';
      } else {
        ref.read(passwordRecoveryErrorProvider.notifier).state = null;
      }
      ref.read(passwordRecoveryUriProvider.notifier).state = null;
      ref.read(passwordRecoveryUriProvider.notifier).state = uri;
      ref.read(isPasswordRecoveryProvider.notifier).state = true;
      try {
        FlutterSecureStorage().write(
          key: 'onebill.auth.in_password_recovery',
          value: 'true',
        );
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _appLinksSub?.cancel();
    _authSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isPasswordRecovery = ref.watch(isPasswordRecoveryProvider);
    if (isPasswordRecovery) {
      return const _ResetPasswordScreen();
    }

    if (ref.watch(accountDeletedProvider)) {
      return const _AccountDeletedScreen();
    }

    final isSigningOut = ref.watch(isSigningOutProvider);
    if (isSigningOut) return const _AuthScreen();

    if (_checkingUnexpectedSignOut) return const _LoadingScreen();

    final auth = ref.watch(authSessionProvider);
    if (AppEnvironment.cloudConfigured) {
      if (auth.isLoading) return const _LoadingScreen();
      if (auth.valueOrNull == null) return const _AuthScreen();
      final authenticatedUserId = auth.valueOrNull!.user.id;
      if (_restoreError != null && _validatedUserId != authenticatedUserId) {
        return _ErrorScreen(
          message: _restoreError!,
          onRetry: () => _restoreForUser(authenticatedUserId),
          onSignOut: () async {
            ref.read(isSigningOutProvider.notifier).state = true;
            try {
              await ref.read(authServiceProvider).signOut();
            } catch (_) {}
            try {
              await ref.read(securityServiceProvider).clearPin();
            } catch (_) {}
            ref.read(isSigningOutProvider.notifier).state = false;
            ref.invalidate(sessionProvider);
            ref.invalidate(authSessionProvider);
          },
        );
      }
      if (_validatedUserId != authenticatedUserId ||
          _restoringUserId == authenticatedUserId) {
        return const _LoadingScreen();
      }
    }
    return ref
        .watch(sessionProvider)
        .when(
          loading: () => const _LoadingScreen(),
          error: (error, _) => _ErrorScreen(
            message: _cleanErrorMessage(
              error,
              _tr(context, 'Your local data is safe, but it could not be loaded.'),
            ),
          ),
          data: (session) => session == null || session.activeBusinessId == null
              ? const _WorkspaceSetupScreen()
              : _HomeScreen(session: session),
        );
  }
}

class _AccountDeletedScreen extends ConsumerWidget {
  const _AccountDeletedScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Card(
                elevation: 0,
                color: theme.colorScheme.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                  side: BorderSide(color: theme.colorScheme.outlineVariant),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(26, 30, 26, 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.errorContainer,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.person_remove_outlined,
                          size: 31,
                          color: theme.colorScheme.error,
                        ),
                      ),
                      const SizedBox(height: 22),
                      Text(
                        _tr(context, 'Your OneBill account was deleted'),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _tr(
                          context,
                          'The account and its associated cloud data are no longer available. Your device data has been removed from this account.',
                        ),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 24),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: () {
                            ref.read(accountDeletedProvider.notifier).state =
                                false;
                            ref.read(isSigningOutProvider.notifier).state =
                                true;
                            ref.invalidate(sessionProvider);
                            ref.invalidate(authSessionProvider);
                          },
                          icon: const Icon(Icons.login_rounded),
                          label: Text(_tr(context, 'Continue to sign in')),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ResetPasswordScreen extends ConsumerStatefulWidget {
  const _ResetPasswordScreen();

  @override
  ConsumerState<_ResetPasswordScreen> createState() =>
      _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends ConsumerState<_ResetPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  bool _obscurePassword = true;
  bool _obscureConfirmPassword = true;
  bool _submitting = false;
  bool _validatingSession = true;
  bool _resetEmailSent = false;
  String? _sentEmailAddress;
  AuthErrorDetails? _authErrorDetails;
  StreamSubscription<AuthState>? _authSub;

  @override
  void initState() {
    super.initState();
    _emailController.text =
        ref.read(lastAuthEmailProvider) ??
        (AppEnvironment.cloudConfigured
            ? Supabase.instance.client.auth.currentUser?.email
            : null) ??
        '';
    if (AppEnvironment.cloudConfigured) {
      _authSub = Supabase.instance.client.auth.onAuthStateChange.listen((data) {
        if (data.session != null && mounted) {
          setState(() {
            _validatingSession = false;
            _authErrorDetails = null;
            _resetEmailSent = false;
          });
        }
      });
    }
    _checkRecoverySession();
  }

  Future<void> _checkRecoverySession() async {
    if (!AppEnvironment.cloudConfigured) {
      if (mounted) {
        setState(() {
          _validatingSession = false;
          _authErrorDetails = const AuthErrorDetails(
            type: AuthErrorType.somethingWentWrong,
            title: 'Cloud not configured',
            message: 'Cloud authentication is not enabled for this build.',
          );
        });
      }
      return;
    }

    // 1. Check if deep link brought an explicit error parameter (e.g. otp_expired, access_denied)
    final passedError = ref.read(passwordRecoveryErrorProvider);
    if (passedError != null && passedError.isNotEmpty) {
      if (mounted) {
        setState(() {
          _validatingSession = false;
          _resetEmailSent = false;
          _authErrorDetails = AuthErrorDetails.fromError(passedError);
        });
      }
      return;
    }

    // 2. Hydrate session from recovery URI
    final uri = ref.read(passwordRecoveryUriProvider);
    if (uri != null) {
      try {
        await Supabase.instance.client.auth.getSessionFromUrl(uri);
      } catch (_) {}

      // Fallback: If session not yet established, parse refreshToken from fragment or query
      if (Supabase.instance.client.auth.currentSession == null) {
        try {
          final fragment = uri.fragment;
          Map<String, String> fragmentParams = const {};
          if (fragment.isNotEmpty) {
            try {
              fragmentParams = Uri.splitQueryString(fragment);
            } catch (_) {}
          }
          final query = uri.queryParameters;
          final refreshToken =
              fragmentParams['refresh_token'] ??
              query['refresh_token'];
          if (refreshToken != null && refreshToken.isNotEmpty) {
            await Supabase.instance.client.auth.setSession(refreshToken);
          }
        } catch (_) {}
      }

      if (Supabase.instance.client.auth.currentSession != null) {
        if (mounted) {
          setState(() {
            _validatingSession = false;
            _authErrorDetails = null;
            _resetEmailSent = false;
          });
        }
        return;
      }
    }

    // 3. Check if Supabase already has an active session from recovery
    if (Supabase.instance.client.auth.currentSession != null) {
      if (mounted) {
        setState(() {
          _validatingSession = false;
          _authErrorDetails = null;
          _resetEmailSent = false;
        });
      }
      return;
    }

    // 4. Poll for up to 3 seconds for background hydration
    for (int i = 0; i < 15; i++) {
      await Future.delayed(const Duration(milliseconds: 200));
      if (!mounted) return;
      if (Supabase.instance.client.auth.currentSession != null) {
        setState(() {
          _validatingSession = false;
          _authErrorDetails = null;
          _resetEmailSent = false;
        });
        return;
      }
    }

    // 5. If still no session after polling, only then declare missing/expired session
    if (mounted) {
      setState(() {
        _validatingSession = false;
        _resetEmailSent = false;
        _authErrorDetails = AuthErrorDetails.fromError(
          'AuthException(message: Auth session missing!, statusCode: 400)',
        );
      });
    }
  }

  Future<void> _sendNewResetEmail() async {
    final email = _emailController.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() {
        _authErrorDetails = AuthErrorDetails(
          type: AuthErrorType.somethingWentWrong,
          title: _tr(context, 'Email required'),
          message: _tr(
            context,
            'Please enter a valid email address to request a new link.',
          ),
        );
      });
      return;
    }

    setState(() {
      _submitting = true;
      _authErrorDetails = null;
    });

    try {
      await ref.read(authServiceProvider).resetPassword(email: email);
      ref.read(lastAuthEmailProvider.notifier).state = email;
      ref.read(passwordResetSentEmailProvider.notifier).state = email;
      // Clear previous error and previous URI so incoming new link cleanly triggers hydration
      ref.read(passwordRecoveryErrorProvider.notifier).state = null;
      ref.read(passwordRecoveryUriProvider.notifier).state = null;

      if (mounted) {
        setState(() {
          _resetEmailSent = true;
          _sentEmailAddress = email;
          _authErrorDetails = null;
        });
        AppToast.showSuccess(
          context,
          _tr(
            context,
            'If an account exists for this email, password reset instructions have been sent.',
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() => _authErrorDetails = AuthErrorDetails.fromError(error));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  String? _passwordValidator(String? value) {
    if (value == null || value.isEmpty) {
      return _tr(context, 'This field is required.');
    }
    if (value.length < 8) {
      return _tr(context, 'Use at least 8 characters.');
    }
    return null;
  }

  String? _confirmPasswordValidator(String? value) {
    if (value == null || value.isEmpty) {
      return _tr(context, 'Please confirm your password');
    }
    if (value != _passwordController.text) {
      return _tr(context, 'Passwords do not match');
    }
    return null;
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _submitting = true;
      _authErrorDetails = null;
    });

    final newPassword = _passwordController.text;
    try {
      await ref
          .read(authServiceProvider)
          .updatePassword(newPassword: newPassword);
      if (!mounted) return;

      AppToast.showSuccess(
        context,
        _tr(context, 'Password updated successfully! Welcome back.'),
      );

      final email = AppEnvironment.cloudConfigured
          ? Supabase.instance.client.auth.currentUser?.email
          : null;
      if (email != null && email.isNotEmpty) {
        await AppCredentialManager.instance.saveCredential(
          email: email,
          password: newPassword,
        );
      }

      try {
        await FlutterSecureStorage().delete(
          key: 'onebill.auth.in_password_recovery',
        );
      } catch (_) {}

      ref.read(isPasswordRecoveryProvider.notifier).state = false;
      ref.read(passwordRecoveryErrorProvider.notifier).state = null;
      ref.read(passwordRecoveryUriProvider.notifier).state = null;
      ref.read(isSigningOutProvider.notifier).state = false;
      ref.invalidate(sessionProvider);
      ref.invalidate(authSessionProvider);
    } catch (error) {
      if (mounted) {
        setState(() => _authErrorDetails = AuthErrorDetails.fromError(error));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _cancel() async {
    if (_submitting) return;
    setState(() => _submitting = true);

    // 1. Immediately guard root router by setting isSigningOutProvider to true
    // so it renders _AuthScreen and blocks any auto-entry into HomeScreen or WorkspaceSetupScreen
    ref.read(isSigningOutProvider.notifier).state = true;

    // 2. Clear recovery marker from secure storage
    try {
      await FlutterSecureStorage().delete(
        key: 'onebill.auth.in_password_recovery',
      );
    } catch (_) {}

    // 3. Clear local notifications
    try {
      await ref.read(notificationServiceProvider).cancelAll();
    } catch (_) {}

    // 4. Force full sign out from Supabase while preserving local offline data
    // and its sync queue. A later sign-in under another account is isolated by
    // restoreAccount before the workspace is exposed.
    try {
      await ref.read(authServiceProvider).signOut();
    } catch (_) {}

    // 5. Reset security lock authenticated state and clear PIN
    try {
      await ref.read(securityServiceProvider).markAuthenticated();
      await ref.read(securityServiceProvider).clearPin();
    } catch (_) {}

    // 6. Reset password recovery state
    ref.read(isPasswordRecoveryProvider.notifier).state = false;
    ref.read(passwordRecoveryErrorProvider.notifier).state = null;
    ref.read(passwordRecoveryUriProvider.notifier).state = null;
    ref.read(passwordResetSentEmailProvider.notifier).state = null;

    // 8. Invalidate auth and session providers
    ref.invalidate(authSessionProvider);
    ref.invalidate(sessionProvider);

    if (mounted) {
      setState(() => _submitting = false);
    }
  }

  Widget _buildErrorBox(ThemeData theme) {
    if (_authErrorDetails == null) return const SizedBox.shrink();
    final err = _authErrorDetails!;

    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: theme.colorScheme.error.withValues(alpha: 0.3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.error_outline_rounded,
                size: 22,
                color: theme.colorScheme.error,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _tr(context, err.title),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _tr(context, err.message),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onErrorContainer.withValues(alpha: 0.9),
              fontSize: 13,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSuccessBox(ThemeData theme) {
    final isDark = theme.brightness == Brightness.dark;
    final boxBg = isDark
        ? const Color(0xFF064E3B).withValues(alpha: 0.45)
        : const Color(0xFFE8F5E9);
    final boxBorder = isDark
        ? const Color(0xFF25D366).withValues(alpha: 0.5)
        : const Color(0xFF86EFAC);
    final titleColor = isDark
        ? const Color(0xFF25D366)
        : const Color(0xFF1B5E20);

    return Container(
      margin: const EdgeInsets.only(bottom: 24),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: boxBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: boxBorder, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.mark_email_read_rounded, size: 24, color: titleColor),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _tr(context, 'Password reset email sent!'),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: titleColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            _tr(
              context,
              'If an account exists for this email, password reset instructions have been sent.',
            ),
            style: theme.textTheme.bodyMedium?.copyWith(
              fontSize: 13,
              height: 1.4,
            ),
          ),
          if (_sentEmailAddress != null && _sentEmailAddress!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF047857).withValues(alpha: 0.3)
                    : const Color(0xFFC8E6C9),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                _sentEmailAddress!,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<Uri?>(passwordRecoveryUriProvider, (prev, next) {
      if (next != null) {
        setState(() {
          _validatingSession = true;
          _authErrorDetails = null;
          _resetEmailSent = false;
        });
        _checkRecoverySession();
      }
    });

    final theme = Theme.of(context);
    if (_validatingSession) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(_tr(context, 'Checking reset link...')),
            ],
          ),
        ),
      );
    }

    final isExpired =
        _authErrorDetails != null &&
        (_authErrorDetails!.title == 'Reset link expired' ||
            Supabase.instance.client.auth.currentSession == null);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_submitting) {
          _cancel();
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primaryContainer
                                .withValues(alpha: 0.25),
                            shape: BoxShape.circle,
                          ),
                          child: Image.asset(
                            'assets/OneBillLogo.png',
                            width: 64,
                            height: 64,
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      Text(
                        _tr(context, 'Reset your password'),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          letterSpacing: -0.5,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        isExpired
                            ? (_resetEmailSent
                                  ? _tr(
                                      context,
                                      'Check your email inbox to reset your password.',
                                    )
                                  : _tr(
                                      context,
                                      'This password reset link has expired or has already been used.',
                                    ))
                            : _tr(
                                context,
                                'Enter a new password for your OneBill account.',
                              ),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 20),
                      // Prominent Preferred Language Choice (Design identical to Sign-in & Create Business pages)
                      Builder(
                        builder: (context) {
                          final activeLang = ref.watch(appLanguageProvider);
                          final effectiveLang =
                              {'en', 'hi', 'te'}.contains(activeLang)
                              ? activeLang
                              : 'en';

                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _tr(context, 'Choose your preferred language'),
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: theme.colorScheme.primary,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  _LanguageChoiceCard(
                                    code: 'en',
                                    nativeTitle: 'English',
                                    subtitle: 'English',
                                    isSelected: effectiveLang == 'en',
                                    onTap: () => ref
                                        .read(appLanguageProvider.notifier)
                                        .setLanguage('en'),
                                  ),
                                  const SizedBox(width: 8),
                                  _LanguageChoiceCard(
                                    code: 'te',
                                    nativeTitle: 'తెలుగు',
                                    subtitle: 'Telugu',
                                    isSelected: effectiveLang == 'te',
                                    onTap: () => ref
                                        .read(appLanguageProvider.notifier)
                                        .setLanguage('te'),
                                  ),
                                  const SizedBox(width: 8),
                                  _LanguageChoiceCard(
                                    code: 'hi',
                                    nativeTitle: 'हिन्दी',
                                    subtitle: 'Hindi',
                                    isSelected: effectiveLang == 'hi',
                                    onTap: () => ref
                                        .read(appLanguageProvider.notifier)
                                        .setLanguage('hi'),
                                  ),
                                ],
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 24),
                      if (isExpired) ...[
                        if (_resetEmailSent) ...[
                          _buildSuccessBox(theme),
                          FilledButton(
                            onPressed: _submitting ? null : _cancel,
                            child: Text(_tr(context, 'Back to sign in')),
                          ),
                          const SizedBox(height: 12),
                          TextButton(
                            onPressed: _submitting ? null : _sendNewResetEmail,
                            child: Text(_tr(context, 'Resend email')),
                          ),
                        ] else ...[
                          _buildErrorBox(theme),
                          TextFormField(
                            controller: _emailController,
                            keyboardType: TextInputType.emailAddress,
                            decoration: InputDecoration(
                              labelText: _tr(context, 'Email address'),
                              prefixIcon: const Icon(Icons.email_outlined),
                            ),
                          ),
                          const SizedBox(height: 20),
                          FilledButton.icon(
                            onPressed: _submitting ? null : _sendNewResetEmail,
                            icon: _submitting
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.send_rounded),
                            label: Text(_tr(context, 'Request new link')),
                          ),
                          const SizedBox(height: 12),
                          TextButton(
                            onPressed: _submitting ? null : _cancel,
                            child: Text(_tr(context, 'Back to sign in')),
                          ),
                        ],
                      ] else ...[
                        _buildErrorBox(theme),
                        TextFormField(
                          controller: _passwordController,
                          obscureText: _obscurePassword,
                          decoration: InputDecoration(
                            labelText: _tr(context, 'New password'),
                            prefixIcon: const Icon(Icons.lock_outline_rounded),
                            suffixIcon: IconButton(
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                              onPressed: () => setState(
                                () => _obscurePassword = !_obscurePassword,
                              ),
                            ),
                          ),
                          validator: _passwordValidator,
                        ),
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: _confirmPasswordController,
                          obscureText: _obscureConfirmPassword,
                          decoration: InputDecoration(
                            labelText: _tr(context, 'Confirm new password'),
                            prefixIcon: const Icon(Icons.lock_reset_rounded),
                            suffixIcon: IconButton(
                              icon: Icon(
                                _obscureConfirmPassword
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                              onPressed: () => setState(
                                () => _obscureConfirmPassword =
                                    !_obscureConfirmPassword,
                              ),
                            ),
                          ),
                          validator: _confirmPasswordValidator,
                        ),
                        const SizedBox(height: 24),
                        FilledButton(
                          onPressed: _submitting ? null : _submit,
                          child: _submitting
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    color: Colors.white,
                                  ),
                                )
                              : Text(_tr(context, 'Update password')),
                        ),
                        const SizedBox(height: 12),
                        TextButton(
                          onPressed: _submitting ? null : _cancel,
                          child: Text(_tr(context, 'Back to sign in')),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

