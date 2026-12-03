part of '../app.dart';

class _HomeScreen extends ConsumerStatefulWidget {
  const _HomeScreen({required this.session});
  final LocalSession session;

  @override
  ConsumerState<_HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<_HomeScreen>
    with WidgetsBindingObserver {
  var _tab = 0;
  // Keeps the main navigation highlighted while a tool from the profile menu
  // is open.
  var _bottomTab = 0;
  late final PageController _pageController = PageController(initialPage: _tab);
  DateTime? _lastBackPress;

  void _setTab(int index, {bool animate = true}) {
    if (_tab == index) return;
    setState(() {
      _tab = index;
      if (index < 4) {
        _bottomTab = index;
      }
    });
    if (_pageController.hasClients) {
      if (animate) {
        _pageController.animateToPage(
          index,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOutCubic,
        );
      } else {
        _pageController.jumpToPage(index);
      }
    }
  }

  var _lockChecking = true;
  var _locked = false;
  var _biometricEnabled = false;
  var _pinEnabled = false;
  var _cachedLockTimeout = const Duration(seconds: 120);
  DateTime? _backgroundedAt;
  (String, String?)? _pendingNotificationPayload;
  bool _permissionExplainerShown = false;
  String? _unlockError;
  final _lockPin = TextEditingController();
  bool _checkingPin = false;
  bool _isSigningOut = false;
  Timer? _syncTimer;
  ProviderSubscription<AsyncValue<SyncQueueStatus>>? _syncQueueSubscription;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkAppLock();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final notifService = ref.read(notificationServiceProvider);
        await notifService.init(
          onSelect: (payload, actionId) {
            if (mounted) {
              if (_locked || _lockChecking) {
                _pendingNotificationPayload = (payload, actionId);
              } else {
                _handleNotificationPayload(payload, actionId);
              }
            }
          },
        );
        final launchDetails = await notifService.getLaunchDetails();
        if (launchDetails != null &&
            launchDetails.didNotificationLaunchApp &&
            launchDetails.notificationResponse != null) {
          final res = launchDetails.notificationResponse!;
          if (res.payload != null && mounted) {
            if (_locked || _lockChecking) {
              _pendingNotificationPayload = (res.payload!, res.actionId);
            } else {
              _handleNotificationPayload(res.payload!, res.actionId);
            }
          }
        }
        await notifService.reconcileAllReminders();
        if (mounted && !_locked && !_lockChecking) {
          _permissionExplainerShown = true;
          await notifService.requestPermissionWithExplainer(context);
        }
      } catch (_) {}
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_locked && !_lockChecking) {
        unawaited(_maybeShowLocalFirstOnboarding());
      }
    });
    if (AppEnvironment.cloudConfigured) {
      _subscribeToSyncQueue(widget.session.activeBusinessId);
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        // Rehydrate the account on every authenticated app start, including
        // sign-out/sign-in cycles where local data already exists.
        try {
          await ref.read(syncWorkerProvider).restoreAccount();
        } catch (_) {
          // Keep the app usable offline; the normal sync retry will handle
          // connectivity failures when the device is online.
        }
        if (mounted) _syncNow();
      });
      _syncTimer = Timer.periodic(
        const Duration(seconds: 30),
        (_) => _syncNow(),
      );
    }
  }

  void _onUnlocked() {
    setState(() {
      _locked = false;
      _lockPin.clear();
      _unlockError = null;
    });
    if (_pendingNotificationPayload != null) {
      final payload = _pendingNotificationPayload!;
      _pendingNotificationPayload = null;
      _handleNotificationPayload(payload.$1, payload.$2);
    }
    if (!_permissionExplainerShown && mounted) {
      _permissionExplainerShown = true;
      ref.read(notificationServiceProvider).requestPermissionWithExplainer(context);
    }
    unawaited(_maybeShowLocalFirstOnboarding());
  }

  Future<void> _maybeShowLocalFirstOnboarding() async {
    final accountId = widget.session.accountId;
    if (!mounted || accountId == null || accountId.isEmpty) return;
    final storage = FlutterSecureStorage();
    final key = 'local_first_onboarding_seen_$accountId';
    if (await storage.read(key: key) == '1' || !mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(_tr(ctx, 'OneBill works offline first')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_tr(ctx, 'Your work is saved on this phone immediately.')),
            const SizedBox(height: 12),
            Text(
              _tr(
                ctx,
                'Sign in and connect to the internet to back up your data to the cloud.',
              ),
            ),
            const SizedBox(height: 12),
            Text(
              _tr(
                ctx,
                'Offline changes stay on this device and sync when you reconnect to the same account.',
              ),
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(_tr(ctx, 'Got it')),
          ),
        ],
      ),
    );
    await storage.write(key: key, value: '1');
  }

  void _openOverdueSheet([String? businessId]) async {
    if (!mounted) return;
    final bId = businessId ?? widget.session.activeBusinessId;
    if (bId == null) return;
    if (businessId != null && businessId != widget.session.activeBusinessId) {
      await ref
          .read(businessRepositoryProvider)
          .switchBusiness(sessionId: widget.session.id, businessId: businessId);
    }
    if (!mounted) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) =>
          _OverdueInvoicesSheet(businessId: bId, isOverdueOnly: true),
    );
  }

  void _openReportsTab([String? businessId]) async {
    if (!mounted) return;
    final targetBizId = businessId ?? widget.session.activeBusinessId;
    if (targetBizId == null) return;
    if (businessId != null && businessId != widget.session.activeBusinessId) {
      await ref
          .read(businessRepositoryProvider)
          .switchBusiness(sessionId: widget.session.id, businessId: businessId);
    }
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Consumer(
          builder: (context, ref, _) {
            final summary = ref.watch(
              businessBillingSummaryProvider(targetBizId),
            );
            final customers = ref.watch(customersProvider(targetBizId));
            return Scaffold(
              appBar: AppBar(title: Text(_tr(context, 'Reports'))),
              body: _ReportsTab(
                businessId: targetBizId,
                summary: summary,
                customers: customers,
              ),
            );
          },
        ),
      ),
    );
  }

  void _openInvoiceDetails(String invoiceId, [String? businessId]) async {
    if (!mounted) return;
    final bId = businessId ?? widget.session.activeBusinessId;
    if (bId == null) return;
    if (businessId != null && businessId != widget.session.activeBusinessId) {
      await ref
          .read(businessRepositoryProvider)
          .switchBusiness(sessionId: widget.session.id, businessId: businessId);
    }
    final db = ref.read(databaseProvider);
    final inv = await (db.select(
      db.invoices,
    )..where((i) => i.id.equals(invoiceId))).getSingleOrNull();
    if (inv != null && inv.deletedAt == null && mounted) {
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => _InvoiceDetailsSheet(businessId: bId, invoice: inv),
      );
    } else if (mounted) {
      AppToast.showError(context, _tr(context, 'Invoice no longer exists'));
    }
  }

  void _shareInvoiceFromNotification(
    String invoiceId, [
    String? businessId,
  ]) async {
    if (!mounted) return;
    final bId = businessId ?? widget.session.activeBusinessId;
    if (bId == null) return;
    if (businessId != null && businessId != widget.session.activeBusinessId) {
      await ref
          .read(businessRepositoryProvider)
          .switchBusiness(sessionId: widget.session.id, businessId: businessId);
    }
    final db = ref.read(databaseProvider);
    final inv = await (db.select(
      db.invoices,
    )..where((i) => i.id.equals(invoiceId))).getSingleOrNull();
    if (inv == null || inv.deletedAt != null) {
      if (mounted) {
        AppToast.showError(context, _tr(context, 'Invoice no longer exists'));
      }
      return;
    }
    try {
      final biz = await (db.select(
        db.businesses,
      )..where((b) => b.id.equals(bId))).getSingle();
      final cust = await (db.select(
        db.customers,
      )..where((c) => c.id.equals(inv.customerId))).getSingle();
      final items = await (db.select(
        db.invoiceItems,
      )..where((it) => it.invoiceId.equals(inv.id))).get();
      final pdfBytes = await ref.read(pdfInvoiceServiceProvider).generate(
        business: biz,
        customer: cust,
        invoice: inv,
        items: items,
      );
      final dir = await getTemporaryDirectory();
      final fileName = InvoiceFileNameService.generate(
        businessName: biz.name,
        customerName: cust.name,
        invoiceNumber: inv.invoiceNumber,
      );
      final file = File('${dir.path}/$fileName');
      await file.writeAsBytes(pdfBytes, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'application/pdf')],
          subject: 'Invoice ${inv.invoiceNumber}',
        ),
      );
    } catch (_) {
      if (mounted) {
        _openInvoiceDetails(invoiceId, bId);
      }
    }
  }

  void _openCustomerDetails(String customerId, [String? businessId]) async {
    if (!mounted) return;
    final bId = businessId ?? widget.session.activeBusinessId;
    if (bId == null) return;
    if (businessId != null && businessId != widget.session.activeBusinessId) {
      await ref
          .read(businessRepositoryProvider)
          .switchBusiness(sessionId: widget.session.id, businessId: businessId);
    }
    final db = ref.read(databaseProvider);
    final cust = await (db.select(
      db.customers,
    )..where((c) => c.id.equals(customerId))).getSingleOrNull();
    if (cust != null && mounted) {
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => _CustomerDetailsSheet(businessId: bId, customer: cust),
      );
    }
  }

  void _openSyncSheet() {
    if (!mounted) return;
    final bId = widget.session.activeBusinessId;
    if (bId == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _SyncQueueSheet(businessId: bId),
    );
  }

  void _handleNotificationPayload(String payloadStr, [String? actionId]) {
    try {
      final data = jsonDecode(payloadStr) as Map<String, dynamic>;
      final action = actionId ?? (data['action'] as String?);
      final invoiceId = data['invoiceId'] as String?;
      final customerId = data['customerId'] as String?;
      final businessId = data['businessId'] as String?;

      if (action == 'test' || action == 'action_test') {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(_tr(context, 'Notifications are working!'))),
          );
        }
        return;
      }

      if (action == NotificationActionKeys.remindLater && invoiceId != null) {
        ref.read(notificationServiceProvider).snoozeInvoiceReminder(invoiceId);
        return;
      }

      if (action == 'view_overdue' ||
          (action == NotificationActionKeys.viewInvoice && invoiceId == null)) {
        _openOverdueSheet(businessId);
      } else if (invoiceId != null &&
          (action == NotificationActionKeys.shareInvoice ||
              action == 'share_invoice')) {
        _shareInvoiceFromNotification(invoiceId, businessId);
      } else if (invoiceId != null &&
          (action == NotificationActionKeys.viewInvoice ||
              action == NotificationActionKeys.viewPayment ||
              action == 'view_invoice' ||
              action == 'view_payment')) {
        _openInvoiceDetails(invoiceId, businessId);
      } else if (customerId != null &&
          (action == NotificationActionKeys.viewCustomer ||
              action == 'view_customer' ||
              action == 'view_customers')) {
        _openCustomerDetails(customerId, businessId);
      } else if (action == NotificationActionKeys.viewSummary ||
          action == 'view_summary' ||
          action == 'view_reports') {
        _openReportsTab(businessId);
      }
    } catch (_) {}
  }

  void _subscribeToSyncQueue(String? businessId) {
    _syncQueueSubscription?.close();
    _syncQueueSubscription = null;
    if (businessId == null || businessId.isEmpty || !AppEnvironment.cloudConfigured) {
      return;
    }
    _syncQueueSubscription = ref.listenManual<AsyncValue<SyncQueueStatus>>(
      syncQueueStatusProvider(businessId),
      (previous, next) {
        final before = previous?.value?.pending ?? 0;
        final now = next.value?.pending ?? 0;
        if (now > 0 && now > before) _syncNow();
      },
    );
  }

  @override
  void didUpdateWidget(covariant _HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.activeBusinessId != widget.session.activeBusinessId) {
      _subscribeToSyncQueue(widget.session.activeBusinessId);
    }
  }

  void _syncNow() {
    if (!mounted) return;
    final businessId = widget.session.activeBusinessId;
    if (businessId != null && businessId.isNotEmpty) {
      ref.read(syncWorkerProvider).syncBusiness(businessId);
    }
  }

  @override
  void dispose() {
    _isSigningOut = true;
    _pageController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _syncQueueSubscription?.close();
    _syncTimer?.cancel();
    _lockPin.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isSigningOut || ref.read(isSigningOutProvider)) return;
    final security = ref.read(securityServiceProvider);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _backgroundedAt = DateTime.now().toUtc();
      security.markBackgrounded();
    }
    if (state == AppLifecycleState.resumed) {
      _syncNow();
      // Rebuild reminder and summary schedules from the latest local invoice
      // and payment state whenever the app returns from the background.
      // This is account-scoped inside NotificationService and does not block
      // the app-lock flow.
      unawaited(_refreshNotificationsOnResume());
      if (_pinEnabled && _backgroundedAt != null) {
        if (DateTime.now().toUtc().difference(_backgroundedAt!) >=
            _cachedLockTimeout) {
          // Synchronously lock on resume so financial figures are never exposed
          setState(() {
            _locked = true;
          });
        }
      }
      security.shouldLockOnResume().then((shouldLock) {
        if (shouldLock &&
            mounted &&
            !_isSigningOut &&
            !ref.read(isSigningOutProvider)) {
          _checkAppLock(lockIfEnabled: true);
        }
      });
    }
  }

  Future<void> _refreshNotificationsOnResume() async {
    try {
      await ref.read(notificationServiceProvider).reconcileAllReminders();
    } catch (error) {
      // Notification failures must never prevent the app from resuming.
      debugPrint('OneBill notification refresh failed: ${error.runtimeType}');
    }
  }

  Future<void> _checkAppLock({bool lockIfEnabled = false}) async {
    if (_isSigningOut || ref.read(isSigningOutProvider)) return;
    final service = ref.read(securityServiceProvider);
    bool enabled = false;
    bool biometric = false;
    Duration timeout = const Duration(seconds: 120);
    try {
      enabled = await service.isPinEnabled();
      biometric = await service.isBiometricEnabled();
      timeout = await service.lockTimeout();
    } catch (_) {
      if (mounted) {
        setState(() => _lockChecking = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _tr(
                context,
                'App lock storage is unavailable. Please disable and enable App Lock again.',
              ),
            ),
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _lockChecking = false;
      _biometricEnabled = biometric;
      _pinEnabled = enabled;
      _cachedLockTimeout = timeout;
      if (enabled && (lockIfEnabled || !_locked)) _locked = true;
    });
    if (!enabled && _pendingNotificationPayload != null) {
      final pending = _pendingNotificationPayload!;
      _pendingNotificationPayload = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _handleNotificationPayload(pending.$1, pending.$2);
      });
    }
    if (enabled &&
        biometric &&
        mounted &&
        !_isSigningOut &&
        !ref.read(isSigningOutProvider)) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _tryBiometricUnlock(),
      );
    }
  }

  Future<void> _tryBiometricUnlock() async {
    if (_isSigningOut ||
        !_locked ||
        _checkingPin ||
        ref.read(isSigningOutProvider)) {
      return;
    }
    final ok = await ref
        .read(securityServiceProvider)
        .authenticateBiometrics(
          reason: _tr(context, 'Authenticate to unlock OneBill'),
        );
    if (ok && mounted && !_isSigningOut && !ref.read(isSigningOutProvider)) {
      await ref.read(securityServiceProvider).markAuthenticated();
      _onUnlocked();
    }
  }

  Future<void> _unlock() async {
    if (_checkingPin || _lockPin.text.trim().isEmpty) return;
    final value = _lockPin.text.trim();
    setState(() {
      _checkingPin = true;
      _unlockError = null;
    });
    try {
      if (await ref.read(securityServiceProvider).verifyPin(value)) {
        if (!mounted) return;
        await ref.read(securityServiceProvider).markAuthenticated();
        _onUnlocked();
        return;
      }
      if (mounted) {
        final remaining = await ref
            .read(securityServiceProvider)
            .pinLockRemaining();
        if (!mounted) return;
        final err = remaining != null
            ? _tr(context, 'Too many incorrect PIN attempts. Try again later.')
            : _tr(context, 'Incorrect PIN. Please try again.');
        setState(() => _unlockError = err);
        _lockPin.clear();
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(err)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _tr(
                context,
                'Could not read the app PIN. Disable and enable App Lock again.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _checkingPin = false);
    }
  }

  Future<void> _handleForgotPin() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_tr(ctx, 'Forgot App Lock PIN?')),
        content: Text(
          _tr(
            ctx,
            'To reset your App Lock PIN, sign out and sign in again with your account credentials. Your local business data is preserved and will be restored when you sign in.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(_tr(ctx, 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(_tr(ctx, 'Sign Out & Reset PIN')),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _confirmSignOut(context, ref, skipSecurityAuth: true);
    }
  }

  void _onLockPinChanged(String value) async {
    final length = await ref.read(securityServiceProvider).pinLength();
    if (mounted && length != null && value.length == length) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (mounted && _lockPin.text.length == length) _unlock();
    }
  }

  Future<void> _confirmDeleteBusiness(
    BuildContext context,
    BusinessesData business,
  ) async {
    final confirmed = await showConfirmDeleteBusinessDialog(
      context,
      businessName: business.name,
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref
          .read(businessRepositoryProvider)
          .deleteBusinessPermanently(businessId: business.id);

      ref.invalidate(sessionProvider);
      ref.invalidate(businessesProvider(business.accountId));
      if (widget.session.accountId != null) {
        ref.invalidate(businessesProvider(widget.session.accountId!));
      }

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${_tr(context, "Business deleted:")} ${business.name}',
            ),
          ),
        );
        final nextSession = await ref.read(sessionProvider.future);
        if (context.mounted &&
            (nextSession == null || nextSession.activeBusinessId == null)) {
          Navigator.of(context).popUntil((route) => route.isFirst);
        }
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _cleanErrorMessage(
                error,
                _tr(context, 'Could not delete business'),
              ),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_lockChecking) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_locked) {
      return PopScope<void>(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _handleBackPressed();
        },
        child: Scaffold(
          appBar: AppBar(
            automaticallyImplyLeading: false,
            backgroundColor: Colors.transparent,
            elevation: 0,
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: PopupMenuButton<String>(
                  icon: const Icon(Icons.language_rounded),
                  tooltip: _tr(context, 'Language'),
                  onSelected: (code) {
                    ref.read(appLanguageProvider.notifier).setLanguage(code);
                    final session = ref.read(sessionProvider).valueOrNull;
                    if (session != null) {
                      ref
                          .read(businessRepositoryProvider)
                          .updateSessionLanguage(
                            sessionId: session.id,
                            languageCode: code,
                          );
                    }
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(value: 'en', child: Text('English')),
                    PopupMenuItem(value: 'hi', child: Text('हिन्दी (Hindi)')),
                    PopupMenuItem(value: 'te', child: Text('తెలుగు (Telugu)')),
                  ],
                ),
              ),
            ],
          ),
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 16,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.lock_outline, size: 52),
                    const SizedBox(height: 12),
                    Text(
                      _tr(context, 'Unlock OneBill'),
                      style: Theme.of(
                        context,
                      ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: 260,
                      child: TextField(
                        controller: _lockPin,
                        autofocus: true,
                        obscureText: true,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        textAlign: TextAlign.center,
                        decoration: InputDecoration(
                          labelText: _tr(context, 'Enter PIN'),
                        ),
                        onChanged: _onLockPinChanged,
                        onSubmitted: (_) => _unlock(),
                      ),
                    ),
                    FilledButton.icon(
                      onPressed: _checkingPin ? null : _unlock,
                      icon: const Icon(Icons.lock_open),
                      label: Text(
                        _checkingPin
                            ? _tr(context, 'Checking...')
                            : _tr(context, 'Unlock with PIN'),
                      ),
                    ),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 280),
                      child: _unlockError == null
                          ? const SizedBox(height: 24)
                          : Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Text(
                                _unlockError!,
                                key: ValueKey(_unlockError),
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ),
                    ),
                    const SizedBox(height: 12),
                    if (_biometricEnabled) ...[
                      OutlinedButton.icon(
                        onPressed: () async {
                          final ok = await ref
                              .read(securityServiceProvider)
                              .authenticateBiometrics(
                                reason: _tr(
                                  context,
                                  'Authenticate to unlock OneBill',
                                ),
                              );
                          if (ok && mounted) {
                            await ref
                                .read(securityServiceProvider)
                                .markAuthenticated();
                            _onUnlocked();
                          } else if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  _tr(
                                    context,
                                    'Biometric authentication was cancelled or unavailable.',
                                  ),
                                ),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.fingerprint),
                        label: Text(_tr(context, 'Use Biometric')),
                      ),
                      const SizedBox(height: 12),
                    ],
                    TextButton(
                      onPressed: _handleForgotPin,
                      child: Text(
                        _tr(context, 'Forgot PIN?'),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    final currentSession = ref.watch(sessionProvider).valueOrNull;
    if (currentSession != null && currentSession.activeBusinessId == null) {
      return const _WorkspaceSetupScreen();
    }
    final session =
        (currentSession != null && currentSession.activeBusinessId != null)
        ? currentSession
        : widget.session;
    final accountId = session.accountId;
    if (session.activeBusinessId == null || accountId == null) {
      return const _WorkspaceSetupScreen();
    }
    final customers = ref.watch(customersProvider(session.activeBusinessId!));
    final syncStatus = ref.watch(
      syncQueueStatusProvider(session.activeBusinessId!),
    );
    final summary = ref.watch(
      businessBillingSummaryProvider(session.activeBusinessId!),
    );
    final businesses = ref.watch(businessesProvider(accountId));
    final activeName = businesses.maybeWhen(
      data: (items) => items
          .where((business) => business.id == session.activeBusinessId)
          .map((business) => business.name)
          .firstOrNull,
      orElse: () => null,
    );
    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _handleBackPressed();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(activeName ?? 'OneBill'),
          actions: [
            if (AppEnvironment.cloudConfigured)
              IconButton(
                tooltip: _tr(context, 'Sync status'),
                icon: Icon(
                  syncStatus.maybeWhen(
                    data: (status) => status.permanent > 0
                        ? Icons.sync_problem_outlined
                        : status.pending > 0
                        ? Icons.cloud_upload_outlined
                        : Icons.cloud_done_outlined,
                    orElse: () => Icons.cloud_off_outlined,
                  ),
                ),
                onPressed: () {
                  _syncNow();
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) =>
                        _SyncQueueSheet(businessId: session.activeBusinessId!),
                  );
                },
              ),
            businesses.maybeWhen(
              data: (items) => PopupMenuButton<String>(
                tooltip: _tr(context, 'Switch business'),
                icon: const Icon(Icons.storefront_outlined),
                onSelected: (value) {
                  if (value == '__add_business__') {
                    showModalBottomSheet<String>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) =>
                          _AddBusinessSheet(accountId: session.accountId!),
                    ).then((newBizId) {
                      if (newBizId != null && context.mounted) {
                        showModalBottomSheet<void>(
                          context: context,
                          isScrollControlled: true,
                          builder: (_) =>
                              PostCreationGuidanceSheet(businessId: newBizId),
                        );
                      }
                    });
                  } else if (value == '__delete_business__') {
                    final currentBiz = items
                        .where(
                          (business) => business.id == session.activeBusinessId,
                        )
                        .firstOrNull;
                    if (currentBiz != null) {
                      _confirmDeleteBusiness(context, currentBiz);
                    }
                  } else {
                    ref
                        .read(businessRepositoryProvider)
                        .switchBusiness(
                          sessionId: session.id,
                          businessId: value,
                        );
                  }
                },
                itemBuilder: (context) => [
                  ...items.map(
                    (business) => CheckedPopupMenuItem(
                      value: business.id,
                      checked: business.id == session.activeBusinessId,
                      child: Text(business.name),
                    ),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: '__add_business__',
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.add_business_outlined),
                      title: Text(_tr(context, 'Add new business')),
                    ),
                  ),
                  if (items.isNotEmpty) ...[
                    const PopupMenuDivider(),
                    PopupMenuItem(
                      value: '__delete_business__',
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          Icons.delete_forever_outlined,
                          color: Theme.of(context).colorScheme.error,
                        ),
                        title: Text(
                          _tr(context, 'Delete'),
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              orElse: () => const SizedBox.shrink(),
            ),
            NotificationBellIcon(
              businessId: session.activeBusinessId,
              onOpenOverdue: _openOverdueSheet,
              onOpenReports: _openReportsTab,
              onOpenInvoice: _openInvoiceDetails,
              onOpenCustomer: _openCustomerDetails,
              onOpenSync: _openSyncSheet,
            ),
            PopupMenuButton<String>(
              tooltip: 'Profile and tools',
              icon: const Icon(Icons.account_circle_outlined),
              position: PopupMenuPosition.under,
              onSelected: (value) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  switch (value) {
                    case 'business_profile':
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => BusinessProfileScreen(
                            businessId: session.activeBusinessId!,
                          ),
                        ),
                      );
                      break;
                    case 'settings':
                      final active = businesses.valueOrNull
                          ?.where(
                            (business) =>
                                business.id == session.activeBusinessId,
                          )
                          .firstOrNull;
                      if (active != null) {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                _BusinessSettingsSheet(business: active),
                          ),
                        );
                      }
                      break;
                    case 'recycle_bin':
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => Scaffold(
                            appBar: AppBar(
                              title: Text(_tr(context, 'Recycle Bin')),
                            ),
                            body: _RecycleBinTab(
                              businessId: session.activeBusinessId!,
                            ),
                          ),
                        ),
                      );
                      break;
                    case 'activity':
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => Scaffold(
                            appBar: AppBar(
                              title: Text(_tr(context, 'Activity')),
                            ),
                            body: _ActivityTab(
                              businessId: session.activeBusinessId!,
                            ),
                          ),
                        ),
                      );
                      break;
                    case 'reports':
                      _openReportsTab();
                      break;
                    case 'sign_out':
                      _confirmSignOut(context, ref);
                      break;
                  }
                });
              },
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: 'business_profile',
                  child: _ProfileMenuItem(
                    icon: Icons.storefront_outlined,
                    label: 'Business Profile',
                  ),
                ),
                const PopupMenuItem(
                  value: 'settings',
                  child: _ProfileMenuItem(
                    icon: Icons.settings_outlined,
                    label: 'Settings',
                  ),
                ),
                const PopupMenuItem(
                  value: 'recycle_bin',
                  child: _ProfileMenuItem(
                    icon: Icons.delete_sweep_outlined,
                    label: 'Recycle bin',
                  ),
                ),
                const PopupMenuItem(
                  value: 'activity',
                  child: _ProfileMenuItem(
                    icon: Icons.history_outlined,
                    label: 'Activity',
                  ),
                ),
                const PopupMenuItem(
                  value: 'reports',
                  child: _ProfileMenuItem(
                    icon: Icons.insights_outlined,
                    label: 'Reports',
                  ),
                ),
                if (AppEnvironment.cloudConfigured) ...[
                  const PopupMenuDivider(),
                  const PopupMenuItem(
                    value: 'sign_out',
                    child: _ProfileMenuItem(
                      icon: Icons.logout,
                      label: 'Sign out',
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: PageView(
                controller: _pageController,
                physics: const BouncingScrollPhysics(),
                onPageChanged: (value) {
                  setState(() {
                    _tab = value;
                    if (value < 4) {
                      _bottomTab = value;
                    }
                  });
                },
                children: [
                  _DashboardTab(
                    businessId: session.activeBusinessId!,
                    customers: customers,
                    summary: summary,
                    onShowCustomers: () => _setTab(1),
                  ),
                  _CustomersTab(
                    businessId: session.activeBusinessId!,
                    customers: customers,
                  ),
                  _IncomeTab(businessId: session.activeBusinessId!),
                  _ExpensesTab(businessId: session.activeBusinessId!),
                ],
              ),
            ),
          ],
        ),
        floatingActionButton: _tab == 2
            ? FloatingActionButton.extended(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) =>
                      _IncomeEditor(businessId: session.activeBusinessId!),
                ),
                icon: const Icon(Icons.add),
                label: Text(_tr(context, 'Add income')),
              )
            : _tab == 3
            ? FloatingActionButton.extended(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) =>
                      _ExpenseEditor(businessId: session.activeBusinessId!),
                ),
                icon: const Icon(Icons.add),
                label: Text(_tr(context, 'Add expense')),
              )
            : FloatingActionButton.extended(
                onPressed: () async {
                  final existing = await showModalBottomSheet<Customer>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) =>
                        _AddCustomerSheet(businessId: session.activeBusinessId!),
                  );
                  if (existing != null && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(_tr(context, 'This customer already exists')),
                        duration: const Duration(seconds: 2),
                      ),
                    );
                    showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => _CustomerDetailsSheet(
                        businessId: session.activeBusinessId!,
                        customer: existing,
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.person_add_alt_1),
                label: Text(_tr(context, 'Add customer')),
              ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _bottomTab,
          onDestinationSelected: (value) => _setTab(value),
          destinations: [
            NavigationDestination(
              icon: Icon(Icons.dashboard_outlined),
              selectedIcon: Icon(Icons.dashboard),
              label: _tr(context, 'Dashboard'),
            ),
            NavigationDestination(
              icon: Icon(Icons.people_outline),
              selectedIcon: Icon(Icons.people),
              label: _tr(context, 'Customers'),
            ),
            NavigationDestination(
              icon: Icon(Icons.attach_money_outlined),
              selectedIcon: Icon(Icons.attach_money),
              label: _tr(context, 'Income'),
            ),
            NavigationDestination(
              icon: Icon(Icons.account_balance_wallet_outlined),
              selectedIcon: Icon(Icons.account_balance_wallet),
              label: _tr(context, 'Expenses'),
            ),
          ],
        ),
      ),
    );
  }

  void _handleBackPressed() {
    if (_tab != 0) {
      _lastBackPress = null;
      _setTab(0);
      return;
    }

    final now = DateTime.now();
    final isSecondPress =
        _lastBackPress != null &&
        now.difference(_lastBackPress!) <= const Duration(seconds: 2);
    if (isSecondPress) {
      SystemNavigator.pop();
      return;
    }

    _lastBackPress = now;

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(_tr(context, 'Press back again to exit OneBill')),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  Future<void> _confirmSignOut(
    BuildContext context,
    WidgetRef ref, {
    bool skipSecurityAuth = false,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_tr(context, 'Sign out?')),
        content: Text(
          _tr(
            context,
            'You will need internet to sign in again. Local business data remains protected on this device.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_tr(context, 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(_tr(context, 'Sign out')),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final security = ref.read(securityServiceProvider);
    final isLockEnabled = await security.isPinEnabled();
    if (!context.mounted) return;
    if (isLockEnabled && !skipSecurityAuth) {
      final authenticated = await _authenticateForSecurity(
        context,
        ref,
        reason: _tr(context, 'Confirm identity to sign out of OneBill'),
      );
      if (!authenticated) {
        if (mounted) setState(() => _isSigningOut = false);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(_tr(context, 'Sign out cancelled'))),
          );
        }
        return;
      }
    }

    final db = ref.read(databaseProvider);
    final authenticatedAccountId = AppEnvironment.cloudConfigured
        ? Supabase.instance.client.auth.currentUser?.id
        : null;
    final sessionQuery = db.select(db.localSessions)
      ..orderBy([(s) => OrderingTerm.desc(s.updatedAt)])
      ..limit(1);
    if (authenticatedAccountId != null) {
      sessionQuery.where((s) => s.accountId.equals(authenticatedAccountId));
    }
    final session = await sessionQuery.getSingleOrNull();
    final accountId = session?.accountId ?? authenticatedAccountId;
    final ownedBusinessIds = accountId == null
        ? <String>[]
        : (await (db.select(
                db.businesses,
              )..where((b) => b.accountId.equals(accountId))).get())
              .map((b) => b.id)
              .toList();
    var pendingBusinessIds = <String>[];
    if (ownedBusinessIds.isNotEmpty) {
      final pending =
          await (db.select(db.syncOperations)..where(
                (op) =>
                    op.businessId.isIn(ownedBusinessIds) &
                    (op.status.equals('pending') |
                        (op.status.isNotValue('synced') &
                            op.status.isNotValue('pending'))),
              ))
              .get();
      pendingBusinessIds = pending.map((op) => op.businessId!).toSet().toList();
    }

    if (pendingBusinessIds.isNotEmpty && context.mounted) {
      final action = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(_tr(dialogContext, 'Unsynchronized changes')),
          content: Text(
            _tr(
              dialogContext,
              'Some changes for this account are still waiting to sync. Sync them before signing out to keep your data current.',
            ),
          ),
          actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          actions: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, 'cancel'),
                  child: Text(_tr(dialogContext, 'Cancel')),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () => Navigator.pop(dialogContext, 'keep'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                  ),
                  child: Text(_tr(dialogContext, 'Keep data and sign out')),
                ),
                const SizedBox(height: 10),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, 'sync'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                  ),
                  child: Text(_tr(dialogContext, 'Sync now')),
                ),
              ],
            ),
          ],
        ),
      );
      if (action == 'cancel' || action == null || !context.mounted) return;
      if (action == 'sync') {
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (c) => PopScope(
            canPop: false,
            child: Center(
              child: Card(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 20,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      ),
                      const SizedBox(width: 16),
                      Text(_tr(c, 'Syncing...')),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );

        for (final businessId in pendingBusinessIds) {
          try {
            await ref
                .read(syncWorkerProvider)
                .retryFailedOperations(businessId)
                .timeout(const Duration(seconds: 4));
          } catch (_) {}
        }

        if (context.mounted) {
          Navigator.of(context, rootNavigator: true).pop();
        }

        final remaining =
            await (db.select(db.syncOperations)..where(
                  (op) =>
                      op.businessId.isIn(ownedBusinessIds) &
                      (op.status.equals('pending') |
                          (op.status.isNotValue('synced') &
                              op.status.isNotValue('pending'))),
                ))
                .get();
        if (remaining.isNotEmpty && context.mounted) {
          final keepLocal = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: Text(_tr(dialogContext, 'Sync unavailable')),
              content: Text(
                _tr(
                  dialogContext,
                  'Your unsynchronized data will be kept safely on this device and restored when you sign in to this same account again. You can cancel and try again later.',
                ),
              ),
              actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
              actions: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext, false),
                      child: Text(_tr(dialogContext, 'Cancel')),
                    ),
                    const SizedBox(height: 8),
                    FilledButton(
                      onPressed: () => Navigator.pop(dialogContext, true),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                      ),
                      child: Text(_tr(dialogContext, 'Keep data and sign out')),
                    ),
                  ],
                ),
              ],
            ),
          );
          if (keepLocal != true || !context.mounted) return;
        }
      }
    }

    if (mounted) setState(() => _isSigningOut = true);

    final auth = ref.read(authServiceProvider);
    final notifService = ref.read(notificationServiceProvider);

    try {
      await const FlutterSecureStorage().delete(
        key: 'onebill.auth.in_password_recovery',
      );
    } catch (_) {}
    try {
      await notifService.cancelAll();
    } catch (_) {}
    // Keep the local account and its pending queue. On the next sign-in,
    // restoreAccount clears foreign-account data before exposing the workspace.
    // Set the guard before signOut so the auth listener does not interpret an
    // intentional sign-out as an externally deleted account.
    ref.read(isSigningOutProvider.notifier).state = true;
    try {
      await auth.signOut();
    } catch (_) {}
    try {
      await security.clearPin();
    } catch (_) {}

    ref.invalidate(sessionProvider);
    ref.invalidate(authSessionProvider);
  }
}

Future<void> _configurePin(BuildContext context, WidgetRef ref) async {
  bool enabled;
  try {
    enabled = await ref.read(securityServiceProvider).isPinEnabled();
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _tr(
              context,
              'App lock storage is unavailable. Please restart the app and try again.',
            ),
          ),
        ),
      );
    }
    return;
  }
  if (!context.mounted) return;
  if (enabled) {
    final authenticated = await _authenticateForSecurity(
      context,
      ref,
      reason: _tr(context, 'Confirm identity to modify App Lock'),
    );
    if (!authenticated || !context.mounted) return;
    await Future<void>.delayed(Duration.zero);
    if (!context.mounted) return;
  }
  final result = await showDialog<String>(
    context: context,
    builder: (_) => _PinSetupDialog(enabled: enabled),
  );
  if (result != null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result == 'disabled'
              ? _tr(context, 'App lock disabled')
              : _tr(context, 'App lock PIN saved'),
        ),
      ),
    );
  }
}

Future<bool> _authenticateForSecurity(
  BuildContext context,
  WidgetRef ref, {
  String? reason,
}) async {
  final service = ref.read(securityServiceProvider);
  final authReason = reason ?? _tr(context, 'Confirm identity to proceed');
  if (await service.isBiometricEnabled() &&
      await service.authenticateBiometrics(reason: authReason)) {
    await service.markAuthenticated();
    return true;
  }
  if (!context.mounted) return false;
  final result = await showDialog<bool>(
    context: context,
    builder: (_) => _ConfirmPinDialog(reason: authReason),
  );
  if (result == true) {
    await service.markAuthenticated();
    return true;
  }
  return false;
}

class _PinSetupDialog extends ConsumerStatefulWidget {
  const _PinSetupDialog({required this.enabled});
  final bool enabled;

  @override
  ConsumerState<_PinSetupDialog> createState() => _PinSetupDialogState();
}

class _PinSetupDialogState extends ConsumerState<_PinSetupDialog> {
  final _pin = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;
  bool _stepBiometric = false;
  bool _saving = false;

  @override
  void dispose() {
    _pin.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _savePin() async {
    final value = _pin.text.trim();
    final confirmation = _confirm.text.trim();
    if (!RegExp(r'^\d{4,6}$').hasMatch(value)) {
      setState(() => _error = _tr(context, 'PIN must contain 4 to 6 digits.'));
      return;
    }
    if (value != confirmation) {
      setState(
        () => _error = _tr(context, "PINs don't match. Please try again."),
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(securityServiceProvider).setPin(value);
      final available = await ref
          .read(securityServiceProvider)
          .biometricAvailable();
      if (available && mounted) {
        setState(() {
          _saving = false;
          _stepBiometric = true;
        });
      } else if (mounted) {
        Navigator.pop(context, 'saved');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '${_tr(context, "Could not save PIN")}: $e';
        });
      }
    }
  }

  Future<void> _setBiometric(bool enable) async {
    setState(() => _saving = true);
    try {
      await ref.read(securityServiceProvider).setBiometricEnabled(enable);
      if (mounted) Navigator.pop(context, 'saved');
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error =
              '${_tr(context, 'Could not update biometric setting')}: ${_cleanErrorMessage(e)}';
        });
      }
    }
  }

  Future<void> _disableAppLock() async {
    setState(() => _saving = true);
    try {
      await ref.read(securityServiceProvider).clearPin();
      await ref.read(securityServiceProvider).setBiometricEnabled(false);
      if (mounted) Navigator.pop(context, 'disabled');
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error =
              '${_tr(context, 'Could not disable app lock')}: ${_cleanErrorMessage(e)}';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_stepBiometric) {
      return AlertDialog(
        title: Text(_tr(context, 'Use Biometric?')),
        content: Text(
          _tr(
            context,
            'Biometric will be the primary unlock method. Your PIN remains available as a fallback.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => _setBiometric(false),
            child: Text(_tr(context, 'Not now')),
          ),
          FilledButton(
            onPressed: _saving ? null : () => _setBiometric(true),
            child: Text(
              _saving ? _tr(context, 'Saving...') : _tr(context, 'Enable'),
            ),
          ),
        ],
      );
    }
    return AlertDialog(
      title: Text(
        widget.enabled
            ? _tr(context, 'Change PIN')
            : _tr(context, 'Secure OneBill'),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _tr(context, 'Choose a secure 4–6 digit PIN for offline unlock.'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _pin,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 6,
            decoration: InputDecoration(labelText: _tr(context, 'Create PIN')),
          ),
          TextField(
            controller: _confirm,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 6,
            decoration: InputDecoration(labelText: _tr(context, 'Confirm PIN')),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: 13,
                ),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(_tr(context, 'Cancel')),
        ),
        if (widget.enabled)
          TextButton(
            onPressed: _saving ? null : _disableAppLock,
            child: Text(_tr(context, 'Disable')),
          ),
        FilledButton(
          onPressed: _saving ? null : _savePin,
          child: Text(
            _saving ? _tr(context, 'Saving...') : _tr(context, 'Save'),
          ),
        ),
      ],
    );
  }
}

class _ConfirmPinDialog extends ConsumerStatefulWidget {
  const _ConfirmPinDialog({this.reason});
  final String? reason;
  @override
  ConsumerState<_ConfirmPinDialog> createState() => _ConfirmPinDialogState();
}

class _ConfirmPinDialogState extends ConsumerState<_ConfirmPinDialog> {
  final _pin = TextEditingController();
  String? _error;
  bool _checking = false;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final value = _pin.text.trim();
    if (value.isEmpty) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final ok = await ref.read(securityServiceProvider).verifyPin(value);
      if (!mounted) return;
      if (ok) {
        Navigator.pop(context, true);
      } else {
        final remaining = await ref
            .read(securityServiceProvider)
            .pinLockRemaining();
        setState(() {
          _checking = false;
          _error = remaining != null
              ? _tr(
                  context,
                  'Too many incorrect PIN attempts. Try again later.',
                )
              : _tr(context, 'Incorrect PIN. Please try again.');
          _pin.clear();
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _checking = false;
          _error = _tr(context, 'Could not verify PIN.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.reason ?? _tr(context, 'Confirm your PIN')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _pin,
          obscureText: true,
          keyboardType: TextInputType.number,
          maxLength: 6,
          autofocus: true,
          decoration: InputDecoration(labelText: _tr(context, 'Enter PIN')),
          onSubmitted: (_) => _submit(),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error!,
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontSize: 13,
              ),
            ),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: _checking ? null : () => Navigator.pop(context, false),
        child: Text(_tr(context, 'Cancel')),
      ),
      FilledButton(
        onPressed: _checking ? null : _submit,
        child: Text(
          _checking ? _tr(context, 'Checking...') : _tr(context, 'Continue'),
        ),
      ),
    ],
  );
}

class _ProfileMenuItem extends StatelessWidget {
  const _ProfileMenuItem({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 20),
      const SizedBox(width: 12),
      Text(_tr(context, label)),
    ],
  );
}

class _DashboardTab extends StatelessWidget {
  const _DashboardTab({
    required this.businessId,
    required this.customers,
    required this.summary,
    required this.onShowCustomers,
  });
  final String businessId;
  final AsyncValue<List<Customer>> customers;
  final AsyncValue<BillingSummary> summary;
  final VoidCallback onShowCustomers;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Text(
        _tr(context, 'Business overview'),
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const SizedBox(height: 8),
      Text(
        _tr(
          context,
          'All figures are calculated from data saved on this device.',
        ),
      ),
      const SizedBox(height: 20),
      if (summary.valueOrNull?.overduePaise case final overdue?
          when overdue > 0)
        Card(
          color: Theme.of(context).colorScheme.errorContainer,
          child: ListTile(
            leading: const Icon(Icons.warning_amber),
            title: Text(_tr(context, 'Overdue invoices')),
            subtitle: Text(
              _tr(
                context,
                '{amount} remains overdue. Tap to view and review payment status.',
              ).replaceAll('{amount}', _rupees(overdue)),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => _OverdueInvoicesSheet(
                businessId: businessId,
                isOverdueOnly: true,
              ),
            ),
          ),
        ),
      const SizedBox(height: 8),
      summary.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Text('Unable to load billing totals: $error'),
        data: (data) => Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: _MetricCard(
                    label: 'Billed',
                    value: _rupees(data.totalBilledPaise),
                    icon: Icons.receipt_long_outlined,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _MetricCard(
                    label: 'Received',
                    value: _rupees(data.totalReceivedPaise),
                    icon: Icons.account_balance_wallet_outlined,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _MetricCard(
                    label: 'Due',
                    value: _rupees(data.totalOutstandingPaise),
                    icon: Icons.payments_outlined,
                    onTap: () => showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => _OverdueInvoicesSheet(
                        businessId: businessId,
                        isOverdueOnly: false,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _MetricCard(
                    label: 'Invoices',
                    value: '${data.invoiceCount}',
                    icon: Icons.description_outlined,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _MetricCard(
                    label: 'Overdue',
                    value: _rupees(data.overduePaise),
                    icon: Icons.warning_amber_outlined,
                    onTap: () => showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => _OverdueInvoicesSheet(
                        businessId: businessId,
                        isOverdueOnly: true,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _MetricCard(
                    label: 'Collection rate',
                    value: data.totalBilledPaise == 0
                        ? '—'
                        : '${(data.totalReceivedPaise * 100 / data.totalBilledPaise).round()}%',
                    icon: Icons.trending_up_outlined,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 24),
      customers.when(
        loading: () => const SizedBox.shrink(),
        error: (error, _) => Text('Unable to load customers: $error'),
        data: (items) => Card(
          child: ListTile(
            leading: const Icon(Icons.people_outline),
            title: Text(_tr(context, 'Customers')),
            subtitle: Text(
              '${items.length} ${_tr(context, items.length == 1 ? 'active customer' : 'active customers')}',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: onShowCustomers,
          ),
        ),
      ),
    ],
  );
}

enum _IncomeSourceType { customer, owner }

class _CombinedIncomeItem {
  _CombinedIncomeItem.fromPayment(Payment p)
    : payment = p,
      ownerEntry = null,
      sourceType = _IncomeSourceType.customer,
      date = p.receivedAt,
      amountPaise = p.amountPaise;

  _CombinedIncomeItem.fromOwnerEntry(IncomeEntry o)
    : payment = null,
      ownerEntry = o,
      sourceType = _IncomeSourceType.owner,
      date = o.incomeDate,
      amountPaise = o.amountPaise;

  final Payment? payment;
  final IncomeEntry? ownerEntry;
  final _IncomeSourceType sourceType;
  final DateTime date;
  final int amountPaise;
}

