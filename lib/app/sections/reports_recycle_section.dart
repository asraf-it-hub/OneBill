part of '../app.dart';

class _ReportsTab extends ConsumerStatefulWidget {
  const _ReportsTab({
    required this.businessId,
    required this.summary,
    required this.customers,
  });
  final String businessId;
  final AsyncValue<BillingSummary> summary;
  final AsyncValue<List<Customer>> customers;

  @override
  ConsumerState<_ReportsTab> createState() => _ReportsTabState();
}

class _ReportsTabState extends ConsumerState<_ReportsTab> {
  late DateTime _selectedMonth = DateTime(
    DateTime.now().year,
    DateTime.now().month,
  );

  void _shiftMonth(int delta) {
    setState(() {
      _selectedMonth = DateTime(
        _selectedMonth.year,
        _selectedMonth.month + delta,
      );
    });
  }

  Future<void> _exportCsv(
    BuildContext context,
    BillingSummary data,
    int monthIncomePaise,
    int monthExpensePaise,
  ) async {
    final target = _selectedMonth;
    final netPaise = monthIncomePaise - monthExpensePaise;
    final rows = <String>[
      'Metric,Amount (INR)',
      'Total Billed,${(data.totalBilledPaise / 100).toStringAsFixed(2)}',
      'Total Received,${(data.totalReceivedPaise / 100).toStringAsFixed(2)}',
      'Total Pending,${((data.totalBilledPaise - data.totalReceivedPaise) / 100).toStringAsFixed(2)}',
      'Invoices Issued,${data.invoiceCount}',
      'Month (${target.month}/${target.year}) Income,${(monthIncomePaise / 100).toStringAsFixed(2)}',
      'Month (${target.month}/${target.year}) Expenses,${(monthExpensePaise / 100).toStringAsFixed(2)}',
      'Month (${target.month}/${target.year}) Net P&L,${(netPaise / 100).toStringAsFixed(2)}',
    ];
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/OneBill_Report_${target.year}_${target.month.toString().padLeft(2, '0')}.csv',
    );
    await file.writeAsString(rows.join('\n'));
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], text: 'OneBill Business Report'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final summary = widget.summary;
    final customers = widget.customers;
    final businessId = widget.businessId;
    final target = _selectedMonth;
    final now = DateTime.now();
    final isCurrentMonth =
        target.year == now.year && target.month == now.month;
    final payments =
        ref.watch(businessPaymentsProvider(widget.businessId)).valueOrNull ??
        [];
    final ownerIncome =
        ref.watch(incomeEntriesProvider(widget.businessId)).valueOrNull ?? [];
    final expenses =
        ref.watch(expensesProvider(widget.businessId)).valueOrNull ?? [];

    final monthIncomePaise =
        payments
            .where(
              (p) =>
                  p.receivedAt.year == target.year &&
                  p.receivedAt.month == target.month,
            )
            .fold<int>(0, (s, p) => s + p.amountPaise) +
        ownerIncome
            .where(
              (e) =>
                  e.incomeDate.year == target.year &&
                  e.incomeDate.month == target.month,
            )
            .fold<int>(0, (s, e) => s + e.amountPaise);
    final monthExpensePaise = expenses
        .where(
          (e) =>
              e.expenseDate.year == target.year &&
              e.expenseDate.month == target.month,
        )
        .fold<int>(0, (s, e) => s + e.amountPaise);
    final netPaise = monthIncomePaise - monthExpensePaise;

    return ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            _tr(context, 'Reports'),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          if (summary.valueOrNull != null)
            () {
              var exporting = false;
              return StatefulBuilder(
                builder: (btnCtx, setBtnState) {
                  return OutlinedButton.icon(
                    onPressed: exporting
                        ? null
                        : () async {
                            setBtnState(() => exporting = true);
                            try {
                              await _exportCsv(
                                context,
                                summary.valueOrNull!,
                                monthIncomePaise,
                                monthExpensePaise,
                              );
                            } finally {
                              if (btnCtx.mounted) {
                                setBtnState(() => exporting = false);
                              }
                            }
                          },
                    icon: exporting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download_outlined, size: 18),
                    label: Text(_tr(context, 'Export CSV')),
                  );
                },
              );
            }(),
        ],
      ),
      const SizedBox(height: 8),
      Text(_tr(context, 'A quick view of your business performance.')),
      const SizedBox(height: 16),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      '${_tr(context, 'Monthly P&L')} · ${DateFormat.yMMMM(Localizations.localeOf(context).toLanguageTag()).format(target)}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_left),
                    onPressed: () => _shiftMonth(-1),
                    visualDensity: VisualDensity.compact,
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right),
                    onPressed: isCurrentMonth ? null : () => _shiftMonth(1),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(_tr(context, 'Income')),
                  Text(
                    _rupees(monthIncomePaise),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(_tr(context, 'Expenses')),
                  Text(
                    _rupees(monthExpensePaise),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              const Divider(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _tr(context, 'Net Profit / Loss'),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    _rupees(netPaise),
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: netPaise >= 0
                          ? Colors.green.shade700
                          : Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      summary.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Text(
          _cleanErrorMessage(error, _tr(context, 'Unable to load report')),
        ),
        data: (data) => Column(
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _tr(context, 'Collections'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    LinearProgressIndicator(
                      value: data.totalBilledPaise == 0
                          ? 0
                          : (data.totalReceivedPaise / data.totalBilledPaise)
                                .clamp(0.0, 1.0),
                      minHeight: 10,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _tr(context, '{collected} collected of {billed} billed')
                          .replaceAll(
                            '{collected}',
                            _rupees(data.totalReceivedPaise),
                          )
                          .replaceAll(
                            '{billed}',
                            _rupees(data.totalBilledPaise),
                          ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.receipt_long_outlined),
                    title: Text(_tr(context, 'Invoices issued')),
                    trailing: Text('${data.invoiceCount}'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.warning_amber_outlined),
                    title: Text(_tr(context, 'Overdue invoices')),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('${data.overdueInvoiceCount}'),
                        if (data.overdueInvoiceCount > 0) ...[
                          const SizedBox(width: 4),
                          const Icon(Icons.chevron_right, size: 20),
                        ],
                      ],
                    ),
                    onTap: data.overdueInvoiceCount > 0
                        ? () => showModalBottomSheet<void>(
                            context: context,
                            isScrollControlled: true,
                            builder: (_) =>
                                _OverdueInvoicesSheet(businessId: businessId),
                          )
                        : null,
                  ),
                  ListTile(
                    leading: const Icon(Icons.account_balance_wallet_outlined),
                    title: Text(_tr(context, 'Due')),
                    trailing: Text(_rupees(data.totalOutstandingPaise)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      customers.when(
        data: (items) => Card(
          child: ListTile(
            leading: const Icon(Icons.people_outline),
            title: Text(_tr(context, 'Active customers')),
            trailing: Text('${items.length}'),
          ),
        ),
        loading: () => const SizedBox.shrink(),
        error: (_, _) => const SizedBox.shrink(),
      ),
    ],
  );
  }
}

String _syncOperationStatusText(BuildContext context, String status) {
  if (status == 'synced') return _tr(context, 'Backed up to cloud');
  if (status == 'pending') {
    return _tr(context, 'Saved on this phone · Waiting for cloud backup');
  }
  if (status.startsWith('failed_permanent:')) {
    return _tr(context, 'Saved on this phone · Needs review');
  }
  if (status.startsWith('failed:')) {
    return _tr(context, 'Saved on this phone · Cloud backup will retry');
  }
  return status;
}

String _syncOperationName(BuildContext context, String operationType) {
  final labels = <String, String>{
    'InvoiceCreated': 'Invoice',
    'InvoiceUpdated': 'Invoice',
    'InvoiceVoided': 'Invoice',
    'PaymentRecorded': 'Payment',
    'PaymentReversed': 'Payment reversal',
    'CustomerCreated': 'Customer',
    'CustomerUpdated': 'Customer',
    'CustomerArchived': 'Customer archive',
    'IncomeCreated': 'Income entry',
    'ExpenseCreated': 'Expense entry',
    'BusinessCreated': 'Business setup',
    'BusinessUpdated': 'Business details',
    'BusinessProfileUpdated': 'Business details',
    'PaperReceiptCreated': 'Paper receipt',
    'PaperReceiptDeleted': 'Paper receipt removal',
  };
  return _tr(context, labels[operationType] ?? 'Business change');
}

class _DiagnosticsSheet extends ConsumerWidget {
  const _DiagnosticsSheet({required this.accountId});
  final String accountId;

  Future<({LocalSession? session, int pending, int failed, int permanent})>
  _load(WidgetRef ref) async {
    final db = ref.read(databaseProvider);
    final session =
        await (db.select(db.localSessions)
              ..where((row) => row.accountId.equals(accountId))
              ..orderBy([(row) => OrderingTerm.desc(row.updatedAt)])
              ..limit(1))
            .getSingleOrNull();
    final businesses = await (db.select(
      db.businesses,
    )..where((row) => row.accountId.equals(accountId))).get();
    final businessIds = businesses.map((business) => business.id).toList();
    if (businessIds.isEmpty) {
      return (session: session, pending: 0, failed: 0, permanent: 0);
    }
    final operations = await (db.select(
      db.syncOperations,
    )..where((operation) => operation.businessId.isIn(businessIds))).get();
    return (
      session: session,
      pending: operations.where((op) => op.status == 'pending').length,
      failed: operations.where((op) => op.status.startsWith('failed:')).length,
      permanent: operations
          .where((op) => op.status.startsWith('failed_permanent:'))
          .length,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 28),
        child: FutureBuilder<PackageInfo>(
          future: PackageInfo.fromPlatform(),
          builder: (context, packageSnapshot) {
            final packageInfo = packageSnapshot.data;
            return FutureBuilder<
              ({LocalSession? session, int pending, int failed, int permanent})
            >(
              future: _load(ref),
              builder: (context, dataSnapshot) {
                final data = dataSnapshot.data;
                final timestamp = data?.session?.lastSuccessfulSyncAt;
                final formattedTime = timestamp == null
                    ? _tr(context, 'Never completed')
                    : DateFormat.yMMMd(
                        Localizations.localeOf(context).toLanguageTag(),
                      ).add_jm().format(timestamp.toLocal());
                final maskedAccountId = accountId.length > 10
                    ? '${accountId.substring(0, 6)}...${accountId.substring(accountId.length - 4)}'
                    : accountId;
                final envLabel = AppEnvironment.cloudConfigured
                    ? _tr(context, 'Cloud Sync')
                    : _tr(context, 'Offline Only');
                return SingleChildScrollView(
                  child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.support_agent_outlined,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _tr(context, 'Help & Diagnostics'),
                            style: theme.textTheme.titleLarge,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Card(
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          children: [
                            _diagnosticRow(
                              context,
                              _tr(context, 'App version'),
                              packageInfo == null
                                  ? '1.0.0+12016'
                                  : '${packageInfo.version}+${packageInfo.buildNumber}',
                            ),
                            _diagnosticRow(
                              context,
                              _tr(context, 'Account ID'),
                              maskedAccountId,
                            ),
                            _diagnosticRow(
                              context,
                              _tr(context, 'Environment'),
                              envLabel,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _diagnosticRow(
                      context,
                      _tr(context, 'Last successful backup'),
                      formattedTime,
                    ),
                    _diagnosticRow(
                      context,
                      _tr(context, 'Pending changes'),
                      '${data?.pending ?? 0}',
                    ),
                    _diagnosticRow(
                      context,
                      _tr(context, 'Failed changes'),
                      '${data?.failed ?? 0}',
                    ),
                    _diagnosticRow(
                      context,
                      _tr(context, 'Permanent failures'),
                      '${data?.permanent ?? 0}',
                    ),
                    const SizedBox(height: 16),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final uri = Uri(
                          scheme: 'mailto',
                          path: 'onebill.support@gmail.com',
                          queryParameters: {
                            'subject': 'OneBill support request',
                            'body':
                                'Account ID: $accountId\nApp: ${packageInfo?.version ?? '1.0.0'}',
                          },
                        );
                        await launchUrl(uri);
                      },
                      icon: const Icon(Icons.email_outlined),
                      label: Text(_tr(context, 'Contact OneBill support')),
                    ),
                  ],
                ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _diagnosticRow(BuildContext context, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(label)),
          const SizedBox(width: 16),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _SyncQueueSheet extends ConsumerWidget {
  const _SyncQueueSheet({required this.businessId});
  final String businessId;

  Future<LocalSession?> _loadSession(WidgetRef ref) async {
    final db = ref.read(databaseProvider);
    final business = await (db.select(
      db.businesses,
    )..where((row) => row.id.equals(businessId))).getSingleOrNull();
    if (business == null) return null;
    return (db.select(db.localSessions)
          ..where((row) => row.accountId.equals(business.accountId))
          ..orderBy([(row) => OrderingTerm.desc(row.updatedAt)])
          ..limit(1))
        .getSingleOrNull();
  }

  Future<void> _retry(BuildContext context, WidgetRef ref, String id) async {
    await (ref
            .read(databaseProvider)
            .update(ref.read(databaseProvider).syncOperations)
          ..where((operation) => operation.id.equals(id)))
        .write(
          const SyncOperationsCompanion(
            status: Value('pending'),
            attemptCount: Value(0),
          ),
        );
    // Requeueing and starting the worker are one user action. This avoids
    // making the user wait for the next periodic sync tick.
    await ref.read(syncWorkerProvider).syncBusiness(businessId);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_tr(context, 'Sync operation queued for retry')),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final operations = ref.watch(syncOperationsProvider(businessId));
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
        child: operations.when(
          loading: () => const SizedBox(
            height: 180,
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (error, _) => Text(
            '${_tr(context, 'Unable to load sync queue')}: ${_cleanErrorMessage(error, _tr(context, 'Something went wrong'))}',
          ),
          data: (items) {
            // Completed operations are retained for the Activity history, but
            // they are not part of the actionable backup queue. Showing them
            // here made an old invoice look like it was uploading again on
            // every app open.
            final queueItems = items
                .where((operation) => operation.status != 'synced')
                .toList();
            return SizedBox(
              height: MediaQuery.sizeOf(context).height * 0.65,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _tr(context, 'Cloud Backup Status'),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(_tr(context, 'Cloud backup status is shown below.')),
                  const SizedBox(height: 8),
                  FutureBuilder<LocalSession?>(
                    future: _loadSession(ref),
                    builder: (context, snapshot) {
                      final timestamp = snapshot.data?.lastSuccessfulSyncAt;
                      final formatted = timestamp == null
                          ? _tr(context, 'Never completed')
                          : DateFormat.yMMMd(
                              Localizations.localeOf(context).toLanguageTag(),
                            ).add_jm().format(timestamp.toLocal());
                      final pending = queueItems
                          .where((op) => op.status == 'pending')
                          .length;
                      return Text(
                        '${_tr(context, 'Last successful backup')}: $formatted${pending > 0 ? ' · ${_tr(context, 'Backup pending')}' : ''}',
                        style: Theme.of(context).textTheme.bodySmall,
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  Expanded(
                    child: queueItems.isEmpty
                        ? Center(
                            child: Text(
                              _tr(context, 'All changes are backed up'),
                            ),
                          )
                        : ListView.builder(
                            itemCount: queueItems.length,
                            itemBuilder: (_, index) {
                              final operation = queueItems[index];
                              return ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(
                                  operation.status.startsWith(
                                        'failed_permanent:',
                                      )
                                      ? Icons.warning_amber_outlined
                                      : operation.status.startsWith('failed')
                                      ? Icons.error_outline
                                      : Icons.schedule_outlined,
                                ),
                                title: Text(
                                  _syncOperationName(
                                    context,
                                    operation.operationType,
                                  ),
                                ),
                                subtitle: Text(
                                  _syncOperationStatusText(
                                    context,
                                    operation.status,
                                  ),
                                ),
                                trailing: operation.status.startsWith('failed')
                                    ? TextButton(
                                        onPressed: () =>
                                            _retry(context, ref, operation.id),
                                        child: Text(
                                          operation.status.startsWith(
                                                'failed_permanent:',
                                              )
                                              ? _tr(context, 'Review and retry')
                                              : _tr(context, 'Retry'),
                                        ),
                                      )
                                    : null,
                              );
                            },
                          ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.label,
    required this.value,
    required this.icon,
    this.onTap,
  });
  final String label;
  final String value;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Card(
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: Theme.of(context).colorScheme.primary,
                ),
                if (onTap != null)
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 16,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                maxLines: 1,
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              _tr(context, label),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

