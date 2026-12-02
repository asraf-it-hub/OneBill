part of '../app.dart';

class _CustomersTab extends ConsumerStatefulWidget {
  const _CustomersTab({required this.businessId, required this.customers});
  final String businessId;
  final AsyncValue<List<Customer>> customers;

  @override
  ConsumerState<_CustomersTab> createState() => _CustomersTabState();
}

class _CustomersTabState extends ConsumerState<_CustomersTab> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.customers.when(
    loading: () => const _LoadingScreen(),
    error: (error, _) => _ErrorScreen(
      message: _cleanErrorMessage(
        error,
        _tr(context, 'Unable to load customers. Your local data is still safe.'),
      ),
    ),
    data: (items) {
      if (items.isEmpty) return const _EmptyCustomers();
      final query = _search.text.trim().toLowerCase();
      final filtered = query.isEmpty
          ? items
          : items
                .where(
                  (customer) =>
                      customer.name.toLowerCase().contains(query) ||
                      customer.phone.contains(query) ||
                      (customer.email?.toLowerCase().contains(query) ?? false),
                )
                .toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    labelText: _tr(context, 'Search customers'),
                    hintText: _tr(context, 'Name, mobile, or email'),
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: _tr(context, 'Clear search'),
                            onPressed: () {
                              _search.clear();
                              setState(() {});
                            },
                            icon: const Icon(Icons.clear),
                          ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  query.isEmpty
                      ? '${items.length} ${_tr(context, items.length == 1 ? 'customer' : 'customers')}'
                      : '${filtered.length} ${_tr(context, filtered.length == 1 ? 'result' : 'results')}',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
          Expanded(
            child: filtered.isEmpty
                ? const SingleChildScrollView(
                    padding: EdgeInsets.all(16),
                    child: _NoCustomerSearchResults(),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    itemCount: filtered.length,
                    itemBuilder: (context, index) => Padding(
                      padding: EdgeInsets.only(
                        bottom: index == filtered.length - 1 ? 0 : 8,
                      ),
                      child: _CustomerListItem(
                        businessId: widget.businessId,
                        customer: filtered[index],
                      ),
                    ),
                  ),
          ),
        ],
      );
    },
  );
}

class _CustomerListItem extends ConsumerWidget {
  const _CustomerListItem({required this.businessId, required this.customer});
  final String businessId;
  final Customer customer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final outstandingAsync = ref.watch(
      customerOutstandingProvider((
        businessId: businessId,
        customerId: customer.id,
      )),
    );
    final theme = Theme.of(context);
    final initial = customer.name.trim().isNotEmpty
        ? customer.name.trim().substring(0, 1).toUpperCase()
        : '?';

    return Card(
      child: ListTile(
        onTap: () => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          builder: (_) =>
              _CustomerDetailsSheet(businessId: businessId, customer: customer),
        ),
        leading: CircleAvatar(
          backgroundColor: theme.colorScheme.primaryContainer,
          foregroundColor: theme.colorScheme.primary,
          child: Text(
            initial,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        title: Text(
          customer.name,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          customer.phone,
          style: TextStyle(
            color: theme.colorScheme.onSurfaceVariant,
            fontSize: 13,
          ),
        ),
        trailing: outstandingAsync.maybeWhen(
          data: (outstanding) {
            final isClear = outstanding == 0;
            final color = isClear
                ? const Color(0xFF10B981)
                : const Color(0xFFEF4444);
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: color.withValues(alpha: 0.25)),
              ),
              child: Text(
                isClear
                    ? _tr(context, 'Clear')
                    : '${_tr(context, 'Due')} ${_rupees(outstanding)}',
                style: TextStyle(
                  color: color,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
            );
          },
          orElse: () => const SizedBox.shrink(),
        ),
      ),
    );
  }
}

class _NoCustomerSearchResults extends StatelessWidget {
  const _NoCustomerSearchResults();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 48),
    child: Column(
      children: [
        Icon(
          Icons.person_search_outlined,
          size: 44,
          color: Theme.of(context).colorScheme.outline,
        ),
        const SizedBox(height: 12),
        Text(
          _tr(context, 'No matching customers'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        Text(_tr(context, 'Try a different name, mobile number, or email.')),
      ],
    ),
  );
}

class _BusinessSettingsSheet extends ConsumerStatefulWidget {
  const _BusinessSettingsSheet({required this.business});
  final BusinessesData business;
  @override
  ConsumerState<_BusinessSettingsSheet> createState() =>
      _BusinessSettingsSheetState();
}

class _BusinessSettingsSheetState
    extends ConsumerState<_BusinessSettingsSheet> {
  late String _language;
  bool _saving = false;

  Future<void> _handleExportBackup(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_tr(ctx, 'Backup privacy warning')),
        content: Text(
          '${_tr(ctx, 'This backup may contain customer contacts, invoices, payments, expenses, receipts, and business information. Store and share it securely.')}\n\n${_tr(ctx, 'Anyone with this file may be able to read its contents.')}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(_tr(ctx, 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(_tr(ctx, 'Continue')),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    BuildContext? progressCtx;
    void dismissProgress() {
      if (progressCtx != null && progressCtx!.mounted) {
        Navigator.of(progressCtx!).pop();
        progressCtx = null;
      }
    }

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dlgCtx) {
        progressCtx = dlgCtx;
        return PopScope(
          canPop: false,
          child: AlertDialog(
            content: Row(
              children: [
                const CircularProgressIndicator(),
                const SizedBox(width: 20),
                Expanded(
                  child: Text(
                    _tr(context, 'Exporting backup...'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    try {
      final backupService = ref.read(backupServiceProvider);
      final file = await backupService.exportToFile(
        widget.business.id,
        businessName: widget.business.name,
      );

      dismissProgress();

      final safeName = widget.business.name
          .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
          .replaceAll(RegExp(r'^_+|_+$'), '');
      final exportName = safeName.isEmpty
          ? 'OneBill_Backup.json'
          : 'OneBill_Backup_$safeName.json';

      try {
        await SharePlus.instance.share(
          ShareParams(
            files: [
              XFile(
                file.path,
                mimeType: 'application/json',
                name: exportName,
              ),
            ],
            title: 'OneBill Backup - ${widget.business.name}',
            text: 'OneBill business backup for ${widget.business.name}',
          ),
        );
      } finally {
        Future<void>.delayed(const Duration(minutes: 5), () async {
          try {
            if (await file.exists()) {
              await file.delete();
            }
          } catch (_) {}
        });
      }

      if (context.mounted) {
        AppToast.showSuccess(
          context,
          _tr(context, 'Backup exported successfully'),
        );
      }
    } catch (e) {
      dismissProgress();
      if (context.mounted) {
        AppToast.showError(
          context,
          _cleanErrorMessage(e, _tr(context, 'Could not export backup')),
        );
      }
    }
  }

  Future<void> _handleRestoreBackup(BuildContext context, WidgetRef ref) async {
    BuildContext? progressCtx;
    void dismissProgress() {
      if (progressCtx != null && progressCtx!.mounted) {
        Navigator.of(progressCtx!).pop();
        progressCtx = null;
      }
    }
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );

      if (result.isEmpty || result.first.path == null) {
        return;
      }

      final file = File(result.first.path!);
      final jsonStr = await file.readAsString();

      final backupService = ref.read(backupServiceProvider);
      final validation = backupService.validateBackup(jsonStr);

      if (!context.mounted) return;

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(_tr(ctx, 'Restore from this backup?')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${_tr(ctx, 'Business')}: ${validation.businessName}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              if (validation.exportedAt != null) ...[
                const SizedBox(height: 4),
                Text(
                  '${_tr(ctx, 'Date')}: ${_date(validation.exportedAt!)}',
                  style: TextStyle(color: Theme.of(ctx).colorScheme.outline),
                ),
              ],
              const Divider(height: 24),
              Text(
                '${_tr(ctx, 'This backup may contain customer contacts, invoices, payments, expenses, receipts, and business information. Store and share it securely.')}\n\n${_tr(ctx, 'Anyone with this file may be able to read its contents.')}',
                style: TextStyle(color: Theme.of(ctx).colorScheme.error),
              ),
              const SizedBox(height: 12),
              Text('• ${validation.customersCount} ${_tr(ctx, 'Customers')}'),
              Text(
                '• ${validation.invoicesCount} ${_tr(ctx, 'Invoices')} (${validation.invoiceItemsCount} ${_tr(ctx, 'items')})',
              ),
              Text(
                '• ${validation.paymentsCount} ${_tr(ctx, 'Customer Payments')}',
              ),
              Text(
                '• ${validation.incomeCount} ${_tr(ctx, 'Owner Manual Income')}',
              ),
              Text('• ${validation.expensesCount} ${_tr(ctx, 'Expenses')}'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(_tr(ctx, 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(_tr(ctx, 'Restore Data')),
            ),
          ],
        ),
      );

      if (confirmed != true || !context.mounted) return;

      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dlgCtx) {
          progressCtx = dlgCtx;
          return PopScope(
            canPop: false,
            child: AlertDialog(
              content: Row(
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(width: 20),
                  Expanded(
                    child: Text(
                      _tr(context, 'Restoring backup...'),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );

      await backupService.restoreBusiness(
        targetBusinessId: widget.business.id,
        jsonStr: jsonStr,
      );

      ref.invalidate(sessionProvider);
      ref.invalidate(customersProvider);
      ref.invalidate(customerInvoicesProvider);
      ref.invalidate(businessBillingSummaryProvider);
      ref.invalidate(incomeEntriesProvider);
      ref.invalidate(expensesProvider);
      ref.invalidate(syncOperationsProvider);

      try {
        ref.read(syncWorkerProvider).syncBusiness(widget.business.id);
      } catch (_) {}

      dismissProgress();

      if (context.mounted) {
        AppToast.showSuccess(
          context,
          _tr(context, 'Backup restored successfully'),
        );
      }
    } catch (e) {
      dismissProgress();
      if (context.mounted) {
        AppToast.showError(
          context,
          _cleanErrorMessage(e, _tr(context, 'Invalid backup file')),
        );
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _language = widget.business.preferredLanguage;
  }

  Future<void> _saveLanguage(String newLanguage) async {
    if (newLanguage == _language) return;
    setState(() {
      _language = newLanguage;
      _saving = true;
    });
    try {
      await ref
          .read(businessRepositoryProvider)
          .updateLanguage(
            businessId: widget.business.id,
            languageCode: newLanguage,
          );
      await ref.read(appLanguageProvider.notifier).setLanguage(newLanguage);
      await ref.read(notificationServiceProvider).reconcileSummaries();
      try {
        ref.read(syncWorkerProvider).syncBusiness(widget.business.id);
      } catch (_) {}
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_tr(context, 'Language preference updated.'))),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _cleanErrorMessage(
                error,
                _tr(context, 'Could not update language'),
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _handleDeleteAccount(BuildContext context, WidgetRef ref) async {
    // 1. Check network connectivity before starting deletion
    try {
      final lookup = await InternetAddress.lookup(
        'supabase.co',
      ).timeout(const Duration(seconds: 4));
      if (lookup.isEmpty || lookup.first.rawAddress.isEmpty) {
        throw const SocketException('Offline');
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Theme.of(context).colorScheme.error,
            content: Text(
              _tr(
                context,
                'Internet connection is required to delete your account. Please check your network and try again.',
              ),
            ),
          ),
        );
      }
      return;
    }

    // 2. Check pending unsynced operations across all businesses in this account
    int pendingSyncCount = 0;
    try {
      final db = ref.read(databaseProvider);
      final accountBusinesses = await (db.select(db.businesses)
            ..where((b) => b.accountId.equals(widget.business.accountId)))
          .get();
      final businessIds = accountBusinesses.map((b) => b.id).toSet();
      final pendingOps = await (db.select(db.syncOperations)
            ..where((s) => s.businessId.isIn(businessIds)))
          .get();
      pendingSyncCount = pendingOps.length;
    } catch (_) {}

    // 3. Show professional confirmation dialog
    if (!context.mounted) return;
    final confirmed = await showConfirmDeleteAccountDialog(
      context,
      pendingSyncCount: pendingSyncCount,
    );

    if (confirmed != true) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_tr(context, 'Account deletion cancelled'))),
        );
      }
      return;
    }

    if (!context.mounted) return;

    BuildContext? progressCtx;
    void dismissProgress() {
      if (progressCtx != null && progressCtx!.mounted) {
        Navigator.of(progressCtx!).pop();
        progressCtx = null;
      }
    }

    // 4. Show modal progress barrier while deletion executes
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dlgCtx) {
        progressCtx = dlgCtx;
        return PopScope(
          canPop: false,
          child: AlertDialog(
            content: Row(
              children: [
                const CircularProgressIndicator(color: Color(0xFFDC2626)),
                const SizedBox(width: 20),
                Expanded(
                  child: Text(
                    _tr(context, 'Deleting account...'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    final auth = ref.read(authServiceProvider);
    final db = ref.read(databaseProvider);
    final security = ref.read(securityServiceProvider);
    final notifService = ref.read(notificationServiceProvider);
    final accountId = widget.business.accountId;
    var backendDeleted = false;

    try {
      // 5. Call backend deletion
      await auth.deleteAccount();
      backendDeleted = true;

      // 6. Backend confirmed deletion. Now perform complete local cleanup
      try {
        await notifService.cancelAll();
      } catch (_) {}
      try {
        await security.clearPin();
      } catch (_) {}
      // Remove only this account's local rows. Never fall back to clearing
      // every account if a scoped cleanup fails.
      await db.deleteAccountData(accountId);
      // Mark this as an intentional sign-out before Supabase emits signedOut,
      // so the remote-deletion notice is not shown for the in-app flow.
      ref.read(isSigningOutProvider.notifier).state = true;
      try {
        await auth.signOut();
      } catch (_) {}

      // Close progress dialog if open
      dismissProgress();

      // 7. Reset session and route user to Welcome / Sign In screen
      ref.invalidate(sessionProvider);
      ref.invalidate(authSessionProvider);

      if (context.mounted) {
        Navigator.of(context).pop();
      }

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.green.shade800,
            content: Text(_tr(context, 'Account deleted successfully')),
          ),
        );
      }
    } catch (error) {
      // Close progress dialog
      dismissProgress();
      if (backendDeleted) {
        // The cloud account is already gone; do not leave a stale authenticated
        // session active if local cleanup encounters a recoverable failure.
        ref.read(isSigningOutProvider.notifier).state = true;
        try {
          await auth.signOut();
        } catch (_) {}
        ref.invalidate(sessionProvider);
        ref.invalidate(authSessionProvider);
        if (context.mounted) {
          Navigator.of(context).pop();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: Colors.green.shade800,
              content: Text(_tr(context, 'Account deleted successfully')),
            ),
          );
        }
        return;
      }
      if (!context.mounted) return;

      final errorDetails = AuthErrorDetails.fromError(error);
      final errorMsg = errorDetails.type == AuthErrorType.connectionProblem
          ? _tr(
              context,
              'Internet connection is required to delete your account. Please check your network and try again.',
            )
          : _cleanErrorMessage(error, _tr(context, 'Could not delete account'));

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Theme.of(context).colorScheme.error,
            content: Text(errorMsg),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final businesses = ref
            .watch(businessesProvider(widget.business.accountId))
            .valueOrNull ??
        [];
    final business = businesses
            .where((b) => b.id == widget.business.id)
            .firstOrNull ??
        widget.business;
    final currentLang = ref.watch(appLanguageProvider);
    final displayLang = currentLang.isNotEmpty ? currentLang : _language;

    return Scaffold(
      appBar: AppBar(title: Text(_tr(context, 'Settings'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          children: [
            // Section 1: Business Profile
            Text(
              _tr(context, 'Business Profile'),
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 10),

            // Business Profile Header Card
            Card(
              elevation: 0.5,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: theme.colorScheme.outlineVariant),
              ),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                leading: CircleAvatar(
                  backgroundColor: theme.colorScheme.primaryContainer,
                  child: Icon(
                    Icons.storefront_rounded,
                    color: theme.colorScheme.primary,
                  ),
                ),
                title: Text(
                  business.name,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                subtitle: Text(
                  '${_tr(context, 'Owner')}: ${business.ownerName}\n${_tr(context, 'Tap to view and edit shop name, owner, logo, GSTIN, UPI & address')}',
                  style: theme.textTheme.bodySmall,
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          BusinessProfileScreen(businessId: business.id),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 20),

            // Section 2: App Settings
            Text(
              _tr(context, 'App Settings'),
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 10),

            // Notifications Settings Card
            Card(
              margin: const EdgeInsets.only(bottom: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: theme.colorScheme.outlineVariant.withValues(
                    alpha: 0.6,
                  ),
                ),
              ),
              child: ListTile(
                leading: Icon(
                  Icons.notifications_outlined,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                title: Text(_tr(context, 'Notifications')),
                subtitle: Text(
                  _tr(context, 'Manage payment alerts and invoice reminders'),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const NotificationSettingsScreen(),
                    ),
                  );
                },
              ),
            ),

            // App Lock & PIN
            Card(
              margin: const EdgeInsets.only(bottom: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: theme.colorScheme.outlineVariant.withValues(
                    alpha: 0.6,
                  ),
                ),
              ),
              child: ListTile(
                leading: Icon(
                  Icons.lock_outline_rounded,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                title: Text(_tr(context, 'App Security & PIN Lock')),
                subtitle: Text(
                  _tr(context, 'Configure PIN code protection for app startup'),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _configurePin(context, ref),
              ),
            ),

            // Language Selector
            Card(
              margin: const EdgeInsets.only(bottom: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: theme.colorScheme.outlineVariant.withValues(
                    alpha: 0.6,
                  ),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: DropdownButtonFormField<String>(
                  key: ValueKey(displayLang),
                  initialValue: ['en', 'hi', 'te'].contains(displayLang)
                      ? displayLang
                      : 'en',
                  decoration: InputDecoration(
                    labelText: _tr(context, 'App Language'),
                    border: InputBorder.none,
                    prefixIcon: const Icon(Icons.language_outlined),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'en', child: Text('English')),
                    DropdownMenuItem(
                      value: 'hi',
                      child: Text('हिन्दी (Hindi)'),
                    ),
                    DropdownMenuItem(
                      value: 'te',
                      child: Text('తెలుగు (Telugu)'),
                    ),
                  ],
                  onChanged: _saving
                      ? null
                      : (val) {
                          if (val != null) _saveLanguage(val);
                        },
                ),
              ),
            ),

            const SizedBox(height: 16),
            // Section 2: Appearance
            Text(
              _tr(context, 'Appearance'),
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 10),
            Consumer(
              builder: (context, ref, _) {
                final mode = ref.watch(themeModeProvider);
                return SegmentedButton<ThemeMode>(
                  segments: [
                    ButtonSegment<ThemeMode>(
                      value: ThemeMode.system,
                      label: Text(_tr(context, 'System')),
                      icon: const Icon(
                        Icons.brightness_auto_outlined,
                        size: 18,
                      ),
                    ),
                    ButtonSegment<ThemeMode>(
                      value: ThemeMode.light,
                      label: Text(_tr(context, 'Light')),
                      icon: const Icon(Icons.light_mode_outlined, size: 18),
                    ),
                    ButtonSegment<ThemeMode>(
                      value: ThemeMode.dark,
                      label: Text(_tr(context, 'Dark')),
                      icon: const Icon(Icons.dark_mode_outlined, size: 18),
                    ),
                  ],
                  selected: {mode},
                  onSelectionChanged: (selection) {
                    if (selection.isNotEmpty) {
                      ref
                          .read(themeModeProvider.notifier)
                          .setThemeMode(selection.first);
                    }
                  },
                );
              },
            ),

            const SizedBox(height: 20),
            // Section 3: System & Offline Sync
            Text(
              _tr(context, 'Data & Sync'),
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 10),
            Card(
              margin: const EdgeInsets.only(bottom: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: theme.colorScheme.outlineVariant.withValues(
                    alpha: 0.6,
                  ),
                ),
              ),
              child: ListTile(
                leading: Icon(
                  Icons.cloud_sync_outlined,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                title: Text(_tr(context, 'Cloud Backup Status')),
                subtitle: Text(
                  _tr(
                    context,
                    'See which changes are backed up and which are saved only on this phone',
                  ),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) =>
                        _SyncQueueSheet(businessId: widget.business.id),
                  );
                },
              ),
            ),
            Card(
              margin: const EdgeInsets.only(bottom: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: theme.colorScheme.outlineVariant.withValues(
                    alpha: 0.6,
                  ),
                ),
              ),
              child: ListTile(
                leading: Icon(
                  Icons.upload_file_outlined,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                title: Text(_tr(context, 'Export Business Backup')),
                subtitle: Text(
                  _tr(
                    context,
                    'Export all customers, invoices, and accounting records',
                  ),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _handleExportBackup(context, ref),
              ),
            ),
            Card(
              margin: const EdgeInsets.only(bottom: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: theme.colorScheme.outlineVariant.withValues(
                    alpha: 0.6,
                  ),
                ),
              ),
              child: ListTile(
                leading: Icon(
                  Icons.settings_backup_restore_outlined,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                title: Text(_tr(context, 'Restore from Backup')),
                subtitle: Text(
                  _tr(
                    context,
                    'Restore data from a previously exported OneBill backup file',
                  ),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _handleRestoreBackup(context, ref),
              ),
            ),
            Card(
              margin: const EdgeInsets.only(bottom: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: theme.colorScheme.outlineVariant.withValues(
                    alpha: 0.6,
                  ),
                ),
              ),
              child: ListTile(
                leading: Icon(
                  Icons.support_agent_outlined,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                title: Text(_tr(context, 'Help & Diagnostics')),
                subtitle: Text(
                  _tr(context, 'View app, database, account, and sync details'),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) =>
                        _DiagnosticsSheet(accountId: widget.business.accountId),
                  );
                },
              ),
            ),

            const SizedBox(height: 20),
            // Section 4: Account Deletion (BELOW Data & Sync)
            Text(
              _tr(context, 'Account'),
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.error,
              ),
            ),
            const SizedBox(height: 10),
            Card(
              margin: const EdgeInsets.only(bottom: 12),
              color: theme.colorScheme.errorContainer.withValues(alpha: 0.28),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: theme.colorScheme.error.withValues(alpha: 0.55),
                ),
              ),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                leading: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.error.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.delete_forever_outlined,
                    color: theme.colorScheme.error,
                  ),
                ),
                title: Text(
                  _tr(context, 'Delete Account'),
                  style: TextStyle(
                    color: theme.colorScheme.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  _tr(
                    context,
                    'Permanently delete your account and associated data.',
                  ),
                ),
                trailing: Icon(
                  Icons.arrow_forward_rounded,
                  color: theme.colorScheme.error,
                ),
                onTap: () => _handleDeleteAccount(context, ref),
              ),
            ),

            const SizedBox(height: 24),
            // About OneBill
            Center(
              child: Column(
                children: [
                  Image.asset(
                    'assets/OneBillLogo.png',
                    width: 36,
                    height: 36,
                    fit: BoxFit.contain,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'OneBill v1.0.0',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _tr(
                      context,
                      'Offline-First Smart Billing & Business Management',
                    ),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.outline,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: () async {
                      final url = Uri.parse(
                        'https://onebill.pages.dev/privacy-policy',
                      );
                      try {
                        final launched = await launchUrl(
                          url,
                          mode: LaunchMode.externalApplication,
                        );
                        if (!launched && context.mounted) {
                          AppToast.showError(
                            context,
                            _tr(context, 'Could not open Privacy Policy'),
                          );
                        }
                      } catch (_) {
                        if (context.mounted) {
                          AppToast.showError(
                            context,
                            _tr(context, 'Could not open Privacy Policy'),
                          );
                        }
                      }
                    },
                    icon: const Icon(Icons.privacy_tip_outlined, size: 16),
                    label: Text(
                      _tr(context, 'Privacy Policy'),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}

class _AddBusinessSheet extends ConsumerStatefulWidget {
  const _AddBusinessSheet({required this.accountId});
  final String accountId;
  @override
  ConsumerState<_AddBusinessSheet> createState() => _AddBusinessSheetState();
}

class _AddBusinessSheetState extends ConsumerState<_AddBusinessSheet> {
  final _formKey = GlobalKey<FormState>();
  final _owner = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  String _language = 'en';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final session = ref.read(sessionProvider).valueOrNull;
    final savedLang = ref.read(appLanguageProvider);
    _language =
        (session != null &&
            session.activeBusinessId != null &&
            session.localeCode.isNotEmpty)
        ? session.localeCode
        : (savedLang.isNotEmpty ? savedLang : 'en');
  }

  @override
  void dispose() {
    _owner.dispose();
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await ref.read(appLanguageProvider.notifier).setLanguage(_language);
      final newBizId = await ref
          .read(businessRepositoryProvider)
          .createBusiness(
            accountId: widget.accountId,
            ownerName: _owner.text,
            businessName: _name.text,
            phone: _phone.text,
            languageCode: _language,
          );
      final session = await ref.read(sessionProvider.future);
      if (session != null) {
        await ref
            .read(businessRepositoryProvider)
            .switchBusiness(sessionId: session.id, businessId: newBizId);
      }
      await ref.read(syncWorkerProvider).retryFailedOperations(newBizId);
      if (mounted) {
        Navigator.pop(context, newBizId);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _cleanErrorMessage(error, _tr(context, 'Could not add business')),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _t(String key) => trLang(key, _language);
  String? _req(String? value) => value == null || value.trim().isEmpty
      ? _t('This field is required.')
      : null;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        24,
        24,
        24,
        24 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _t('Add new business'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              _t(
                'This business starts with empty customers, invoices, and payments.',
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                _LanguageChoiceCard(
                  code: 'en',
                  nativeTitle: 'English',
                  subtitle: 'English',
                  isSelected: _language == 'en',
                  onTap: () {
                    setState(() => _language = 'en');
                  },
                ),
                const SizedBox(width: 8),
                _LanguageChoiceCard(
                  code: 'te',
                  nativeTitle: 'తెలుగు',
                  subtitle: 'Telugu',
                  isSelected: _language == 'te',
                  onTap: () {
                    setState(() => _language = 'te');
                  },
                ),
                const SizedBox(width: 8),
                _LanguageChoiceCard(
                  code: 'hi',
                  nativeTitle: 'हिन्दी',
                  subtitle: 'Hindi',
                  isSelected: _language == 'hi',
                  onTap: () {
                    setState(() => _language = 'hi');
                  },
                ),
              ],
            ),
            const SizedBox(height: 20),
            TextFormField(
              controller: _owner,
              decoration: InputDecoration(labelText: _t('Owner name')),
              validator: _req,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _name,
              decoration: InputDecoration(
                labelText: _t('Business or shop name'),
              ),
              validator: _req,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                labelText: _t('Business phone (optional)'),
              ),
              validator: _phoneValidator,
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(
                _saving ? _t('Creating...') : _t('Create empty business'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _launchCustomerCall(BuildContext context, String rawPhone) async {
  final cleanNumber = rawPhone.trim().replaceAll(RegExp(r'[^\d+]'), '');
  if (cleanNumber.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _tr(context, 'No phone number available for this customer'),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
    return;
  }

  final uri = Uri(scheme: 'tel', path: cleanNumber);
  try {
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    } else {
      await launchUrl(uri);
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_tr(context, 'Could not open phone dialer')),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }
}

class _CustomerDetailsSheet extends ConsumerWidget {
  const _CustomerDetailsSheet({
    required this.businessId,
    required this.customer,
  });
  final String businessId;
  final Customer customer;

  Widget _buildCallButton(BuildContext context, Customer customer) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final callBgColor = isDark
        ? const Color(0xFF064E3B).withValues(alpha: 0.55)
        : const Color(0xFFE8F5E9);
    final callBorderColor = isDark
        ? const Color(0xFF059669).withValues(alpha: 0.65)
        : const Color(0xFFA5D6A7);
    final callFgColor = isDark
        ? const Color(0xFF6EE7B7)
        : const Color(0xFF1B5E20);

    return Tooltip(
      message: _tr(context, 'Call customer'),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _launchCustomerCall(context, customer.phone),
          borderRadius: BorderRadius.circular(20),
          child: Ink(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: callBgColor,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: callBorderColor, width: 1.2),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.phone_rounded, size: 15, color: callFgColor),
                const SizedBox(width: 4),
                Text(
                  _tr(context, 'Call'),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: callFgColor,
                    letterSpacing: 0.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWhatsAppButton(
    BuildContext context,
    WidgetRef ref,
    Customer customer,
  ) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final waBgColor = isDark
        ? const Color(0xFF064E3B).withValues(alpha: 0.55)
        : const Color(0xFFE8F5E9);
    final waBorderColor = isDark
        ? const Color(0xFF25D366).withValues(alpha: 0.6)
        : const Color(0xFF86EFAC);
    final waFgColor = isDark
        ? const Color(0xFF25D366)
        : const Color(0xFF25D366);

    return Tooltip(
      message: _tr(context, 'WhatsApp reminder'),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _sendWhatsAppReminder(context, ref, customer),
          borderRadius: BorderRadius.circular(20),
          child: Ink(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: waBgColor,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: waBorderColor, width: 1.2),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FaIcon(FontAwesomeIcons.whatsapp, size: 16, color: waFgColor),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _sendWhatsAppReminder(
    BuildContext context,
    WidgetRef ref,
    Customer customer,
  ) async {
    final rawPhone = customer.phone.trim();
    var cleanPhone = rawPhone.replaceAll(RegExp(r'[^\d]'), '');
    if (cleanPhone.length < 7 || cleanPhone.length > 15) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _tr(
                context,
                'Please enter a valid phone number for this customer.',
              ),
            ),
            duration: const Duration(seconds: 2),
          ),
        );
      }
      return;
    }

    if (cleanPhone.length == 11 && cleanPhone.startsWith('0')) {
      cleanPhone = '91${cleanPhone.substring(1)}';
    } else if (cleanPhone.length == 10) {
      cleanPhone = '91$cleanPhone';
    }

    final invoiceRepo = ref.read(invoiceRepositoryProvider);
    final db = ref.read(databaseProvider);

    final invoices =
        await (db.select(db.invoices)
              ..where(
                (i) =>
                    i.businessId.equals(businessId) &
                    i.customerId.equals(customer.id) &
                    i.deletedAt.isNull(),
              )
              ..orderBy([(i) => OrderingTerm.asc(i.issuedAt)]))
            .get();

    final eligibleInvoices = <Invoice>[];
    var totalOutstandingPaise = 0;
    var overdueCount = 0;
    var unpaidCount = 0;
    var partiallyPaidCount = 0;

    for (final inv in invoices) {
      final bal = invoiceRepo.balance(inv);
      if (bal > 0) {
        eligibleInvoices.add(inv);
        totalOutstandingPaise += bal;
        final st = invoiceRepo.status(inv);
        if (st == InvoicePaymentStatus.overdue) {
          overdueCount++;
        } else if (st == InvoicePaymentStatus.partiallyPaid) {
          partiallyPaidCount++;
        } else {
          unpaidCount++;
        }
      }
    }

    if (eligibleInvoices.isEmpty) {
      if (context.mounted) {
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(_tr(dialogContext, 'No outstanding invoices')),
            content: Text(
              _tr(dialogContext, 'This customer has no outstanding payments.'),
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(_tr(dialogContext, 'OK')),
              ),
            ],
          ),
        );
      }
      return;
    }

    final business = await (db.select(
      db.businesses,
    )..where((b) => b.id.equals(businessId))).getSingleOrNull();
    final businessName = business?.name.trim().isNotEmpty == true
        ? business!.name.trim()
        : 'OneBill';
    if (!context.mounted) return;
    final customerName = customer.name.trim();

    final buffer = StringBuffer();
    buffer.writeln('${_tr(context, 'Hello')} $customerName! 👋\n');

    final lang = Localizations.localeOf(context).languageCode;
    if (lang == 'hi') {
      buffer.writeln('$businessName की ओर से सादर अभिवादन!\n');
    } else if (lang == 'te') {
      buffer.writeln('$businessName నుండి నమస్కారాలు!\n');
    } else {
      buffer.writeln('Greetings from $businessName!\n');
    }

    buffer.writeln('📋 *${_tr(context, 'YOUR PAYMENT SUMMARY')}*\n');
    buffer.writeln(
      '🧾 ${_tr(context, 'Outstanding Invoices')}: ${eligibleInvoices.length}',
    );
    buffer.writeln(
      '💰 ${_tr(context, 'Total Due')}: ${_rupees(totalOutstandingPaise)}\n',
    );
    buffer.writeln('━━━━━━━━━━━━━━━━\n');

    if (eligibleInvoices.length <= 5) {
      for (var idx = 0; idx < eligibleInvoices.length; idx++) {
        final inv = eligibleInvoices[idx];
        final num = idx + 1;
        final invTotal = invoiceRepo.total(inv);
        final invBal = invoiceRepo.balance(inv);
        final invStatus = invoiceRepo.status(inv);

        String statusLabel;
        String statusEmoji;
        if (invStatus == InvoicePaymentStatus.overdue) {
          statusLabel = _tr(context, 'Overdue');
          statusEmoji = '🔴';
        } else if (invStatus == InvoicePaymentStatus.partiallyPaid) {
          statusLabel = _tr(context, 'Partially Paid');
          statusEmoji = '🟡';
        } else {
          statusLabel = _tr(context, 'Unpaid');
          statusEmoji = '🟠';
        }

        buffer.writeln(
          '*$num. ${_tr(context, 'Invoice')} ${inv.invoiceNumber}*\n',
        );
        buffer.writeln('📅 ${_tr(context, 'Date')}: ${_date(inv.issuedAt)}');
        if (inv.dueAt != null) {
          buffer.writeln(
            '📅 ${_tr(context, 'Due Date')}: ${_date(inv.dueAt!)}',
          );
        }
        buffer.writeln(
          '💵 ${_tr(context, 'Invoice Amount')}: ${_rupees(invTotal)}',
        );
        if (inv.paidPaise > 0) {
          buffer.writeln(
            '✅ ${_tr(context, 'Paid')}: ${_rupees(inv.paidPaise)}',
          );
        }
        buffer.writeln('⏳ ${_tr(context, 'Balance Due')}: ${_rupees(invBal)}');
        buffer.writeln(
          '$statusEmoji ${_tr(context, 'Status')}: $statusLabel\n',
        );
      }
      buffer.writeln('━━━━━━━━━━━━━━━━\n');
      buffer.writeln(
        '💰 *${_tr(context, 'TOTAL DUE')}: ${_rupees(totalOutstandingPaise)}*\n',
      );
    } else {
      buffer.writeln('🔴 ${_tr(context, 'Overdue')}: $overdueCount');
      buffer.writeln('🟠 ${_tr(context, 'Unpaid')}: $unpaidCount');
      buffer.writeln(
        '🟡 ${_tr(context, 'Partially Paid')}: $partiallyPaidCount\n',
      );
      buffer.writeln('━━━━━━━━━━━━━━━━\n');
      buffer.writeln(
        '💰 *${_tr(context, 'TOTAL DUE')}: ${_rupees(totalOutstandingPaise)}*\n',
      );
    }

    buffer.writeln(
      '${_tr(context, 'Kindly settle your outstanding payments at your convenience.')}\n',
    );
    buffer.writeln(
      '${_tr(context, 'If you have already made any payments, please let us know.')}\n',
    );
    buffer.writeln(
      '${_tr(context, 'Thank you for your continued support! 🙏')}\n',
    );
    buffer.writeln('*$businessName*\n');
    buffer.writeln('━━━━━━━━━━━━━━━━\n');
    buffer.writeln('_Generated by OneBill_');

    final messageText = buffer.toString();
    final whatsappUrl =
        'https://wa.me/$cleanPhone?text=${Uri.encodeComponent(messageText)}';
    final uri = Uri.parse(whatsappUrl);

    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else {
        final launched = await launchUrl(
          uri,
          mode: LaunchMode.externalApplication,
        );
        if (!launched) {
          await SharePlus.instance.share(ShareParams(text: messageText));
        }
      }
    } catch (_) {
      try {
        await SharePlus.instance.share(ShareParams(text: messageText));
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(_tr(context, 'Could not open WhatsApp'))),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final liveCustomer =
        ref.watch(customerByIdProvider(customer.id)).valueOrNull ?? customer;
    final invoices = ref.watch(
      customerInvoicesProvider((
        businessId: businessId,
        customerId: liveCustomer.id,
      )),
    );
    final invoiceRepository = ref.read(invoiceRepositoryProvider);
    final outstanding = ref.watch(
      customerOutstandingProvider((
        businessId: businessId,
        customerId: liveCustomer.id,
      )),
    );
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      minChildSize: 0.5,
      builder: (context, controller) => SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            24,
            12,
            24,
            16 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      liveCustomer.name,
                      style: Theme.of(context).textTheme.headlineSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: _tr(context, 'Customer info'),
                    onPressed: () async {
                      final result = await showModalBottomSheet<String>(
                        context: context,
                        builder: (_) => _CustomerInfoSheet(
                          businessId: businessId,
                          customer: liveCustomer,
                          outstanding: outstanding,
                        ),
                      );
                      if (result == 'edit' && context.mounted) {
                        showModalBottomSheet<void>(
                          context: context,
                          isScrollControlled: true,
                          builder: (_) => _EditCustomerSheet(
                            businessId: businessId,
                            customer: liveCustomer,
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.info_outline),
                  ),
                  const SizedBox(width: 4),
                  _buildCallButton(context, liveCustomer),
                  const SizedBox(width: 4),
                  _buildWhatsAppButton(context, ref, liveCustomer),
                  IconButton(
                    tooltip: _tr(context, 'Remove customer'),
                    onPressed: () => _confirmArchive(context, ref),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ],
              ),
              Text(
                _tr(context, 'Invoices'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Expanded(
                child: _CustomerInvoiceList(
                  businessId: businessId,
                  invoices: invoices,
                  invoiceRepository: invoiceRepository,
                  controller: controller,
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton.icon(
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => _CreateInvoiceSheet(
                      businessId: businessId,
                      customerId: customer.id,
                    ),
                  ),
                  icon: const Icon(Icons.add),
                  label: Text(
                    _tr(context, 'Create invoice'),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmArchive(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_tr(context, 'Remove customer?')),
        content: Text(
          _tr(
            context,
            'This safely removes the customer from your active list. Their invoices and payment records remain intact and no data is permanently deleted.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(_tr(context, 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_tr(context, 'Remove')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref
          .read(customerRepositoryProvider)
          .archive(businessId: businessId, customerId: customer.id);
      if (context.mounted) Navigator.pop(context);
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _cleanErrorMessage(
                error,
                _tr(context, 'Could not remove customer'),
              ),
            ),
          ),
        );
      }
    }
  }
}

class _CustomerInfoSheet extends ConsumerWidget {
  const _CustomerInfoSheet({
    required this.businessId,
    required this.customer,
    required this.outstanding,
  });
  final String businessId;
  final Customer customer;
  final AsyncValue<int> outstanding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final liveCustomer =
        ref.watch(customerByIdProvider(customer.id)).valueOrNull ?? customer;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _tr(context, 'Customer information'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _CustomerInfoLine(
                    icon: Icons.phone_outlined,
                    label: _tr(context, 'Mobile'),
                    value: liveCustomer.phone,
                  ),
                ),
                IconButton(
                  tooltip: _tr(context, 'Call customer'),
                  onPressed: () =>
                      _launchCustomerCall(context, liveCustomer.phone),
                  icon: const Icon(Icons.phone_outlined),
                ),
                IconButton(
                  tooltip: _tr(context, 'Copy mobile number'),
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: liveCustomer.phone),
                    );
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(_tr(context, 'Mobile number copied')),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.copy_outlined),
                ),
              ],
            ),
            outstanding.maybeWhen(
              data: (amount) => _CustomerInfoLine(
                icon: Icons.account_balance_wallet_outlined,
                label: _tr(context, 'Due'),
                value: amount == 0 ? _tr(context, 'Clear') : _rupees(amount),
              ),
              orElse: () => const SizedBox.shrink(),
            ),
            if (liveCustomer.email != null) ...[
              const SizedBox(height: 12),
              _CustomerInfoLine(
                icon: Icons.email_outlined,
                label: _tr(context, 'Email'),
                value: liveCustomer.email!,
              ),
            ],
            if (liveCustomer.notes != null) ...[
              const SizedBox(height: 12),
              _CustomerInfoLine(
                icon: Icons.notes_outlined,
                label: _tr(context, 'Notes'),
                value: liveCustomer.notes!,
              ),
            ],
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, 'edit'),
              icon: const Icon(Icons.edit_outlined),
              label: Text(_tr(context, 'Edit customer')),
            ),
          ],
        ),
      ),
    );
  }
}

class _CustomerInvoiceList extends StatefulWidget {
  const _CustomerInvoiceList({
    required this.businessId,
    required this.invoices,
    required this.invoiceRepository,
    required this.controller,
  });
  final String businessId;
  final AsyncValue<List<Invoice>> invoices;
  final InvoiceRepository invoiceRepository;
  final ScrollController controller;

  @override
  State<_CustomerInvoiceList> createState() => _CustomerInvoiceListState();
}

class _CustomerInvoiceListState extends State<_CustomerInvoiceList> {
  final _search = TextEditingController();
  InvoicePaymentStatus? _statusFilter;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.invoices.when(
    loading: () => const Center(child: CircularProgressIndicator()),
    error: (error, _) => Center(
      child: Text(
        'Unable to load invoices.\n$error',
        textAlign: TextAlign.center,
      ),
    ),
    data: (items) {
      if (items.isEmpty) {
        return Center(child: Text(_tr(context, 'No invoices yet.')));
      }
      final query = _search.text.trim().toLowerCase();
      final filtered = items
          .where(
            (invoice) =>
                (query.isEmpty ||
                    invoice.invoiceNumber.toLowerCase().contains(query)) &&
                (_statusFilter == null ||
                    widget.invoiceRepository.status(invoice) == _statusFilter),
          )
          .toList();
      return Column(
        children: [
          TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: _tr(context, 'Search invoices'),
              hintText: _tr(context, 'Invoice number'),
              prefixIcon: const Icon(Icons.search),
              suffixIcon: query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: _tr(context, 'Clear search'),
                      onPressed: () {
                        _search.clear();
                        setState(() {});
                      },
                      icon: const Icon(Icons.clear),
                    ),
            ),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<InvoicePaymentStatus?>(
            initialValue: _statusFilter,
            decoration: InputDecoration(
              labelText: _tr(context, 'Filter by status'),
            ),
            items: [
              DropdownMenuItem<InvoicePaymentStatus?>(
                value: null,
                child: Text(_tr(context, 'All invoices')),
              ),
              DropdownMenuItem(
                value: InvoicePaymentStatus.unpaid,
                child: Text(_tr(context, 'Unpaid')),
              ),
              DropdownMenuItem(
                value: InvoicePaymentStatus.partiallyPaid,
                child: Text(_tr(context, 'Partially paid')),
              ),
              DropdownMenuItem(
                value: InvoicePaymentStatus.overdue,
                child: Text(_tr(context, 'Overdue')),
              ),
              DropdownMenuItem(
                value: InvoicePaymentStatus.paid,
                child: Text(_tr(context, 'Paid')),
              ),
            ],
            onChanged: (value) => setState(() => _statusFilter = value),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: filtered.isEmpty
                ? Center(child: Text(_tr(context, 'No matching invoices.')))
                : ListView.separated(
                    controller: widget.controller,
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, index) {
                      final invoice = filtered[index];
                      return _InvoiceListItem(
                        businessId: widget.businessId,
                        invoice: invoice,
                        invoiceRepository: widget.invoiceRepository,
                        onTap: () => showModalBottomSheet<void>(
                          context: context,
                          isScrollControlled: true,
                          builder: (_) => _InvoiceDetailsSheet(
                            businessId: widget.businessId,
                            invoice: invoice,
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      );
    },
  );
}

class _InvoiceListItem extends ConsumerWidget {
  const _InvoiceListItem({
    required this.businessId,
    required this.invoice,
    required this.invoiceRepository,
    required this.onTap,
  });
  final String businessId;
  final Invoice invoice;
  final InvoiceRepository invoiceRepository;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(invoiceItemsProvider(invoice.id));
    final total = invoiceRepository.total(invoice);
    final balance = invoiceRepository.balance(invoice);
    final status = invoiceRepository.status(invoice);
    final theme = Theme.of(context);

    return Card(
      child: ListTile(
        onTap: onTap,
        leading: CircleAvatar(
          backgroundColor: theme.colorScheme.surfaceContainerHighest,
          foregroundColor: theme.colorScheme.onSurfaceVariant,
          child: const Icon(Icons.receipt_long_rounded, size: 20),
        ),
        title: items.maybeWhen(
          data: (entries) => Text(
            entries.isEmpty
                ? 'Invoice ${invoice.invoiceNumber}'
                : entries.first.description,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          orElse: () => Text(
            'Invoice ${invoice.invoiceNumber}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 3),
            Text(
              '#${invoice.invoiceNumber}  •  ${_date(invoice.issuedAt)}',
              style: TextStyle(
                color: theme.colorScheme.onSurfaceVariant,
                fontSize: 12.5,
              ),
            ),
            const SizedBox(height: 3),
            Row(
              children: [
                Text(
                  '${_tr(context, "Total")}:\u00A0${_rupees(total)}',
                  style: TextStyle(
                    color: theme.colorScheme.onSurface,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  '${_tr(context, "Due")}:\u00A0${_rupees(balance)}',
                  style: TextStyle(
                    color: balance > 0
                        ? theme.colorScheme.error
                        : theme.colorScheme.primary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
        ),
        trailing: _InvoiceStatusBadge(status: status),
      ),
    );
  }
}

class _CustomerInfoLine extends StatelessWidget {
  const _CustomerInfoLine({
    required this.icon,
    required this.label,
    required this.value,
  });
  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Icon(icon, size: 18),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Theme.of(context).textTheme.labelMedium),
            const SizedBox(height: 2),
            SelectableText(value),
          ],
        ),
      ),
    ],
  );
}

