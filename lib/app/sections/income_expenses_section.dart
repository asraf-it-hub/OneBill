part of '../app.dart';

class _IncomeTab extends ConsumerStatefulWidget {
  const _IncomeTab({required this.businessId});
  final String businessId;
  @override
  ConsumerState<_IncomeTab> createState() => _IncomeTabState();
}

class _IncomeTabState extends ConsumerState<_IncomeTab> {
  final search = TextEditingController();
  String _filterSource = 'all';

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final paymentsAsync = ref.watch(
      businessPaymentsProvider(widget.businessId),
    );
    final ownerIncomeAsync = ref.watch(
      incomeEntriesProvider(widget.businessId),
    );

    if (paymentsAsync.isLoading || ownerIncomeAsync.isLoading) {
      return const _SkeletonListLoader();
    }
    if (paymentsAsync.hasError) {
      return Center(
        child: Text(
          _cleanErrorMessage(
            paymentsAsync.error!,
            _tr(context, 'Unable to load customer payments.'),
          ),
        ),
      );
    }
    if (ownerIncomeAsync.hasError) {
      return Center(
        child: Text(
          _cleanErrorMessage(
            ownerIncomeAsync.error!,
            _tr(context, 'Unable to load owner income entries.'),
          ),
        ),
      );
    }

    final customerPayments = paymentsAsync.valueOrNull ?? [];
    final ownerEntries = ownerIncomeAsync.valueOrNull ?? [];

    final customerTotal = customerPayments.fold<int>(
      0,
      (s, e) => s + e.amountPaise,
    );
    final ownerTotal = ownerEntries.fold<int>(0, (s, e) => s + e.amountPaise);
    final grandTotal = customerTotal + ownerTotal;

    final allCombined = <_CombinedIncomeItem>[
      ...customerPayments.map(_CombinedIncomeItem.fromPayment),
      ...ownerEntries.map(_CombinedIncomeItem.fromOwnerEntry),
    ]..sort((a, b) => b.date.compareTo(a.date));

    final query = search.text.trim().toLowerCase();
    final sourceFiltered = allCombined.where((item) {
      if (_filterSource == 'customer' &&
          item.sourceType != _IncomeSourceType.customer) {
        return false;
      }
      if (_filterSource == 'owner' &&
          item.sourceType != _IncomeSourceType.owner) {
        return false;
      }
      return true;
    }).toList();

    final filtered = query.isEmpty
        ? sourceFiltered
        : sourceFiltered.where((item) {
            final amountStr = _rupees(item.amountPaise).toLowerCase();
            final dateStr = _date(item.date).toLowerCase();
            if (item.sourceType == _IncomeSourceType.customer) {
              final p = item.payment!;
              return p.method.toLowerCase().contains(query) ||
                  (p.note ?? '').toLowerCase().contains(query) ||
                  amountStr.contains(query) ||
                  dateStr.contains(query);
            } else {
              final o = item.ownerEntry!;
              return (o.description ?? '').toLowerCase().contains(query) ||
                  amountStr.contains(query) ||
                  dateStr.contains(query);
            }
          }).toList();

    final months = <DateTime, List<_CombinedIncomeItem>>{};
    for (final item in filtered) {
      final monthKey = DateTime(item.date.year, item.date.month);
      (months[monthKey] ??= []).add(item);
    }
    final sortedMonths = months.entries.toList()
      ..sort((a, b) => b.key.compareTo(a.key));

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          _tr(context, 'Income'),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        Text(_tr(context, 'Track customer payments and manual owner entries.')),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: _MetricCard(
                label: _tr(context, 'Customer'),
                value: _rupees(customerTotal),
                icon: Icons.people_outline,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _MetricCard(
                label: _tr(context, 'Owner added'),
                value: _rupees(ownerTotal),
                icon: Icons.person_add_alt_1_outlined,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _MetricCard(
                label: _tr(context, 'Total income'),
                value: _rupees(grandTotal),
                icon: Icons.trending_up_outlined,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _buildFilterChip(
                context: context,
                key: 'all',
                label: _tr(context, 'All'),
                count: allCombined.length,
                icon: Icons.all_inbox_outlined,
              ),
              const SizedBox(width: 8),
              _buildFilterChip(
                context: context,
                key: 'customer',
                label: _tr(context, 'Customer'),
                count: customerPayments.length,
                icon: Icons.people_outline,
              ),
              const SizedBox(width: 8),
              _buildFilterChip(
                context: context,
                key: 'owner',
                label: _tr(context, 'Owner Added'),
                count: ownerEntries.length,
                icon: Icons.person_add_alt_1_outlined,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: search,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            labelText: _tr(context, 'Search income records'),
            suffixIcon: search.text.isEmpty
                ? null
                : IconButton(
                    tooltip: _tr(context, 'Clear'),
                    onPressed: () {
                      search.clear();
                      setState(() {});
                    },
                    icon: const Icon(Icons.clear),
                  ),
          ),
        ),
        const SizedBox(height: 16),
        if (months.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Text(
                  _filterSource == 'owner'
                      ? _tr(
                          context,
                          'No manual owner income entries added yet. Tap "+ Add Income" above to add one.',
                        )
                      : _filterSource == 'customer'
                      ? _tr(context, 'No customer payments recorded yet.')
                      : _tr(context, 'No income records found.'),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
        ...sortedMonths.map((entry) {
          final monthTotal = entry.value.fold<int>(
            0,
            (s, e) => s + e.amountPaise,
          );
          final custCount = entry.value
              .where((e) => e.sourceType == _IncomeSourceType.customer)
              .length;
          final ownerCount = entry.value
              .where((e) => e.sourceType == _IncomeSourceType.owner)
              .length;
          return Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              title: Text(_monthLabel(entry.key)),
              subtitle: Text(
                '${_rupees(monthTotal)} • $custCount ${_tr(context, 'Customer')} • $ownerCount ${_tr(context, 'Owner added')}',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => _IncomeMonthSheet(
                  businessId: widget.businessId,
                  month: entry.key,
                  items: entry.value,
                ),
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildFilterChip({
    required BuildContext context,
    required String key,
    required String label,
    required int count,
    required IconData icon,
  }) {
    final theme = Theme.of(context);
    final isSelected = _filterSource == key;
    final primary = theme.colorScheme.primary;
    final onPrimary = theme.colorScheme.onPrimary;
    final containerColor = theme.colorScheme.surfaceContainerHighest;
    final onSurface = theme.colorScheme.onSurface;

    return ChoiceChip(
      avatar: Icon(icon, size: 18, color: isSelected ? onPrimary : primary),
      label: Text(
        '$label ($count)',
        style: TextStyle(
          fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
          color: isSelected ? onPrimary : onSurface,
          fontSize: 13,
        ),
      ),
      selected: isSelected,
      selectedColor: primary,
      backgroundColor: containerColor,
      showCheckmark: false,
      side: BorderSide(
        color: isSelected
            ? primary
            : theme.colorScheme.outline.withValues(alpha: 0.3),
      ),
      onSelected: (_) => setState(() => _filterSource = key),
    );
  }
}

class _IncomeMonthSheet extends StatelessWidget {
  const _IncomeMonthSheet({
    required this.businessId,
    required this.month,
    required this.items,
  });
  final String businessId;
  final DateTime month;
  final List<_CombinedIncomeItem> items;

  @override
  Widget build(BuildContext context) {
    final days = <DateTime, List<_CombinedIncomeItem>>{};
    for (final item in items) {
      final day = DateTime(item.date.year, item.date.month, item.date.day);
      (days[day] ??= []).add(item);
    }
    final total = items.fold<int>(0, (sum, item) => sum + item.amountPaise);

    return SafeArea(
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: .8,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        builder: (context, controller) {
          final theme = Theme.of(context);
          return ListView(
            controller: controller,
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _monthLabel(month),
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${_tr(context, 'Total income')}: ${_rupees(total)}',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer.withValues(
                          alpha: 0.5,
                        ),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${items.length} ${items.length == 1 ? _tr(context, 'Entry') : _tr(context, 'Entries')}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              ...days.entries.map((entry) {
                final dayTotal = entry.value.fold<int>(
                  0,
                  (sum, item) => sum + item.amountPaise,
                );
                return Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: theme.colorScheme.outlineVariant.withValues(
                        alpha: 0.6,
                      ),
                    ),
                  ),
                  child: Theme(
                    data: theme.copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      initiallyExpanded: false,
                      tilePadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      childrenPadding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
                      title: Text(
                        _date(entry.key),
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                      subtitle: Text(
                        '${_tr(context, 'Day Total')}: ${_rupees(dayTotal)} • ${entry.value.length} ${entry.value.length == 1 ? _tr(context, 'entry') : _tr(context, 'entries')}',
                        style: TextStyle(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontSize: 13,
                        ),
                      ),
                      children: entry.value.map((item) {
                        final isCust =
                            item.sourceType == _IncomeSourceType.customer;
                        final p = item.payment;
                        final o = item.ownerEntry;
                        final method = isCust
                            ? _formatTitleCase(p?.method ?? 'Cash')
                            : _tr(context, 'Owner Entry');
                        final note = isCust ? p?.note : o?.description;
                        final timeStr = TimeOfDay.fromDateTime(
                          item.date,
                        ).format(context);

                        return Container(
                          margin: const EdgeInsets.only(top: 8),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surfaceContainerHighest
                                .withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: theme.colorScheme.outlineVariant
                                  .withValues(alpha: 0.4),
                            ),
                          ),
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => _showIncomeDetailSheet(
                                context,
                                businessId: businessId,
                                item: item,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                child: Row(
                                  children: [
                                    CircleAvatar(
                                      radius: 18,
                                      backgroundColor: isCust
                                          ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.15)
                                          : theme.colorScheme.primary
                                                .withValues(alpha: 0.15),
                                      child: Icon(
                                        isCust
                                            ? Icons.receipt_long_outlined
                                            : Icons.person_add_alt_1_outlined,
                                        color: isCust
                                            ? Theme.of(context).colorScheme.primary
                                            : theme.colorScheme.primary,
                                        size: 18,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  isCust
                                                      ? _tr(
                                                          context,
                                                          'Customer Payment',
                                                        )
                                                      : _tr(
                                                          context,
                                                          'Owner Entry',
                                                        ),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w600,
                                                    fontSize: 13.5,
                                                  ),
                                                ),
                                              ),
                                              if (isCust) ...[
                                                const SizedBox(width: 6),
                                                Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 6,
                                                        vertical: 1.5,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: Theme.of(context).colorScheme.primary
                                                        .withValues(
                                                          alpha: 0.12,
                                                        ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          6,
                                                        ),
                                                  ),
                                                  child: Text(
                                                    method,
                                                    style: TextStyle(
                                                      color: Theme.of(context).colorScheme.primary,
                                                      fontSize: 10.5,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            note != null &&
                                                    note.trim().isNotEmpty
                                                ? '$timeStr • ${_formatTitleCase(note.trim())}'
                                                : timeStr,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: theme
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '+ ${_rupees(item.amountPaise)}',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: isCust
                                            ? Theme.of(context).colorScheme.primary
                                            : theme.colorScheme.primary,
                                        fontSize: 14.5,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Icon(
                                      Icons.chevron_right,
                                      size: 16,
                                      color: theme.colorScheme.outline,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                );
              }),
            ],
          );
        },
      ),
    );
  }
}

String _formatTitleCase(String text) {
  if (text.trim().isEmpty) return text;
  return text
      .trim()
      .split(' ')
      .map((word) {
        if (word.isEmpty) return word;
        return word[0].toUpperCase() + word.substring(1).toLowerCase();
      })
      .join(' ');
}

void _showIncomeDetailSheet(
  BuildContext context, {
  required String businessId,
  required _CombinedIncomeItem item,
}) {
  final isCustomer = item.sourceType == _IncomeSourceType.customer;
  final p = item.payment;
  final o = item.ownerEntry;

  final title = isCustomer
      ? '${_tr(context, 'Customer Payment')}${p?.method != null ? ' (${_formatTitleCase(p!.method)})' : ''}'
      : (o?.description != null && o!.description!.trim().isNotEmpty)
      ? _formatTitleCase(o.description!)
      : _tr(context, 'Owner Entry');

  final formattedDate =
      '${_date(item.date)} at ${TimeOfDay.fromDateTime(item.date).format(context)}';
  final note = isCustomer ? p?.note : o?.description;

  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) {
      final theme = Theme.of(ctx);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: isCustomer
                        ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.15)
                        : theme.primaryColor.withValues(alpha: 0.15),
                    radius: 22,
                    child: Icon(
                      isCustomer
                          ? Icons.receipt_long_outlined
                          : Icons.person_add_alt_1_outlined,
                      color: isCustomer ? Theme.of(context).colorScheme.primary : theme.primaryColor,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: isCustomer
                                ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.12)
                                : theme.primaryColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            isCustomer
                                ? _tr(context, 'Customer Payment')
                                : _tr(context, 'Owner Entry'),
                            style: TextStyle(
                              color: isCustomer
                                  ? Theme.of(context).colorScheme.primary
                                  : theme.primaryColor,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Card(
                elevation: 0,
                color: theme.colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.4,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.6,
                    ),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            _tr(context, 'Amount Received'),
                            style: TextStyle(
                              color: theme.colorScheme.onSurfaceVariant,
                              fontSize: 13,
                            ),
                          ),
                          Text(
                            '+ ${_rupees(item.amountPaise)}',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: isCustomer
                                  ? Theme.of(context).colorScheme.primary
                                  : theme.primaryColor,
                            ),
                          ),
                        ],
                      ),
                      const Divider(height: 20),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            _tr(context, 'Date & Time'),
                            style: TextStyle(
                              color: theme.colorScheme.onSurfaceVariant,
                              fontSize: 13,
                            ),
                          ),
                          Text(
                            formattedDate,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                      if (isCustomer && p?.method != null) ...[
                        const Divider(height: 20),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              _tr(context, 'Payment Method'),
                              style: TextStyle(
                                color: theme.colorScheme.onSurfaceVariant,
                                fontSize: 13,
                              ),
                            ),
                            Text(
                              _formatTitleCase(p!.method),
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                _tr(context, 'Description / Notes'),
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 13.5,
                ),
              ),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.cardColor,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.6,
                    ),
                  ),
                ),
                child: Text(
                  (note != null && note.trim().isNotEmpty)
                      ? _formatTitleCase(note.trim())
                      : (isCustomer
                            ? _tr(
                                context,
                                'Payment received for customer invoice.',
                              )
                            : _tr(context, 'Manual income recorded by owner.')),
                  style: const TextStyle(fontSize: 13.5, height: 1.4),
                ),
              ),
              const SizedBox(height: 24),
              if (!isCustomer && o != null) ...[
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          showModalBottomSheet<void>(
                            context: context,
                            isScrollControlled: true,
                            builder: (_) => _IncomeEditor(
                              businessId: businessId,
                              income: o,
                            ),
                          );
                        },
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: Text(_tr(context, 'Edit Entry')),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: Text(_tr(context, 'Close')),
                      ),
                    ),
                  ],
                ),
              ] else ...[
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text(_tr(context, 'Close')),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
}

class _IncomeEditor extends ConsumerStatefulWidget {
  const _IncomeEditor({required this.businessId, this.income});
  final String businessId;
  final IncomeEntry? income;
  @override
  ConsumerState<_IncomeEditor> createState() => _IncomeEditorState();
}

class _IncomeEditorState extends ConsumerState<_IncomeEditor> {
  late final TextEditingController amount, description;
  late DateTime date;
  bool saving = false;
  late String _initialAmount;
  late String _initialDescription;
  late DateTime _initialDate;

  @override
  void initState() {
    super.initState();
    amount = TextEditingController(
      text: widget.income == null
          ? ''
          : (widget.income!.amountPaise / 100).toStringAsFixed(2),
    );
    description = TextEditingController(text: widget.income?.description ?? '');
    date = widget.income?.incomeDate ?? DateTime.now();
    _initialAmount = amount.text;
    _initialDescription = description.text;
    _initialDate = date;
  }

  @override
  void dispose() {
    amount.dispose();
    description.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final paise = _parseOptionalRupees(amount.text);
    if (paise <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_tr(context, 'Enter an amount greater than zero.')),
        ),
      );
      return;
    }
    setState(() => saving = true);
    try {
      final repo = ref.read(incomeRepositoryProvider);
      if (widget.income == null) {
        await repo.add(
          businessId: widget.businessId,
          amountPaise: paise,
          description: description.text,
          incomeDate: date,
        );
      } else {
        await repo.update(
          businessId: widget.businessId,
          id: widget.income!.id,
          amountPaise: paise,
          description: description.text,
          incomeDate: date,
        );
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _cleanErrorMessage(e, _tr(context, 'Failed to save income')),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> delete() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_tr(context, 'Delete income entry?')),
        content: Text(
          _tr(
            context,
            'Are you sure you want to delete this manual income entry?',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(_tr(context, 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: Text(_tr(context, 'Delete')),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    setState(() => saving = true);
    try {
      await ref
          .read(incomeRepositoryProvider)
          .delete(businessId: widget.businessId, id: widget.income!.id);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _cleanErrorMessage(e, _tr(context, 'Failed to delete income')),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  bool get _isDirty =>
      amount.text != _initialAmount ||
      description.text != _initialDescription ||
      date != _initialDate;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_isDirty && !saving,
    onPopInvokedWithResult: (didPop, result) async {
      if (didPop || saving) return;
      final discard = await _showDiscardChangesDialog(context);
      if (discard && context.mounted) {
        Navigator.pop(context);
      }
    },
    child: SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          24,
          24,
          24,
          24 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            Text(
              widget.income == null
                  ? _tr(context, 'Add income')
                  : _tr(context, 'Edit income'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: _tr(context, 'Amount (₹)'),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: description,
              decoration: InputDecoration(
                labelText: _tr(context, 'Description (optional)'),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(_tr(context, 'Income date')),
              subtitle: Text(_date(date)),
              onTap: saving
                  ? null
                  : () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: date,
                        firstDate: DateTime(2000),
                        lastDate: DateTime.now(),
                      );
                      if (picked != null && mounted) {
                        setState(() => date = picked);
                      }
                    },
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                if (widget.income != null)
                  OutlinedButton.icon(
                    onPressed: saving ? null : delete,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.red,
                    ),
                    icon: const Icon(Icons.delete_outline),
                    label: Text(_tr(context, 'Delete')),
                  ),
                if (widget.income != null) const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: saving ? null : save,
                    child: Text(
                      saving
                          ? _tr(context, 'Saving...')
                          : (widget.income == null
                                ? _tr(context, 'Save income')
                                : _tr(context, 'Update income')),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class _ExpensesTab extends ConsumerStatefulWidget {
  const _ExpensesTab({required this.businessId});
  final String businessId;
  @override
  ConsumerState<_ExpensesTab> createState() => _ExpensesTabState();
}

class _ExpensesTabState extends ConsumerState<_ExpensesTab> {
  final search = TextEditingController();
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ref
      .watch(expensesProvider(widget.businessId))
      .when(
        loading: () => const _SkeletonListLoader(),
        error: (e, _) => Center(child: Text('Unable to load expenses.\n$e')),
        data: (all) {
          final q = search.text.toLowerCase().trim();
          final list = q.isEmpty
              ? all
              : all
                    .where(
                      (e) =>
                          e.category.toLowerCase().contains(q) ||
                          (e.description ?? '').toLowerCase().contains(q) ||
                          (e.amountPaise ~/ 100).toString().contains(q) ||
                          (e.amountPaise / 100)
                              .toStringAsFixed(2)
                              .contains(q) ||
                          e.amountPaise.toString().contains(q),
                    )
                    .toList();
          final total = all.fold<int>(0, (s, e) => s + e.amountPaise);
          final now = DateTime.now();
          final month = all
              .where(
                (e) =>
                    e.expenseDate.year == now.year &&
                    e.expenseDate.month == now.month,
              )
              .fold<int>(0, (s, e) => s + e.amountPaise);
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                _tr(context, 'Expenses'),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              Text(_tr(context, 'Track your business spending.')),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: _MetricCard(
                      label: 'This month',
                      value: _rupees(month),
                      icon: Icons.calendar_month_outlined,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _MetricCard(
                      label: 'Total',
                      value: _rupees(total),
                      icon: Icons.account_balance_wallet_outlined,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                controller: search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  labelText: _tr(context, 'Search expenses'),
                  suffixIcon: search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: _tr(context, 'Clear'),
                          onPressed: () {
                            search.clear();
                            setState(() {});
                          },
                          icon: const Icon(Icons.clear),
                        ),
                ),
              ),
              const SizedBox(height: 12),
              if (list.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: Text(_tr(context, 'No expenses recorded yet.')),
                    ),
                  ),
                )
              else
                ...list.map(
                  (expense) => Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      title: Text(_rupees(expense.amountPaise)),
                      subtitle: Text(
                        '${expense.category}${expense.description == null ? '' : ' • ${expense.description}'}\n${_date(expense.expenseDate)}',
                      ),
                      trailing: PopupMenuButton<String>(
                        onSelected: (value) async {
                          if (value == 'edit') {
                            await showModalBottomSheet<void>(
                              context: context,
                              isScrollControlled: true,
                              builder: (_) => _ExpenseEditor(
                                businessId: widget.businessId,
                                expense: expense,
                              ),
                            );
                          } else {
                            final ok = await showDialog<bool>(
                              context: context,
                              builder: (d) => AlertDialog(
                                title: Text(_tr(context, 'Delete expense?')),
                                content: Text(
                                  _tr(context, 'This action cannot be undone.'),
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(d, false),
                                    child: Text(_tr(context, 'Cancel')),
                                  ),
                                  FilledButton(
                                    onPressed: () => Navigator.pop(d, true),
                                    child: Text(_tr(context, 'Delete')),
                                  ),
                                ],
                              ),
                            );
                            if (ok == true) {
                              await ref
                                  .read(expenseRepositoryProvider)
                                  .delete(
                                    businessId: widget.businessId,
                                    id: expense.id,
                                  );
                            }
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'edit',
                            child: Text(_tr(context, 'Edit')),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: Text(_tr(context, 'Delete')),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      );
}

class _ExpenseEditor extends ConsumerStatefulWidget {
  const _ExpenseEditor({required this.businessId, this.expense});
  final String businessId;
  final Expense? expense;
  @override
  ConsumerState<_ExpenseEditor> createState() => _ExpenseEditorState();
}

class _ExpenseEditorState extends ConsumerState<_ExpenseEditor> {
  late final TextEditingController amount, category, description;
  late DateTime date;
  bool saving = false;
  String? _amountError;
  String? _categoryError;
  late String _initialAmount;
  late String _initialCategory;
  late String _initialDescription;
  late DateTime _initialDate;

  @override
  void initState() {
    super.initState();
    amount = TextEditingController(
      text: widget.expense == null
          ? ''
          : (widget.expense!.amountPaise / 100).toStringAsFixed(2),
    );
    category = TextEditingController(text: widget.expense?.category ?? '');
    description = TextEditingController(
      text: widget.expense?.description ?? '',
    );
    date = widget.expense?.expenseDate ?? DateTime.now();
    _initialAmount = amount.text;
    _initialCategory = category.text;
    _initialDescription = description.text;
    _initialDate = date;
  }

  @override
  void dispose() {
    amount.dispose();
    category.dispose();
    description.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final value = _parseOptionalRupees(amount.text);
    final hasAmountError = value <= 0;
    final hasCategoryError = category.text.trim().isEmpty;

    if (hasAmountError || hasCategoryError) {
      setState(() {
        _amountError = hasAmountError
            ? (amount.text.trim().isEmpty
                  ? _tr(context, 'Amount is required')
                  : _tr(context, 'Enter a valid amount and category.'))
            : null;
        _categoryError = hasCategoryError
            ? _tr(context, 'Category is required')
            : null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _tr(
              context,
              'Please fill all mandatory fields (Amount and Category).',
            ),
          ),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
      return;
    }
    setState(() {
      _amountError = null;
      _categoryError = null;
      saving = true;
    });
    try {
      final repo = ref.read(expenseRepositoryProvider);
      if (widget.expense == null) {
        await repo.add(
          businessId: widget.businessId,
          amountPaise: value,
          category: category.text,
          description: description.text,
          expenseDate: date,
        );
      } else {
        await repo.update(
          businessId: widget.businessId,
          id: widget.expense!.id,
          amountPaise: value,
          category: category.text,
          description: description.text,
          expenseDate: date,
        );
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _cleanErrorMessage(e, _tr(context, 'Could not save expense')),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  bool get _isDirty =>
      amount.text != _initialAmount ||
      category.text != _initialCategory ||
      description.text != _initialDescription ||
      date != _initialDate;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_isDirty && !saving,
    onPopInvokedWithResult: (didPop, result) async {
      if (didPop || saving) return;
      final discard = await _showDiscardChangesDialog(context);
      if (discard && context.mounted) {
        Navigator.pop(context);
      }
    },
    child: SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          24,
          24,
          24,
          24 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            Text(
              _tr(
                context,
                widget.expense == null ? 'Add expense' : 'Edit expense',
              ),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: _tr(context, 'Amount (₹)'),
                errorText: _amountError,
              ),
              onChanged: (_) {
                setState(() {
                  if (_amountError != null) _amountError = null;
                });
              },
            ),
            const SizedBox(height: 12),
            TextField(
              controller: category,
              decoration: InputDecoration(
                labelText: _tr(context, 'Category'),
                errorText: _categoryError,
              ),
              onChanged: (_) {
                setState(() {
                  if (_categoryError != null) _categoryError = null;
                });
              },
            ),
            const SizedBox(height: 12),
            TextField(
              controller: description,
              decoration: InputDecoration(
                labelText: _tr(context, 'Description (optional)'),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            _DatePickerField(
              label: _tr(context, 'Expense date'),
              selectedDate: date,
              onTap: saving
                  ? () {}
                  : () async {
                      final d = await showDatePicker(
                        context: context,
                        initialDate: date,
                        firstDate: DateTime(2000),
                        lastDate: DateTime.now(),
                      );
                      if (d != null && mounted) setState(() => date = d);
                    },
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: saving ? null : save,
              child: Text(
                saving
                    ? _tr(context, 'Saving...')
                    : _tr(context, 'Save expense'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ActivityTab extends ConsumerWidget {
  const _ActivityTab({required this.businessId});
  final String businessId;

  String _formatActivityTime(DateTime dt) {
    final local = dt.toLocal();
    final hour = local.hour > 12
        ? local.hour - 12
        : (local.hour == 0 ? 12 : local.hour);
    final amPm = local.hour >= 12 ? 'PM' : 'AM';
    final min = local.minute.toString().padLeft(2, '0');
    return '${_date(local)}, $hour:$min $amPm';
  }

  (String title, String subtitle, IconData icon, Color color) _formatActivity(
    BuildContext context,
    SyncOperation op,
  ) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    Map<String, dynamic> payload = {};
    try {
      if (op.payloadJson.isNotEmpty) {
        final decoded = jsonDecode(op.payloadJson);
        if (decoded is Map<String, dynamic>) {
          payload = decoded;
        }
      }
    } catch (_) {}

    switch (op.operationType) {
      case 'InvoiceCreated':
        String extra = '';
        if (payload['invoice'] is Map) {
          final inv = payload['invoice'] as Map;
          final invNo = inv['invoiceNumber'] ?? '';
          final total = inv['subtotalPaise'];
          if (invNo.toString().isNotEmpty) {
            extra = '#$invNo';
          }
          if (total is num && total > 0) {
            extra = extra.isEmpty
                ? _rupees(total.toInt())
                : '$extra · ${_rupees(total.toInt())}';
          }
        }
        final sub = extra.isEmpty
            ? _formatActivityTime(op.createdAt)
            : '$extra · ${_formatActivityTime(op.createdAt)}';
        return (
          _tr(context, 'New Invoice Created'),
          sub,
          Icons.receipt_long_rounded,
          isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB),
        );

      case 'InvoiceVoided':
        return (
          _tr(context, 'Invoice Voided'),
          _formatActivityTime(op.createdAt),
          Icons.cancel_outlined,
          isDark ? const Color(0xFFF87171) : const Color(0xFFDC2626),
        );

      case 'PaymentRecorded':
        String extra = '';
        final amount = payload['amountPaise'];
        final method = payload['method'] as String?;
        if (amount is num && amount > 0) {
          extra = _rupees(amount.toInt());
        }
        if (method != null && method.isNotEmpty) {
          extra = extra.isEmpty ? method : '$extra · $method';
        }
        final sub = extra.isEmpty
            ? _formatActivityTime(op.createdAt)
            : '$extra · ${_formatActivityTime(op.createdAt)}';
        return (
          _tr(context, 'Payment Received'),
          sub,
          Icons.payments_rounded,
          isDark ? const Color(0xFF34D399) : const Color(0xFF059669),
        );

      case 'PaymentReversed':
        return (
          _tr(context, 'Payment Reversed'),
          _formatActivityTime(op.createdAt),
          Icons.undo_rounded,
          isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706),
        );

      case 'CustomerCreated':
        return (
          _tr(context, 'New Customer Added'),
          _formatActivityTime(op.createdAt),
          Icons.person_add_rounded,
          isDark ? const Color(0xFFA78BFA) : const Color(0xFF7C3AED),
        );

      case 'CustomerUpdated':
        return (
          _tr(context, 'Customer Updated'),
          _formatActivityTime(op.createdAt),
          Icons.person_outline_rounded,
          isDark ? const Color(0xFF2DD4BF) : const Color(0xFF0D9488),
        );

      case 'CustomerArchived':
        return (
          _tr(context, 'Customer Archived'),
          _formatActivityTime(op.createdAt),
          Icons.archive_outlined,
          theme.colorScheme.outline,
        );

      case 'IncomeCreated':
        String extra = '';
        final amount = payload['amountPaise'];
        if (amount is num && amount > 0) {
          extra = _rupees(amount.toInt());
        }
        final sub = extra.isEmpty
            ? _formatActivityTime(op.createdAt)
            : '$extra · ${_formatActivityTime(op.createdAt)}';
        return (
          _tr(context, 'Income Recorded'),
          sub,
          Icons.trending_up_rounded,
          isDark ? const Color(0xFF34D399) : const Color(0xFF10B981),
        );

      case 'ExpenseCreated':
        String extra = '';
        final amount = payload['amountPaise'];
        if (amount is num && amount > 0) {
          extra = _rupees(amount.toInt());
        }
        final sub = extra.isEmpty
            ? _formatActivityTime(op.createdAt)
            : '$extra · ${_formatActivityTime(op.createdAt)}';
        return (
          _tr(context, 'Expense Recorded'),
          sub,
          Icons.trending_down_rounded,
          isDark ? const Color(0xFFFB923C) : const Color(0xFFEA580C),
        );

      case 'BusinessProfileUpdated':
        return (
          _tr(context, 'Business Profile Updated'),
          _formatActivityTime(op.createdAt),
          Icons.storefront_rounded,
          isDark ? const Color(0xFF818CF8) : const Color(0xFF4F46E5),
        );

      default:
        return (
          op.operationType,
          _formatActivityTime(op.createdAt),
          Icons.history_rounded,
          theme.colorScheme.primary,
        );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final operations = ref.watch(syncOperationsProvider(businessId));
    return operations.when(
      loading: () => const _SkeletonListLoader(),
      error: (error, _) => Center(
        child: Text(
          'Unable to load activity.\n$error',
          textAlign: TextAlign.center,
        ),
      ),
      data: (items) => items.isEmpty
          ? const _EmptyState(
              icon: Icons.history,
              title: 'No activity yet',
              message: 'Your important business actions will appear here.',
            )
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              itemCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                final status = item.status;
                final (title, subtitle, icon, color) = _formatActivity(
                  context,
                  item,
                );

                Widget trailingWidget;
                if (status == 'synced') {
                  trailingWidget = Tooltip(
                    message: _tr(context, 'Synced to cloud'),
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.green.withValues(alpha: 0.1),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.cloud_done_rounded,
                        color: Color(0xFF059669),
                        size: 18,
                      ),
                    ),
                  );
                } else if (status.startsWith('failed_permanent:')) {
                  trailingWidget = Tooltip(
                    message: _tr(context, 'Needs attention'),
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.red.withValues(alpha: 0.1),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.warning_amber_rounded,
                        color: Color(0xFFDC2626),
                        size: 18,
                      ),
                    ),
                  );
                } else if (status.startsWith('failed')) {
                  trailingWidget = Tooltip(
                    message: _tr(context, 'Sync error'),
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.red.withValues(alpha: 0.1),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.cloud_off_rounded,
                        color: Color(0xFFDC2626),
                        size: 18,
                      ),
                    ),
                  );
                } else {
                  trailingWidget = Tooltip(
                    message: _tr(
                      context,
                      'Saved on this phone · Waiting for cloud backup',
                    ),
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.orange.withValues(alpha: 0.1),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.cloud_upload_outlined,
                        color: Color(0xFFD97706),
                        size: 18,
                      ),
                    ),
                  );
                }

                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  elevation: 0.5,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: Theme.of(
                        context,
                      ).colorScheme.outlineVariant.withValues(alpha: 0.5),
                    ),
                  ),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    leading: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(icon, color: color, size: 22),
                    ),
                    title: Text(
                      title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14.5,
                      ),
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    trailing: trailingWidget,
                  ),
                );
              },
            ),
    );
  }
}

class _SkeletonCard extends StatefulWidget {
  const _SkeletonCard({this.height = 72.0});
  final double height;

  @override
  State<_SkeletonCard> createState() => _SkeletonCardState();
}

class _SkeletonCardState extends State<_SkeletonCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);
    _animation = Tween<double>(
      begin: 0.25,
      end: 0.65,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final baseColor = Theme.of(context).colorScheme.surfaceContainerHighest;
    return AnimatedBuilder(
      animation: _animation,
      builder: (context, child) => Container(
        height: widget.height,
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        decoration: BoxDecoration(
          color: baseColor.withValues(alpha: _animation.value),
          borderRadius: BorderRadius.circular(16),
        ),
      ),
    );
  }
}

class _SkeletonListLoader extends StatelessWidget {
  const _SkeletonListLoader({this.itemCount = 5, double? cardHeight})
    : cardHeight = cardHeight ?? 72.0;
  final int itemCount;
  final double cardHeight;

  @override
  Widget build(BuildContext context) => ListView.builder(
    padding: const EdgeInsets.symmetric(vertical: 12),
    itemCount: itemCount,
    physics: const NeverScrollableScrollPhysics(),
    itemBuilder: (_, _) => _SkeletonCard(height: cardHeight),
  );
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.message,
  });
  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer.withValues(alpha: 0.35),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 48, color: colorScheme.primary),
            ),
            const SizedBox(height: 16),
            Text(
              _tr(context, title),
              style: textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              _tr(context, message),
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecycleRecord {
  const _RecycleRecord(this.id, this.title, this.subtitle, this.restore);
  final String id;
  final String title;
  final String subtitle;
  final Future<void> Function() restore;
}

class _RecycleBinTab extends ConsumerStatefulWidget {
  const _RecycleBinTab({required this.businessId});
  final String businessId;
  @override
  ConsumerState<_RecycleBinTab> createState() => _RecycleBinTabState();
}

class _RecycleBinTabState extends ConsumerState<_RecycleBinTab> {
  late Future<List<_RecycleRecord>> _records;

  @override
  void initState() {
    super.initState();
    _records = _load();
  }

  Future<List<_RecycleRecord>> _load() async {
    final db = ref.read(databaseProvider);
    final customers =
        await (db.select(db.customers)..where(
              (e) =>
                  e.businessId.equals(widget.businessId) &
                  e.deletedAt.isNotNull(),
            ))
            .get();
    final invoices =
        await (db.select(db.invoices)..where(
              (e) =>
                  e.businessId.equals(widget.businessId) &
                  e.deletedAt.isNotNull(),
            ))
            .get();
    final expenses =
        await (db.select(db.expenses)..where(
              (e) =>
                  e.businessId.equals(widget.businessId) &
                  e.deletedAt.isNotNull(),
            ))
            .get();
    final income =
        await (db.select(db.incomeEntries)..where(
              (e) =>
                  e.businessId.equals(widget.businessId) &
                  e.deletedAt.isNotNull(),
            ))
            .get();

    return [
      ...customers.map(
        (c) => _RecycleRecord(
          c.id,
          '${_tr(context, 'Customer')}: ${c.name}',
          c.phone,
          () => ref
              .read(customerRepositoryProvider)
              .restore(businessId: widget.businessId, customerId: c.id),
        ),
      ),
      ...invoices.map(
        (inv) => _RecycleRecord(
          inv.id,
          '${_tr(context, 'Invoice')} #${inv.invoiceNumber}',
          _rupees(inv.subtotalPaise - inv.discountPaise + inv.interestPaise),
          () => ref
              .read(invoiceRepositoryProvider)
              .restoreInvoice(businessId: widget.businessId, invoiceId: inv.id),
        ),
      ),
      ...expenses.map(
        (e) => _RecycleRecord(
          e.id,
          '${_tr(context, 'Expense')}: ${_rupees(e.amountPaise)}',
          e.category,
          () => ref
              .read(expenseRepositoryProvider)
              .restore(businessId: widget.businessId, id: e.id),
        ),
      ),
      ...income.map(
        (inc) => _RecycleRecord(
          inc.id,
          '${_tr(context, 'Income')}: ${_rupees(inc.amountPaise)}',
          inc.description ?? '',
          () => ref
              .read(incomeRepositoryProvider)
              .restore(businessId: widget.businessId, id: inc.id),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<_RecycleRecord>>(
    future: _records,
    builder: (context, snapshot) {
      if (!snapshot.hasData) {
        return const _SkeletonListLoader();
      }
      final records = snapshot.data!;
      if (records.isEmpty) {
        return _EmptyState(
          icon: Icons.delete_sweep_outlined,
          title: _tr(context, 'Recycle bin is empty'),
          message: _tr(context, 'Deleted items will appear here.'),
        );
      }
      return Column(
        children: [
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: Theme.of(
                context,
              ).colorScheme.errorContainer.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: Theme.of(
                  context,
                ).colorScheme.error.withValues(alpha: 0.25),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.delete_sweep_outlined,
                  color: Theme.of(context).colorScheme.error,
                  size: 24,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _tr(context, 'Recycle Bin'),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Theme.of(context).colorScheme.onSurface,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _tr(
                          context,
                          'Deleted items can be restored back to your active lists.',
                        ),
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
              itemCount: records.length,
              itemBuilder: (context, index) {
                final record = records[index];
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: const Icon(Icons.delete_outline),
                    title: Text(record.title),
                    subtitle: Text(record.subtitle),
                    trailing: TextButton(
                      onPressed: () async {
                        await record.restore();
                        if (!context.mounted) return;
                        setState(() => _records = _load());
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(_tr(context, 'Record restored')),
                          ),
                        );
                      },
                      child: Text(_tr(context, 'Restore')),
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

