part of '../app.dart';

class _AuthScreen extends ConsumerStatefulWidget {
  const _AuthScreen();
  @override
  ConsumerState<_AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<_AuthScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _registering = false;
  bool _submitting = false;
  bool _isGoogleAuthPending = false;
  bool _obscurePassword = true;
  AuthErrorDetails? _authErrorDetails;

  bool get _canSubmit =>
      _emailValidator(_email.text) == null &&
      _passwordValidator(_password.text) == null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (mounted) {
        final savedEmail =
            ref.read(passwordResetSentEmailProvider) ??
            ref.read(lastAuthEmailProvider);
        if (savedEmail != null &&
            savedEmail.isNotEmpty &&
            _email.text.isEmpty) {
          _email.text = savedEmail;
        }
        if (_email.text.isEmpty && _password.text.isEmpty) {
          try {
            final cred =
                await AppCredentialManager.instance.getSavedCredential();
            if (cred != null && mounted) {
              setState(() {
                _email.text = cred.email;
                _password.text = cred.password;
              });
            }
          } catch (_) {}
        }
      }
    });
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _resetPassword() async {
    final email = _email.text.trim();
    if (email.isEmpty || _emailValidator(email) != null) {
      setState(() {
        _authErrorDetails = const AuthErrorDetails(
          type: AuthErrorType.somethingWentWrong,
          title: 'Email required',
          message: 'Please enter a valid email address to reset password.',
        );
      });
      return;
    }
    setState(() {
      _submitting = true;
      _authErrorDetails = null;
    });
    ref.read(lastAuthEmailProvider.notifier).state = email;
    try {
      await ref.read(authServiceProvider).resetPassword(email: email);
      ref.read(passwordResetSentEmailProvider.notifier).state = email;
      if (mounted) {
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

  Future<void> _resendResetEmail(String email) async {
    setState(() {
      _submitting = true;
      _authErrorDetails = null;
    });
    try {
      await ref.read(authServiceProvider).resetPassword(email: email);
      ref.read(passwordResetSentEmailProvider.notifier).state = email;
      if (mounted) {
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

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _submitting = true;
      _authErrorDetails = null;
    });
    ref.read(isSigningOutProvider.notifier).state = false;
    final email = _email.text.trim();
    ref.read(lastAuthEmailProvider.notifier).state = email;
    final password = _password.text;

    try {
      final auth = ref.read(authServiceProvider);
      if (_registering) {
        final hasSession = await auth.register(email: email, password: password);
        if (!hasSession) {
          if (mounted) {
            await showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: Text(_tr(ctx, 'Check your email')),
                content: Text(
                  _tr(
                    ctx,
                    'We sent a verification link to your email. Please verify your email address to sign in.',
                  ),
                ),
                actions: [
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text(_tr(ctx, 'OK')),
                  ),
                ],
              ),
            );
            setState(() {
              _registering = false;
            });
          }
          return;
        }
      } else {
        await auth.signIn(email: email, password: password);
      }

      // Restore account data from Supabase immediately on sign in
      try {
        await ref.read(syncWorkerProvider).restoreAccount(cloudFetch: false);
      } catch (_) {}

      // Save credentials via Android Credential Manager & Autofill
      await AppCredentialManager.instance.saveCredential(
        email: email,
        password: password,
      );

      if (_registering && mounted) {
        AppToast.showSuccess(
          context,
          _tr(context, 'Account created successfully! Welcome to OneBill.'),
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

  Future<void> _signInWithGoogle() async {
    setState(() {
      _submitting = true;
      _isGoogleAuthPending = true;
      _authErrorDetails = null;
    });
    ref.read(isSigningOutProvider.notifier).state = false;
    try {
      final success = await ref.read(authServiceProvider).signInWithGoogle();
      if (!success && mounted) {
        // User cancelled or dismissed the Google account chooser
        setState(() {
          _submitting = false;
          _isGoogleAuthPending = false;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _isGoogleAuthPending = false;
          _authErrorDetails = AuthErrorDetails.fromError(error);
          _submitting = false;
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _submitting = false;
          _isGoogleAuthPending = false;
        });
      }
    }
  }

  Widget _buildErrorBox(ThemeData theme) {
    if (_authErrorDetails == null) return const SizedBox.shrink();
    final err = _authErrorDetails!;

    IconData icon;
    Color iconColor;

    switch (err.type) {
      case AuthErrorType.accountNotFound:
        icon = Icons.person_search_rounded;
        iconColor = Colors.orange.shade700;
        break;
      case AuthErrorType.incorrectPassword:
        icon = Icons.lock_reset_rounded;
        iconColor = Colors.red.shade700;
        break;
      case AuthErrorType.connectionProblem:
        icon = Icons.wifi_off_rounded;
        iconColor = Colors.amber.shade800;
        break;
      case AuthErrorType.tooManyAttempts:
        icon = Icons.hourglass_top_rounded;
        iconColor = Colors.deepOrange.shade700;
        break;
      case AuthErrorType.somethingWentWrong:
        icon = Icons.error_outline_rounded;
        iconColor = theme.colorScheme.error;
        break;
    }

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
              Icon(icon, size: 22, color: iconColor),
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
          if (err.type == AuthErrorType.accountNotFound) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                FilledButton.tonal(
                  onPressed: _submitting
                      ? null
                      : () {
                          setState(() {
                            _registering = true;
                            _authErrorDetails = null;
                          });
                        },
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(_tr(context, 'Create account')),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () {
                    setState(() => _authErrorDetails = null);
                  },
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(_tr(context, 'Try again')),
                ),
              ],
            ),
          ] else if (err.type == AuthErrorType.incorrectPassword) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _submitting ? null : _resetPassword,
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(_tr(context, 'Forgot password?')),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEmailSentBox(ThemeData theme, String sentEmail) {
    final isDark = theme.brightness == Brightness.dark;
    final boxBg = isDark
        ? const Color(0xFF064E3B).withValues(alpha: 0.35)
        : const Color(0xFFE8F5E9);
    final boxBorder = isDark
        ? const Color(0xFF25D366).withValues(alpha: 0.5)
        : const Color(0xFF86EFAC);
    final titleColor = isDark
        ? const Color(0xFF25D366)
        : const Color(0xFF1B5E20);

    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: boxBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: boxBorder, width: 1.5),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: titleColor.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.mark_email_read_rounded,
              size: 48,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            _tr(context, 'Password reset email sent!'),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            _tr(
              context,
              'A new password reset link has been sent to your email. Please check your inbox and tap the link to set your new password.',
            ),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontSize: 14,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: isDark
                  ? const Color(0xFF047857).withValues(alpha: 0.35)
                  : const Color(0xFFC8E6C9),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.email_outlined, size: 16, color: titleColor),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    sentEmail,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: titleColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _submitting
                  ? null
                  : () => _resendResetEmail(sentEmail),
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text(_tr(context, 'Resend email')),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: () {
                ref.read(passwordResetSentEmailProvider.notifier).state = null;
                setState(() {
                  _authErrorDetails = null;
                });
              },
              child: Text(_tr(context, 'Back to sign in')),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sentEmail = ref.watch(passwordResetSentEmailProvider);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: AutofillGroup(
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
                        _registering
                            ? _tr(context, 'Create your OneBill account')
                            : _tr(context, 'Sign in to OneBill'),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          letterSpacing: -0.5,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _tr(
                          context,
                          'Your business data stays available offline after setup.',
                        ),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 20),
                      // Prominent Preferred Language Choice (Design identical to Create Business page)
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
                      if (sentEmail != null && sentEmail.isNotEmpty)
                        _buildEmailSentBox(theme, sentEmail)
                      else ...[
                        _buildErrorBox(theme),
                        TextFormField(
                          controller: _email,
                          keyboardType: TextInputType.emailAddress,
                          autofillHints: const [
                            AutofillHints.email,
                            AutofillHints.username,
                          ],
                          decoration: InputDecoration(
                            labelText: _tr(context, 'Email address'),
                            prefixIcon: const Icon(Icons.email_outlined),
                          ),
                          autovalidateMode: AutovalidateMode.onUserInteraction,
                          onChanged: (_) => setState(() {}),
                          validator: _emailValidator,
                        ),
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: _password,
                          obscureText: _obscurePassword,
                          autofillHints: const [AutofillHints.password],
                          decoration: InputDecoration(
                            labelText: _tr(context, 'Password'),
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
                          autovalidateMode: AutovalidateMode.onUserInteraction,
                          onChanged: (_) => setState(() {}),
                          validator: _passwordValidator,
                        ),
                        if (!_registering &&
                            _authErrorDetails?.type !=
                                AuthErrorType.incorrectPassword) ...[
                          const SizedBox(height: 4),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: _submitting ? null : _resetPassword,
                              child: Text(_tr(context, 'Forgot password?')),
                            ),
                          ),
                        ],
                        const SizedBox(height: 24),
                        FilledButton(
                          onPressed: _submitting || !_canSubmit
                              ? null
                              : _submit,
                          style: FilledButton.styleFrom(
                            disabledBackgroundColor:
                                theme.colorScheme.surfaceContainerHighest,
                            disabledForegroundColor: theme
                                .colorScheme
                                .onSurfaceVariant
                                .withValues(alpha: 0.65),
                          ),
                          child: _submitting
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    color: Colors.white,
                                  ),
                                )
                              : Text(
                                  _registering
                                      ? _tr(context, 'Create account')
                                      : _tr(context, 'Sign in'),
                                ),
                        ),
                        const SizedBox(height: 12),
                        TextButton(
                          onPressed: _submitting
                              ? null
                              : () {
                                  setState(() {
                                    _registering = !_registering;
                                    _authErrorDetails = null;
                                  });
                                },
                          child: Text(
                            _registering
                                ? _tr(
                                    context,
                                    'Already have an account? Sign in',
                                  )
                                : _tr(
                                    context,
                                    'New to OneBill? Create an account',
                                  ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: Divider(
                                color: theme.colorScheme.outlineVariant,
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              child: Text(
                                _tr(context, 'OR'),
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Divider(
                                color: theme.colorScheme.outlineVariant,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        OutlinedButton(
                          onPressed: _submitting ? null : _signInWithGoogle,
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            side: BorderSide(
                              color: theme.colorScheme.outline.withValues(
                                alpha: 0.5,
                              ),
                            ),
                          ),
                          child: _isGoogleAuthPending
                              ? Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: theme.colorScheme.primary,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Text(
                                      _tr(context, 'Connecting to Google...'),
                                      style: TextStyle(
                                        fontWeight: FontWeight.w600,
                                        color: theme.colorScheme.primary,
                                      ),
                                    ),
                                  ],
                                )
                              : Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const _GoogleIcon(size: 22),
                                    const SizedBox(width: 12),
                                    Text(
                                      _tr(context, 'Sign in with Google'),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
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

class _GoogleIcon extends StatelessWidget {
  const _GoogleIcon({this.size = 22});
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _GoogleIconPainter()),
    );
  }
}

class _GoogleIconPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final double s = size.width / 48.0;

    // Red Path (#EA4335)
    final redPath = Path()
      ..moveTo(24 * s, 9.5 * s)
      ..cubicTo(27.54 * s, 9.5 * s, 30.71 * s, 10.72 * s, 33.21 * s, 13.1 * s)
      ..lineTo(40.06 * s, 6.25 * s)
      ..cubicTo(35.9 * s, 2.38 * s, 30.47 * s, 0 * s, 24 * s, 0 * s)
      ..cubicTo(14.66 * s, 0 * s, 6.58 * s, 5.38 * s, 2.56 * s, 13.22 * s)
      ..lineTo(10.54 * s, 19.41 * s)
      ..cubicTo(12.43 * s, 13.72 * s, 17.74 * s, 9.5 * s, 24 * s, 9.5 * s)
      ..close();
    canvas.drawPath(redPath, Paint()..color = const Color(0xFFEA4335));

    // Blue Path (#4285F4)
    final bluePath = Path()
      ..moveTo(46.98 * s, 24.55 * s)
      ..cubicTo(46.98 * s, 22.98 * s, 46.83 * s, 21.46 * s, 46.6 * s, 20 * s)
      ..lineTo(24 * s, 20 * s)
      ..lineTo(24 * s, 29.02 * s)
      ..lineTo(36.94 * s, 29.02 * s)
      ..cubicTo(36.36 * s, 31.98 * s, 34.68 * s, 34.5 * s, 32.16 * s, 36.2 * s)
      ..lineTo(39.89 * s, 42.2 * s)
      ..cubicTo(44.4 * s, 38.02 * s, 46.98 * s, 31.84 * s, 46.98 * s, 24.55 * s)
      ..close();
    canvas.drawPath(bluePath, Paint()..color = const Color(0xFF4285F4));

    // Yellow Path (#FBBC05)
    final yellowPath = Path()
      ..moveTo(10.53 * s, 28.59 * s)
      ..cubicTo(10.05 * s, 27.14 * s, 9.77 * s, 25.6 * s, 9.77 * s, 24 * s)
      ..cubicTo(9.77 * s, 22.4 * s, 10.05 * s, 20.86 * s, 10.53 * s, 19.41 * s)
      ..lineTo(2.56 * s, 13.22 * s)
      ..cubicTo(0.92 * s, 16.46 * s, 0 * s, 20.12 * s, 0 * s, 24 * s)
      ..cubicTo(0 * s, 27.88 * s, 0.92 * s, 31.54 * s, 2.56 * s, 34.78 * s)
      ..lineTo(10.53 * s, 28.59 * s)
      ..close();
    canvas.drawPath(yellowPath, Paint()..color = const Color(0xFFFBBC05));

    // Green Path (#34A853)
    final greenPath = Path()
      ..moveTo(24 * s, 48 * s)
      ..cubicTo(30.48 * s, 48 * s, 35.93 * s, 45.87 * s, 39.89 * s, 42.19 * s)
      ..lineTo(32.16 * s, 36.2 * s)
      ..cubicTo(30.01 * s, 37.65 * s, 27.24 * s, 38.5 * s, 24 * s, 38.5 * s)
      ..cubicTo(17.74 * s, 38.5 * s, 12.43 * s, 34.28 * s, 10.53 * s, 28.59 * s)
      ..lineTo(2.56 * s, 34.78 * s)
      ..cubicTo(6.58 * s, 42.62 * s, 14.66 * s, 48 * s, 24 * s, 48 * s)
      ..close();
    canvas.drawPath(greenPath, Paint()..color = const Color(0xFF34A853));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _LanguageChoiceCard extends StatelessWidget {
  const _LanguageChoiceCard({
    required this.code,
    required this.nativeTitle,
    required this.subtitle,
    required this.isSelected,
    required this.onTap,
  });

  final String code;
  final String nativeTitle;
  final String subtitle;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;

    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          decoration: BoxDecoration(
            color: isSelected
                ? primary.withValues(alpha: 0.12)
                : theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.4,
                  ),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected
                  ? primary
                  : theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
              width: isSelected ? 2 : 1,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    nativeTitle,
                    style: TextStyle(
                      fontWeight: isSelected
                          ? FontWeight.bold
                          : FontWeight.w600,
                      fontSize: 14,
                      color: isSelected ? primary : theme.colorScheme.onSurface,
                    ),
                  ),
                  if (isSelected) ...[
                    const SizedBox(width: 4),
                    Icon(Icons.check_circle, size: 16, color: primary),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 11,
                  color: isSelected
                      ? primary.withValues(alpha: 0.85)
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkspaceSetupScreen extends ConsumerStatefulWidget {
  const _WorkspaceSetupScreen();
  @override
  ConsumerState<_WorkspaceSetupScreen> createState() =>
      _WorkspaceSetupScreenState();
}

class _WorkspaceSetupScreenState extends ConsumerState<_WorkspaceSetupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _owner = TextEditingController();
  final _business = TextEditingController();
  final _phone = TextEditingController();
  String _language = 'en';
  bool _saving = false;
  bool _restoring = false;
  String? _restoreError;

  @override
  void initState() {
    super.initState();
    final currentLang = ref.read(appLanguageProvider);
    if ({'en', 'hi', 'te'}.contains(currentLang)) {
      _language = currentLang;
    }
    if (AppEnvironment.cloudConfigured) {
      _restoring = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          await ref.read(syncWorkerProvider).restoreAccount();
        } catch (error) {
          if (mounted) {
            setState(() {
              _restoreError = _cleanErrorMessage(
                error,
                'Could not restore cloud data',
              );
            });
          }
        } finally {
          if (mounted) setState(() => _restoring = false);
        }
      });
    }
  }

  @override
  void dispose() {
    _owner.dispose();
    _business.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _changeLanguage(String lang) {
    setState(() => _language = lang);
    ref.read(appLanguageProvider.notifier).setLanguage(lang);
    final session = ref.read(sessionProvider).valueOrNull;
    if (session != null) {
      ref
          .read(businessRepositoryProvider)
          .updateSessionLanguage(sessionId: session.id, languageCode: lang);
    }
  }

  Future<void> _retryRestore() async {
    setState(() {
      _restoring = true;
      _restoreError = null;
    });
    try {
      await ref.read(syncWorkerProvider).restoreAccount();
    } catch (error) {
      if (mounted) {
        setState(() {
          _restoreError = _cleanErrorMessage(
            error,
            'Could not restore cloud data',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  Future<void> _signOut() async {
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
  }

  Future<void> _create() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final activeLang = ref.read(appLanguageProvider);
      final effectiveLang = {'en', 'hi', 'te'}.contains(activeLang)
          ? activeLang
          : _language;
      await ref.read(appLanguageProvider.notifier).setLanguage(effectiveLang);
      await ref
          .read(businessRepositoryProvider)
          .createLocalWorkspace(
            accountId: ref.read(authSessionProvider).valueOrNull?.user.id,
            ownerName: _owner.text,
            businessName: _business.text,
            phone: _phone.text,
            languageCode: effectiveLang,
          );
      final session = await ref.read(sessionProvider.future);
      if (session?.activeBusinessId != null) {
        await ref
            .read(syncWorkerProvider)
            .retryFailedOperations(session!.activeBusinessId!);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _cleanErrorMessage(
                error,
                _tr(context, 'Could not create workspace'),
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_restoring) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer.withValues(
                      alpha: 0.25,
                    ),
                    shape: BoxShape.circle,
                  ),
                  child: SizedBox(
                    width: 36,
                    height: 36,
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  'Restoring your business data',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Syncing cloud backup with your device...',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          if (AppEnvironment.cloudConfigured &&
              ref.watch(authSessionProvider).valueOrNull != null)
            IconButton(
              icon: const Icon(Icons.logout_rounded),
              tooltip: _tr(context, 'Sign Out'),
              onPressed: _signOut,
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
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
                          color: theme.colorScheme.primaryContainer.withValues(
                            alpha: 0.25,
                          ),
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
                      _tr(context, 'Welcome to OneBill'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _tr(
                        context,
                        'Create your first business. Your information is saved on this device and works offline.',
                      ),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (_restoreError != null) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.errorContainer.withValues(
                            alpha: 0.7,
                          ),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          children: [
                            Text(
                              _restoreError!,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: theme.colorScheme.onErrorContainer,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: _retryRestore,
                                  icon: const Icon(Icons.refresh, size: 16),
                                  label: Text(_tr(context, 'Retry')),
                                ),
                                const SizedBox(width: 8),
                                TextButton.icon(
                                  onPressed: _signOut,
                                  icon: const Icon(Icons.logout, size: 16),
                                  label: Text(_tr(context, 'Sign Out')),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    // Prominent Preferred Language Choice
                    Builder(
                      builder: (context) {
                        final activeLang = ref.watch(appLanguageProvider);
                        final effectiveLang =
                            {'en', 'hi', 'te'}.contains(activeLang)
                            ? activeLang
                            : _language;

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _tr(context, 'Choose your preferred language'),
                              style: theme.textTheme.labelLarge?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: theme.colorScheme.primary,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                _LanguageChoiceCard(
                                  code: 'en',
                                  nativeTitle: 'English',
                                  subtitle: 'English',
                                  isSelected: effectiveLang == 'en',
                                  onTap: () => _changeLanguage('en'),
                                ),
                                const SizedBox(width: 8),
                                _LanguageChoiceCard(
                                  code: 'te',
                                  nativeTitle: 'తెలుగు',
                                  subtitle: 'Telugu',
                                  isSelected: effectiveLang == 'te',
                                  onTap: () => _changeLanguage('te'),
                                ),
                                const SizedBox(width: 8),
                                _LanguageChoiceCard(
                                  code: 'hi',
                                  nativeTitle: 'हिन्दी',
                                  subtitle: 'Hindi',
                                  isSelected: effectiveLang == 'hi',
                                  onTap: () => _changeLanguage('hi'),
                                ),
                              ],
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 24),
                    TextFormField(
                      controller: _owner,
                      textCapitalization: TextCapitalization.words,
                      decoration: InputDecoration(
                        labelText: _tr(context, 'Owner name'),
                        prefixIcon: const Icon(Icons.person_outline_rounded),
                      ),
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                          ? _tr(context, 'This field is required.')
                          : null,
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _business,
                      textCapitalization: TextCapitalization.words,
                      decoration: InputDecoration(
                        labelText: _tr(context, 'Business or shop name'),
                        prefixIcon: const Icon(Icons.storefront_outlined),
                      ),
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                          ? _tr(context, 'This field is required.')
                          : null,
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      decoration: InputDecoration(
                        labelText: _tr(context, 'Business phone (optional)'),
                        prefixIcon: const Icon(Icons.phone_outlined),
                      ),
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) return null;
                        final digits = value.replaceAll(RegExp(r'[^0-9]'), '');
                        return RegExp(r'^[6-9][0-9]{9}$').hasMatch(digits)
                            ? null
                            : _tr(
                                context,
                                'Enter a valid 10-digit Indian mobile number.',
                              );
                      },
                    ),
                    const SizedBox(height: 28),
                    FilledButton(
                      onPressed: _saving ? null : _create,
                      child: _saving
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: Colors.white,
                              ),
                            )
                          : Text(_tr(context, 'Create business')),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

