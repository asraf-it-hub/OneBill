part of '../app.dart';

class _InvoiceDetailsSheet extends ConsumerWidget {
  const _InvoiceDetailsSheet({required this.businessId, required this.invoice});
  final String businessId;
  final Invoice invoice;

  Future<void> _preview(
    BuildContext context,
    WidgetRef ref,
    Invoice invoice,
  ) async {
    try {
      final (bytes, business, customer) = await _pdfData(ref, invoice);
      final fileName = InvoiceFileNameService.generate(
        businessName: business.name,
        customerName: customer.name,
        invoiceNumber: invoice.invoiceNumber,
      );
      await Printing.layoutPdf(onLayout: (_) async => bytes, name: fileName);
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _cleanErrorMessage(
                error,
                _tr(context, 'Could not generate invoice PDF'),
              ),
            ),
          ),
        );
      }
    }
  }

  Future<void> _share(
    BuildContext context,
    WidgetRef ref,
    Invoice invoice,
  ) async {
    try {
      final (bytes, business, customer) = await _pdfData(ref, invoice);
      final fileName = InvoiceFileNameService.generate(
        businessName: business.name,
        customerName: customer.name,
        invoiceNumber: invoice.invoiceNumber,
      );

      final tempDir = await getTemporaryDirectory();
      final file = File('${tempDir.path}/$fileName');
      await file.writeAsBytes(bytes, flush: true);

      try {
        await SharePlus.instance.share(
          ShareParams(
            files: [
              XFile(file.path, mimeType: 'application/pdf', name: fileName),
            ],
            title: fileName,
            text: 'Invoice ${invoice.invoiceNumber}',
          ),
        );
      } finally {
        await ref
            .read(notificationServiceProvider)
            .notifyInvoiceSentShared(invoice, customer);
        Future.delayed(const Duration(minutes: 3), () async {
          try {
            if (await file.exists()) await file.delete();
          } catch (_) {}
        });
      }
    } catch (error) {
      if (context.mounted) {
        AppToast.showError(
          context,
          _cleanErrorMessage(
            error,
            _tr(context, 'Could not share invoice PDF'),
          ),
        );
      }
    }
  }

  Future<void> _printPaperReceipt(
    BuildContext context,
    WidgetRef ref,
    Invoice invoice,
  ) async {
    final receiptImage = invoice.paperReceiptImage;
    if (receiptImage == null || receiptImage.trim().isEmpty) return;
    try {
      final (_, business, customer) = await _pdfData(ref, invoice);
      final bytes = await ref
          .read(pdfInvoiceServiceProvider)
          .generatePaperReceiptPdf(
            business: business,
            customer: customer,
            invoice: invoice,
            paperReceiptImage: receiptImage,
          );
      final fileName = 'Receipt_${invoice.invoiceNumber}.pdf';
      await Printing.layoutPdf(onLayout: (_) async => bytes, name: fileName);
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _cleanErrorMessage(
                error,
                _tr(context, 'Could not print receipt'),
              ),
            ),
          ),
        );
      }
    }
  }

  Future<void> _sharePaperReceipt(
    BuildContext context,
    WidgetRef ref,
    Invoice invoice,
  ) async {
    final receiptImage = invoice.paperReceiptImage;
    if (receiptImage == null || receiptImage.trim().isEmpty) return;
    try {
      final (_, business, customer) = await _pdfData(ref, invoice);
      final bytes = await ref
          .read(pdfInvoiceServiceProvider)
          .generatePaperReceiptPdf(
            business: business,
            customer: customer,
            invoice: invoice,
            paperReceiptImage: receiptImage,
          );

      final fileName = 'Receipt_${invoice.invoiceNumber}.pdf';
      final tempDir = await getTemporaryDirectory();
      final file = File('${tempDir.path}/$fileName');
      await file.writeAsBytes(bytes, flush: true);

      try {
        await SharePlus.instance.share(
          ShareParams(
            files: [
              XFile(file.path, mimeType: 'application/pdf', name: fileName),
            ],
            title: fileName,
            text: 'Paper Receipt ${invoice.invoiceNumber}',
          ),
        );
      } finally {
        await ref
            .read(notificationServiceProvider)
            .notifyPaperReceiptShared(invoice, customer);
        Future.delayed(const Duration(minutes: 3), () async {
          try {
            if (await file.exists()) await file.delete();
          } catch (_) {}
        });
      }
    } catch (error) {
      if (context.mounted) {
        AppToast.showError(
          context,
          _cleanErrorMessage(
            error,
            _tr(context, 'Could not share paper receipt'),
          ),
        );
      }
    }
  }

  void _openReceiptViewer(BuildContext context, String rawImage) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.88,
        maxChildSize: 0.95,
        minChildSize: 0.5,
        builder: (context, scrollController) => SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _tr(context, 'Paper Receipt'),
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      color: Colors.black.withValues(alpha: 0.04),
                      child: InteractiveViewer(
                        minScale: 0.5,
                        maxScale: 4.0,
                        child: _buildReceiptWidget(rawImage),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildReceiptWidget(String raw) {
    final trimmed = raw.trim();
    if (_isRemoteReceiptPath(trimmed)) {
      return FutureBuilder<Uint8List>(
        future: _downloadRemoteReceipt(trimmed),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(
              child: Icon(Icons.broken_image_outlined, size: 48),
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          return Image.memory(snapshot.data!, fit: BoxFit.contain);
        },
      );
    }
    if (trimmed.startsWith('data:image/') || trimmed.length > 500) {
      try {
        final base64Data = trimmed.contains(',')
            ? trimmed.split(',').last
            : trimmed;
        final bytes = base64Decode(base64Data);
        return Image.memory(bytes, fit: BoxFit.contain);
      } catch (_) {}
    }
    final file = File(trimmed);
    if (file.existsSync()) {
      return Image.file(file, fit: BoxFit.contain);
    }
    return const Center(child: Icon(Icons.broken_image_outlined, size: 48));
  }

  Widget _buildReceiptThumb(String raw) {
    final trimmed = raw.trim();
    if (_isRemoteReceiptPath(trimmed)) {
      return FutureBuilder<Uint8List>(
        future: _downloadRemoteReceipt(trimmed),
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Icon(Icons.document_scanner_outlined, size: 24);
          }
          return Image.memory(snapshot.data!, fit: BoxFit.cover);
        },
      );
    }
    if (trimmed.startsWith('data:image/') || trimmed.length > 500) {
      try {
        final base64Data = trimmed.contains(',')
            ? trimmed.split(',').last
            : trimmed;
        final bytes = base64Decode(base64Data);
        return Image.memory(bytes, fit: BoxFit.cover);
      } catch (_) {}
    }
    final file = File(trimmed);
    if (file.existsSync()) {
      return Image.file(file, fit: BoxFit.cover);
    }
    return const Icon(Icons.document_scanner_outlined, size: 24);
  }

  bool _isRemoteReceiptPath(String value) {
    if (!AppEnvironment.cloudConfigured) return false;
    final userId = Supabase.instance.client.auth.currentUser?.id;
    return userId != null && value.startsWith('$userId/');
  }

  static final Map<String, Uint8List> _receiptMemoryCache = {};

  Future<Uint8List> _downloadRemoteReceipt(String path) async {
    final cached = _receiptMemoryCache[path];
    if (cached != null) return cached;
    if (!AppEnvironment.cloudConfigured) {
      throw StateError('Cloud storage is not configured.');
    }
    final bytes = await Supabase.instance.client.storage
        .from('paper-receipts')
        .download(path);
    _receiptMemoryCache[path] = bytes;
    return bytes;
  }

  Future<(Uint8List, BusinessesData, Customer)> _pdfData(
    WidgetRef ref,
    Invoice invoice,
  ) async {
    final database = ref.read(databaseProvider);
    final business = await (database.select(
      database.businesses,
    )..where((entry) => entry.id.equals(businessId))).getSingle();
    final customer =
        await (database.select(database.customers)..where(
              (entry) => Expression.and([
                entry.id.equals(invoice.customerId),
                entry.businessId.equals(businessId),
              ]),
            ))
            .getSingle();
    final items = await (database.select(
      database.invoiceItems,
    )..where((entry) => entry.invoiceId.equals(invoice.id))).get();
    final bytes = await ref
        .read(pdfInvoiceServiceProvider)
        .generate(
          business: business,
          customer: customer,
          invoice: invoice,
          items: items,
        );
    return (bytes, business, customer);
  }

  Future<void> _confirmVoid(
    BuildContext context,
    WidgetRef ref,
    Invoice invoice,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_tr(context, 'Void invoice?')),
        content: Text(
          _tr(
            context,
            'This removes the invoice from active totals and lists. Its items and audit history remain stored. An invoice with payments cannot be voided.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(_tr(context, 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_tr(context, 'Void invoice')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref
          .read(invoiceRepositoryProvider)
          .voidInvoice(businessId: businessId, invoiceId: invoice.id);
      await ref.read(notificationServiceProvider).reconcileAllReminders();
      if (context.mounted) Navigator.pop(context);
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _cleanErrorMessage(error, _tr(context, 'Could not void invoice')),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final liveInvoice = ref
        .watch(
          invoiceProvider((businessId: businessId, invoiceId: this.invoice.id)),
        )
        .maybeWhen(data: (value) => value, orElse: () => null);
    final invoice = liveInvoice ?? this.invoice;
    final repository = ref.read(invoiceRepositoryProvider);
    final items = ref.watch(invoiceItemsProvider(invoice.id));
    final payments = ref.watch(
      invoicePaymentsProvider((businessId: businessId, invoiceId: invoice.id)),
    );
    final customers =
        ref.watch(customersProvider(businessId)).valueOrNull ?? [];
    final customer = ref
            .watch(customerByIdProvider(invoice.customerId))
            .valueOrNull ??
        customers.cast<Customer?>().firstWhere(
          (c) => c?.id == invoice.customerId,
          orElse: () => null,
        );
    final total = repository.total(invoice);
    final balance = repository.balance(invoice);
    final status = repository.status(invoice);
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.88,
      minChildSize: 0.50,
      builder: (context, controller) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
        child: ListView(
          controller: controller,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (customer != null && customer.name.trim().isNotEmpty)
                        Text(
                          customer.name.trim(),
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(fontWeight: FontWeight.bold),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      const SizedBox(height: 2),
                      Text(
                        invoice.invoiceNumber,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              color: Theme.of(context).colorScheme.primary,
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                      const SizedBox(height: 2),
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '${_tr(context, "Issued")} ${_date(invoice.issuedAt)}',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                          ),
                          if (invoice.dueAt != null) ...[
                            Text(
                              '  •  ',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                  ),
                            ),
                            Text(
                              '${_tr(context, "Due")} ${_date(invoice.dueAt!)}',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Theme.of(context).colorScheme.error,
                                    fontWeight: FontWeight.w600,
                                  ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _InvoiceStatusBadge(status: status),
              ],
            ),
            if (invoice.notes != null && invoice.notes!.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                invoice.notes!.trim(),
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(fontStyle: FontStyle.italic),
              ),
            ],
            const SizedBox(height: 12),
            TweenAnimationBuilder<double>(
              key: ValueKey(invoice.paidPaise),
              tween: Tween(begin: 0.10, end: 0),
              duration: const Duration(milliseconds: 700),
              builder: (context, highlight, child) => Card(
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(
                    color: Theme.of(
                      context,
                    ).dividerColor.withValues(alpha: 0.4),
                  ),
                ),
                color: Theme.of(
                  context,
                ).colorScheme.primary.withValues(alpha: highlight),
                child: child,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Column(
                  children: [
                    _AmountLine(
                      label: _tr(context, 'Subtotal'),
                      amount: invoice.subtotalPaise,
                    ),
                    if (invoice.discountPaise > 0)
                      _AmountLine(
                        label: _tr(context, 'Discount'),
                        amount: -invoice.discountPaise,
                      ),
                    if (invoice.interestPaise > 0)
                      _AmountLine(
                        label: _tr(context, 'Extra charge'),
                        amount: invoice.interestPaise,
                      ),
                    const Divider(height: 12),
                    _AmountLine(
                      label: _tr(context, 'Grand Total'),
                      amount: total,
                      bold: true,
                    ),
                    _AmountLine(
                      label: _tr(context, 'Paid'),
                      amount: invoice.paidPaise,
                    ),
                    _AmountLine(
                      label: _tr(context, 'Balance'),
                      amount: balance,
                      bold: true,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            if (invoice.paperReceiptImage != null &&
                invoice.paperReceiptImage!.trim().isNotEmpty) ...[
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () =>
                    _openReceiptViewer(context, invoice.paperReceiptImage!),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest
                        .withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          width: 48,
                          height: 48,
                          color: Colors.black12,
                          child: _buildReceiptThumb(invoice.paperReceiptImage!),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _tr(context, 'Paper Receipt'),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _tr(context, 'View Paper Receipt'),
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.primary,
                                    fontWeight: FontWeight.w600,
                                  ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right),
                    ],
                  ),
                ),
              ),
            ],
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (balance > 0) ...[
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: () => showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => _RecordPaymentSheet(
                        businessId: businessId,
                        invoice: invoice,
                      ),
                    ),
                    icon: const Icon(Icons.payments_outlined, size: 20),
                    label: Text(
                      _tr(context, 'Record Payment'),
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                StatefulBuilder(
                  builder: (btnCtx, setBtnState) {
                    String? activeAction;
                    Future<void> runAction(
                      String key,
                      Future<void> Function() action,
                    ) async {
                      if (activeAction != null) return;
                      setBtnState(() => activeAction = key);
                      try {
                        await action();
                      } finally {
                        if (btnCtx.mounted) {
                          setBtnState(() => activeAction = null);
                        }
                      }
                    }

                    Widget actionIcon(String key, IconData icon) =>
                        activeAction == key
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Icon(icon, size: 20);

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(46),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: activeAction != null
                              ? null
                              : () => runAction(
                                  'preview',
                                  () => _preview(context, ref, invoice),
                                ),
                          icon: actionIcon(
                            'preview',
                            Icons.picture_as_pdf_outlined,
                          ),
                          label: Text(
                            _tr(context, 'PDF / Preview'),
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(46),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: activeAction != null
                              ? null
                              : () => runAction(
                                  'share',
                                  () => _share(context, ref, invoice),
                                ),
                          icon: actionIcon('share', Icons.share_outlined),
                          label: Text(
                            _tr(context, 'Share Invoice'),
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (invoice.paperReceiptImage != null &&
                            invoice.paperReceiptImage!.trim().isNotEmpty) ...[
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(46),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            onPressed: activeAction != null
                                ? null
                                : () => runAction(
                                    'printReceipt',
                                    () => _printPaperReceipt(
                                      context,
                                      ref,
                                      invoice,
                                    ),
                                  ),
                            icon: actionIcon(
                              'printReceipt',
                              Icons.print_outlined,
                            ),
                            label: Text(
                              _tr(context, 'Print Paper Receipt'),
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(46),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            onPressed: activeAction != null
                                ? null
                                : () => runAction(
                                    'shareReceipt',
                                    () => _sharePaperReceipt(
                                      context,
                                      ref,
                                      invoice,
                                    ),
                                  ),
                            icon: actionIcon(
                              'shareReceipt',
                              Icons.receipt_long_outlined,
                            ),
                            label: Text(
                              _tr(context, 'Share Paper Receipt'),
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
                if (invoice.paidPaise == 0) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: () => showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => _EditInvoiceDetailsSheet(
                        businessId: businessId,
                        invoice: invoice,
                      ),
                    ),
                    icon: const Icon(Icons.edit_outlined, size: 20),
                    label: Text(
                      _tr(context, 'Edit Invoice'),
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                      foregroundColor: Theme.of(context).colorScheme.error,
                      side: BorderSide(
                        color: Theme.of(
                          context,
                        ).colorScheme.error.withValues(alpha: 0.5),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: () => _confirmVoid(context, ref, invoice),
                    icon: const Icon(Icons.block_outlined, size: 20),
                    label: Text(
                      _tr(context, 'Void Invoice'),
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),
            Text(
              _tr(context, 'Items'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            items.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => Text(
                _cleanErrorMessage(error, _tr(context, 'Unable to load items')),
              ),
              data: (entries) => Column(
                children: entries
                    .map(
                      (item) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(item.description),
                        subtitle: Text(
                          '${_quantity(item.quantityMilliunits)} × ${_rupees(item.unitPricePaise)}',
                        ),
                        trailing: Text(_rupees(item.lineTotalPaise)),
                      ),
                    )
                    .toList(),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              _tr(context, 'Payment history'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            payments.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => Text('Unable to load payments: $error'),
              data: (entries) => entries.isEmpty
                  ? Text(_tr(context, 'No payments recorded yet.'))
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .primaryContainer
                                .withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: Theme.of(
                                context,
                              ).colorScheme.primary.withValues(alpha: 0.25),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.info_outline_rounded,
                                size: 18,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _tr(
                                    context,
                                    'Mistake in payment? Tap "Reverse" to cancel it and restore the balance.',
                                  ),
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onSurface,
                                      ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        ...entries.map(
                          (payment) => Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerHighest
                                  .withValues(alpha: 0.35),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: Theme.of(context)
                                    .colorScheme
                                    .outlineVariant
                                    .withValues(alpha: 0.4),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(6),
                                          decoration: BoxDecoration(
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.primaryContainer,
                                            shape: BoxShape.circle,
                                          ),
                                          child: Icon(
                                            Icons.check_rounded,
                                            size: 16,
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.onPrimaryContainer,
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Text(
                                          _rupees(payment.amountPaise),
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.bold,
                                              ),
                                        ),
                                      ],
                                    ),
                                    OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 4,
                                        ),
                                        minimumSize: const Size(0, 32),
                                        visualDensity: VisualDensity.compact,
                                        foregroundColor: Theme.of(
                                          context,
                                        ).colorScheme.error,
                                        side: BorderSide(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .error
                                              .withValues(alpha: 0.5),
                                        ),
                                      ),
                                      icon: const Icon(
                                        Icons.history_rounded,
                                        size: 16,
                                      ),
                                      label: Text(
                                        _tr(context, 'Reverse'),
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      onPressed: () async {
                                        final ok = await showDialog<bool>(
                                          context: context,
                                          builder: (dialog) => AlertDialog(
                                            title: Row(
                                              children: [
                                                Icon(
                                                  Icons.warning_amber_rounded,
                                                  color: Theme.of(
                                                    dialog,
                                                  ).colorScheme.error,
                                                ),
                                                const SizedBox(width: 8),
                                                Text(
                                                  _tr(
                                                    dialog,
                                                    'Reverse Payment?',
                                                  ),
                                                ),
                                              ],
                                            ),
                                            content: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  _tr(
                                                    dialog,
                                                    'Are you sure you want to reverse this payment?',
                                                  ),
                                                ),
                                                const SizedBox(height: 12),
                                                Container(
                                                  padding: const EdgeInsets.all(
                                                    10,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: Theme.of(dialog)
                                                        .colorScheme
                                                        .surfaceContainerHighest,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          8,
                                                        ),
                                                  ),
                                                  child: Row(
                                                    mainAxisAlignment:
                                                        MainAxisAlignment
                                                            .spaceBetween,
                                                    children: [
                                                      Text(
                                                        _tr(
                                                          dialog,
                                                          'Amount to restore:',
                                                        ),
                                                      ),
                                                      Text(
                                                        _rupees(
                                                          payment.amountPaise,
                                                        ),
                                                        style: TextStyle(
                                                          fontWeight:
                                                              FontWeight.bold,
                                                          color: Theme.of(
                                                            dialog,
                                                          ).colorScheme.error,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                const SizedBox(height: 8),
                                                Text(
                                                  _tr(
                                                    dialog,
                                                    'This amount will be added back to the invoice balance due.',
                                                  ),
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    color: Theme.of(dialog)
                                                        .colorScheme
                                                        .onSurfaceVariant,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            actions: [
                                              TextButton(
                                                onPressed: () => Navigator.pop(
                                                  dialog,
                                                  false,
                                                ),
                                                child: Text(
                                                  _tr(dialog, 'Cancel'),
                                                ),
                                              ),
                                              FilledButton(
                                                style: FilledButton.styleFrom(
                                                  backgroundColor: Theme.of(
                                                    dialog,
                                                  ).colorScheme.error,
                                                  foregroundColor: Theme.of(
                                                    dialog,
                                                  ).colorScheme.onError,
                                                ),
                                                onPressed: () =>
                                                    Navigator.pop(dialog, true),
                                                child: Text(
                                                  _tr(
                                                    dialog,
                                                    'Confirm Reverse',
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        );
                                        if (ok != true) return;
                                        try {
                                          await ref
                                              .read(invoiceRepositoryProvider)
                                              .reversePayment(
                                                businessId: businessId,
                                                paymentId: payment.id,
                                              );
                                          await ref
                                              .read(notificationServiceProvider)
                                              .reconcileInvoice(invoice.id);
                                          await ref
                                              .read(notificationServiceProvider)
                                              .reconcileSummaries();
                                          if (context.mounted) {
                                            ScaffoldMessenger.of(
                                              context,
                                            ).showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  _tr(
                                                    context,
                                                    'Payment reversed successfully. Balance updated.',
                                                  ),
                                                ),
                                              ),
                                            );
                                          }
                                        } catch (error) {
                                          if (context.mounted) {
                                            ScaffoldMessenger.of(
                                              context,
                                            ).showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  _cleanErrorMessage(
                                                    error,
                                                    _tr(
                                                      context,
                                                      'Could not reverse payment',
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            );
                                          }
                                        }
                                      },
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    Text(
                                      '${payment.method} • ${_date(payment.receivedAt)}',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.onSurfaceVariant,
                                          ),
                                    ),
                                    if (payment.note != null &&
                                        payment.note!.trim().isNotEmpty) ...[
                                      Text(
                                        ' • ',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              color: Theme.of(
                                                context,
                                              ).colorScheme.onSurfaceVariant,
                                            ),
                                      ),
                                      Expanded(
                                        child: Text(
                                          payment.note!,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall
                                              ?.copyWith(
                                                fontStyle: FontStyle.italic,
                                                color: Theme.of(
                                                  context,
                                                ).colorScheme.onSurfaceVariant,
                                              ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

Widget _buildCircularFieldIcon(
  BuildContext context, {
  IconData? icon,
  String? text,
}) {
  final theme = Theme.of(context);
  final primary = theme.colorScheme.primary;
  return Container(
    width: 32,
    height: 32,
    margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(
      color: primary.withValues(alpha: 0.12),
      shape: BoxShape.circle,
      border: Border.all(color: primary.withValues(alpha: 0.35), width: 1),
    ),
    alignment: Alignment.center,
    child: text != null
        ? Text(
            text,
            style: TextStyle(
              color: primary,
              fontWeight: FontWeight.bold,
              fontSize: 15,
            ),
          )
        : Icon(icon, size: 16, color: primary),
  );
}

class _EditInvoiceDetailsSheet extends ConsumerStatefulWidget {
  const _EditInvoiceDetailsSheet({
    required this.businessId,
    required this.invoice,
  });
  final String businessId;
  final Invoice invoice;
  @override
  ConsumerState<_EditInvoiceDetailsSheet> createState() =>
      _EditInvoiceDetailsSheetState();
}

class _EditInvoiceDetailsSheetState
    extends ConsumerState<_EditInvoiceDetailsSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController discount;
  late final TextEditingController interest;
  late final TextEditingController notes;
  DateTime? dueAt;
  final items = <_InvoiceItemDraft>[];
  bool saving = false;
  bool _loadingItems = true;
  String? _paperReceiptImage;
  File? _paperReceiptFile;

  String _initialDiscount = '';
  String _initialInterest = '';
  String _initialNotes = '';
  DateTime? _initialDueAt;
  String? _initialReceiptImage;
  String _initialItemsSnapshot = '';

  @override
  void initState() {
    super.initState();
    discount = TextEditingController(
      text: widget.invoice.discountPaise == 0
          ? ''
          : (widget.invoice.discountPaise / 100).toStringAsFixed(2),
    );
    interest = TextEditingController(
      text: widget.invoice.interestPaise == 0
          ? ''
          : (widget.invoice.interestPaise / 100).toStringAsFixed(2),
    );
    notes = TextEditingController(text: widget.invoice.notes ?? '');
    dueAt = widget.invoice.dueAt;
    _paperReceiptImage = widget.invoice.paperReceiptImage;
    _initReceiptFile();
    _loadItems();
  }

  Future<void> _initReceiptFile() async {
    if (_paperReceiptImage == null || _paperReceiptImage!.trim().isEmpty) {
      return;
    }
    try {
      final directFile = File(_paperReceiptImage!);
      if (directFile.existsSync()) {
        if (mounted) setState(() => _paperReceiptFile = directFile);
        return;
      }
      final appDir = await getApplicationDocumentsDirectory();
      final receiptsDir = Directory('${appDir.path}/receipts');
      if (!receiptsDir.existsSync()) receiptsDir.createSync(recursive: true);
      final localFile = File(
        '${receiptsDir.path}/receipt_${widget.invoice.id}.jpg',
      );
      if (localFile.existsSync()) {
        if (mounted) setState(() => _paperReceiptFile = localFile);
        return;
      }
      final trimmed = _paperReceiptImage!.trim();
      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId != null && trimmed.startsWith('$userId/')) {
        final bytes = await Supabase.instance.client.storage
            .from('paper-receipts')
            .download(trimmed);
        await localFile.writeAsBytes(bytes);
        if (mounted) setState(() => _paperReceiptFile = localFile);
        return;
      }
      final base64Data = trimmed.contains(',')
          ? trimmed.split(',').last
          : trimmed;
      final bytes = base64Decode(base64Data);
      await localFile.writeAsBytes(bytes);
      if (mounted) setState(() => _paperReceiptFile = localFile);
    } catch (_) {}
  }

  Future<void> _pickReceipt(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: source,
        imageQuality: 65,
        maxWidth: 1024,
        maxHeight: 1024,
      );
      if (picked != null && mounted) {
        final bytes = await picked.readAsBytes();
        try {
          final appDir = await getApplicationDocumentsDirectory();
          final receiptsDir = Directory('${appDir.path}/receipts');
          if (!receiptsDir.existsSync()) {
            receiptsDir.createSync(recursive: true);
          }
          final localFile = File(
            '${receiptsDir.path}/receipt_${widget.invoice.id}_${DateTime.now().millisecondsSinceEpoch}.jpg',
          );
          await localFile.writeAsBytes(bytes);
          setState(() {
            _paperReceiptFile = localFile;
            _paperReceiptImage = localFile.path;
          });
        } catch (_) {
          setState(() {
            _paperReceiptFile = File(picked.path);
            _paperReceiptImage = picked.path;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _cleanErrorMessage(e, _tr(context, 'Unable to select image')),
            ),
          ),
        );
      }
    }
  }

  void _showPickOptionsSheet(BuildContext context) {
    final theme = Theme.of(context);
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _tr(context, 'Attach Paper Receipt'),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.camera_alt_rounded,
                    color: theme.colorScheme.primary,
                  ),
                ),
                title: Text(_tr(context, 'Take Photo')),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickReceipt(ImageSource.camera);
                },
              ),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.secondaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.photo_library_rounded,
                    color: theme.colorScheme.secondary,
                  ),
                ),
                title: Text(_tr(context, 'Choose from Gallery')),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickReceipt(ImageSource.gallery);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildReceiptThumbnail(String raw) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('data:image/') || trimmed.length > 500) {
      try {
        final base64Data = trimmed.contains(',')
            ? trimmed.split(',').last
            : trimmed;
        return Image.memory(base64Decode(base64Data), fit: BoxFit.cover);
      } catch (_) {}
    }
    final file = File(trimmed);
    if (file.existsSync()) {
      return Image.file(file, fit: BoxFit.cover);
    }
    return const Icon(Icons.receipt_long, size: 28);
  }

  String _computeItemsSnapshot() => items
      .map((i) => '${i.description.text}|${i.quantity.text}|${i.unitPrice.text}')
      .join(';');

  Future<void> _loadItems() async {
    final db = ref.read(databaseProvider);
    final rows =
        await (db.select(db.invoiceItems)
              ..where((i) => i.invoiceId.equals(widget.invoice.id))
              ..orderBy([(i) => OrderingTerm.asc(i.sortOrder)]))
            .get();
    if (!mounted) return;
    setState(() {
      items.clear();
      for (final row in rows) {
        final d = _InvoiceItemDraft();
        d.description.text = row.description;
        d.quantity.text = (row.quantityMilliunits / 1000).toString();
        d.unitPrice.text = (row.unitPricePaise / 100).toStringAsFixed(2);
        items.add(d);
      }
      _initialDiscount = discount.text;
      _initialInterest = interest.text;
      _initialNotes = notes.text;
      _initialDueAt = dueAt;
      _initialReceiptImage = _paperReceiptImage;
      _initialItemsSnapshot = _computeItemsSnapshot();
      _loadingItems = false;
    });
  }

  @override
  void dispose() {
    discount.dispose();
    interest.dispose();
    notes.dispose();
    for (final item in items) {
      item.dispose();
    }
    super.dispose();
  }

  Future<void> _selectDueDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: dueAt ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (selected != null && mounted) setState(() => dueAt = selected);
  }

  Future<void> save() async {
    if (_loadingItems || saving) return;
    if (!_formKey.currentState!.validate()) return;
    setState(() => saving = true);
    try {
      await ref
          .read(invoiceRepositoryProvider)
          .updateInvoiceDetails(
            businessId: widget.businessId,
            invoiceId: widget.invoice.id,
            discountPaise: _parseOptionalRupees(discount.text),
            interestPaise: _parseOptionalRupees(interest.text),
            dueAt: dueAt,
            notes: notes.text,
            items: items.map((item) => item.toInput()).toList(),
            paperReceiptImage: Value(_paperReceiptImage),
          );
      await ref.read(notificationServiceProvider).reconcileAllReminders();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _cleanErrorMessage(e, _tr(context, 'Could not update invoice')),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  bool get _isDirty {
    if (_loadingItems) return false;
    if (discount.text != _initialDiscount) return true;
    if (interest.text != _initialInterest) return true;
    if (notes.text != _initialNotes) return true;
    if (dueAt != _initialDueAt) return true;
    if (_paperReceiptImage != _initialReceiptImage) return true;
    if (_computeItemsSnapshot() != _initialItemsSnapshot) return true;
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subtotalPaise = items.fold<int>(
      0,
      (sum, i) => sum + i.lineTotalPaise,
    );
    final discountPaise = _tryParseRupees(discount.text);
    final interestPaise = _tryParseRupees(interest.text);
    final grandTotalPaise = (subtotalPaise - discountPaise + interestPaise)
        .clamp(0, 1 << 62);
    return PopScope(
      canPop: !_isDirty && !saving,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop || saving) return;
        final discard = await _showDiscardChangesDialog(context);
        if (discard && context.mounted) {
          Navigator.pop(context);
        }
      },
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.95,
        minChildSize: 0.6,
        maxChildSize: 0.96,
        builder: (context, scrollController) => SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              24,
              12,
              24,
              16 + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Form(
              key: _formKey,
              child: ListView(
                controller: scrollController,
                children: <Widget>[
                  Text(
                    _tr(context, 'Edit invoice'),
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 14),

                  ...List.generate(
                    items.length,
                    (index) => _InvoiceItemEditor(
                      key: ObjectKey(items[index]),
                      draft: items[index],
                      itemNumber: index + 1,
                      canRemove: items.length > 1,
                      onChanged: () => setState(() {}),
                      onRemove: () => setState(() {
                        final removed = items.removeAt(index);
                        removed.dispose();
                      }),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: theme.colorScheme.primary,
                          backgroundColor: theme.colorScheme.primary.withValues(
                            alpha: 0.08,
                          ),
                          side: BorderSide(
                            color: theme.colorScheme.primary.withValues(
                              alpha: 0.35,
                            ),
                            width: 1,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                        ),
                        onPressed: saving
                            ? null
                            : () => setState(
                                () => items.add(_InvoiceItemDraft()),
                              ),
                        icon: const Icon(
                          Icons.add_circle_outline_rounded,
                          size: 18,
                        ),
                        label: Text(
                          _tr(context, 'Add Another Item'),
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                    ),
                  ),

                  TextFormField(
                    controller: discount,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: _tr(context, 'Discount (₹)'),
                      hintText: '0.00',
                      prefixIcon: _buildCircularFieldIcon(
                        context,
                        icon: Icons.discount_outlined,
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 46,
                        minHeight: 36,
                      ),
                      filled: true,
                      fillColor: theme.colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.35),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: theme.colorScheme.primary,
                          width: 1.5,
                        ),
                      ),
                    ),
                    validator: (val) {
                      final nonNegErr = _optionalNonNegativeAmountValidator(
                        val,
                      );
                      if (nonNegErr != null) return nonNegErr;
                      if (val != null && val.trim().isNotEmpty) {
                        final disc = _parseRupees(val);
                        if (disc > subtotalPaise) {
                          return _tr(
                            context,
                            'Discount cannot exceed invoice subtotal',
                          );
                        }
                      }
                      return null;
                    },
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 12),

                  TextFormField(
                    controller: interest,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: _tr(context, 'Extra charge (₹)'),
                      hintText: '0.00',
                      prefixIcon: _buildCircularFieldIcon(
                        context,
                        icon: Icons.percent_rounded,
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 46,
                        minHeight: 36,
                      ),
                      filled: true,
                      fillColor: theme.colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.35),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: theme.colorScheme.primary,
                          width: 1.5,
                        ),
                      ),
                    ),
                    validator: _optionalNonNegativeAmountValidator,
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 12),

                  TextFormField(
                    controller: notes,
                    minLines: 1,
                    maxLines: 3,
                    decoration: InputDecoration(
                      labelText: _tr(context, 'Notes'),
                      hintText: _tr(context, 'Add any additional notes...'),
                      prefixIcon: _buildCircularFieldIcon(
                        context,
                        icon: Icons.description_outlined,
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 46,
                        minHeight: 36,
                      ),
                      filled: true,
                      fillColor: theme.colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.35),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: theme.colorScheme.primary,
                          width: 1.5,
                        ),
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 12),

                  _DatePickerField(
                    label: _tr(context, 'Payment Due Date'),
                    selectedDate: dueAt,
                    onTap: saving ? () {} : _selectDueDate,
                    onClear: () => setState(() => dueAt = null),
                  ),
                  const SizedBox(height: 14),

                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _tr(context, 'Paper Receipt (Optional)'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (_paperReceiptImage != null &&
                          _paperReceiptImage!.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surfaceContainerHighest
                                .withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: theme.colorScheme.primary.withValues(
                                alpha: 0.35,
                              ),
                              width: 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: SizedBox(
                                  width: 48,
                                  height: 48,
                                  child:
                                      _paperReceiptFile != null &&
                                          _paperReceiptFile!.existsSync()
                                      ? Image.file(
                                          _paperReceiptFile!,
                                          fit: BoxFit.cover,
                                        )
                                      : _buildReceiptThumbnail(
                                          _paperReceiptImage!,
                                        ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _tr(context, 'Receipt Attached'),
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.bold,
                                            color: theme.colorScheme.primary,
                                          ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _tr(context, 'Tap to change or remove'),
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                            fontSize: 11,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.edit_outlined, size: 20),
                                tooltip: _tr(context, 'Change Photo'),
                                onPressed: saving
                                    ? null
                                    : () => _showPickOptionsSheet(context),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                icon: Icon(
                                  Icons.delete_outline_rounded,
                                  color: theme.colorScheme.error,
                                  size: 20,
                                ),
                                tooltip: _tr(context, 'Remove Receipt'),
                                onPressed: saving
                                    ? null
                                    : () {
                                        setState(() {
                                          _paperReceiptImage = null;
                                          _paperReceiptFile = null;
                                        });
                                      },
                              ),
                            ],
                          ),
                        )
                      else
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: theme.colorScheme.primary,
                                  backgroundColor: theme
                                      .colorScheme
                                      .surfaceContainerHighest
                                      .withValues(alpha: 0.35),
                                  side: BorderSide(
                                    color: theme.colorScheme.outlineVariant
                                        .withValues(alpha: 0.4),
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 12,
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.camera_alt_outlined,
                                  size: 18,
                                ),
                                label: Text(
                                  _tr(context, 'Take Photo'),
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                onPressed: saving
                                    ? null
                                    : () => _pickReceipt(ImageSource.camera),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: theme.colorScheme.primary,
                                  backgroundColor: theme
                                      .colorScheme
                                      .surfaceContainerHighest
                                      .withValues(alpha: 0.35),
                                  side: BorderSide(
                                    color: theme.colorScheme.outlineVariant
                                        .withValues(alpha: 0.4),
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 12,
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.photo_library_outlined,
                                  size: 18,
                                ),
                                label: Text(
                                  _tr(context, 'Choose from Gallery'),
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                onPressed: saving
                                    ? null
                                    : () => _pickReceipt(ImageSource.gallery),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primaryContainer.withValues(
                        alpha: 0.35,
                      ),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: theme.colorScheme.primary.withValues(alpha: 0.3),
                        width: 1,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _tr(context, 'Grand Total'),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                        Text(
                          _rupees(grandTotalPaise),
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  SizedBox(
                    height: 50,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: theme.colorScheme.primary,
                        foregroundColor: theme.colorScheme.onPrimary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: (_loadingItems || saving) ? null : save,
                      icon: (_loadingItems || saving)
                          ? SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: theme.colorScheme.onPrimary,
                              ),
                            )
                          : const Icon(Icons.check_circle_rounded, size: 20),
                      label: Text(
                        _loadingItems
                            ? _tr(context, 'Loading...')
                            : saving
                                ? _tr(context, 'Saving...')
                                : _tr(context, 'Save changes'),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EditCustomerSheet extends ConsumerStatefulWidget {
  const _EditCustomerSheet({required this.businessId, required this.customer});
  final String businessId;
  final Customer customer;

  @override
  ConsumerState<_EditCustomerSheet> createState() => _EditCustomerSheetState();
}

class _EditCustomerSheetState extends ConsumerState<_EditCustomerSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _phone;
  late final TextEditingController _email;
  late final TextEditingController _notes;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final customer = widget.customer;
    _name = TextEditingController(text: customer.name);
    _phone = TextEditingController(text: customer.phone);
    _email = TextEditingController(text: customer.email);
    _notes = TextEditingController(text: customer.notes);
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _email.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await ref
          .read(customerRepositoryProvider)
          .update(
            businessId: widget.businessId,
            customerId: widget.customer.id,
            name: _name.text,
            phone: ContactService.normalizePhone(_phone.text),
            email: _email.text,
            notes: _notes.text,
          );
      await ref.read(notificationServiceProvider).reconcileAllReminders();
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _cleanErrorMessage(
                error,
                _tr(context, 'Could not update customer'),
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  bool get _isDirty =>
      _name.text != widget.customer.name ||
      _phone.text != widget.customer.phone ||
      _email.text != (widget.customer.email ?? '') ||
      _notes.text != (widget.customer.notes ?? '');

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isDirty && !_saving,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop || _saving) return;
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
          child: Form(
            key: _formKey,
            child: ListView(
              shrinkWrap: true,
              children: <Widget>[
                Text(
                  _tr(context, 'Edit customer'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 20),
                TextFormField(
                  controller: _name,
                  decoration: InputDecoration(
                    labelText: _tr(context, 'Customer name'),
                  ),
                  validator: _required,
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(
                    labelText: _tr(context, 'Mobile number'),
                  ),
                  validator: _phoneValidator,
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  decoration: InputDecoration(
                    labelText: _tr(context, 'Email (optional)'),
                  ),
                  validator: _optionalEmailValidator,
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _notes,
                  minLines: 2,
                  maxLines: 4,
                  decoration: InputDecoration(
                    labelText: _tr(context, 'Notes (optional)'),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: Text(
                    _saving
                        ? _tr(context, 'Saving...')
                        : _tr(context, 'Save customer'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DatePickerField extends StatelessWidget {
  const _DatePickerField({
    required this.label,
    required this.selectedDate,
    required this.onTap,
    this.onClear,
  });
  final String label;
  final DateTime? selectedDate;
  final VoidCallback onTap;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasDate = selectedDate != null;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withValues(
            alpha: 0.35,
          ),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: hasDate
                ? theme.colorScheme.primary.withValues(alpha: 0.8)
                : theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
            width: 1.0,
          ),
        ),
        child: Row(
          children: [
            _buildCircularFieldIcon(
              context,
              icon: Icons.calendar_today_rounded,
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    hasDate
                        ? _date(selectedDate!)
                        : _tr(context, 'Select Date (Tap to open calendar)'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: hasDate ? FontWeight.w600 : FontWeight.normal,
                      color: hasDate
                          ? theme.colorScheme.onSurface
                          : theme.colorScheme.onSurfaceVariant.withValues(
                              alpha: 0.7,
                            ),
                      fontSize: 13.5,
                    ),
                  ),
                ],
              ),
            ),
            if (hasDate && onClear != null)
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close, size: 18),
                onPressed: onClear,
                tooltip: _tr(context, 'Clear date'),
              )
            else
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Icon(
                  Icons.arrow_drop_down,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _AmountLine extends StatelessWidget {
  const _AmountLine({
    required this.label,
    required this.amount,
    this.bold = false,
  });
  final String label;
  final int amount;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontWeight: bold ? FontWeight.w700 : null);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Text(
              _tr(context, label),
              style: style,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 320),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: ScaleTransition(
                scale: Tween(begin: 0.94, end: 1.0).animate(animation),
                child: child,
              ),
            ),
            child: Text(_rupees(amount), key: ValueKey(amount), style: style),
          ),
        ],
      ),
    );
  }
}

class _InvoiceStatusBadge extends StatelessWidget {
  const _InvoiceStatusBadge({required this.status});
  final InvoicePaymentStatus status;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      InvoicePaymentStatus.unpaid => ('Unpaid', const Color(0xFFF59E0B)),
      InvoicePaymentStatus.partiallyPaid => (
        'Partially paid',
        const Color(0xFF3B82F6),
      ),
      InvoicePaymentStatus.paid => ('Paid', const Color(0xFF10B981)),
      InvoicePaymentStatus.overdue => ('Overdue', const Color(0xFFEF4444)),
    };
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(scale: animation, child: child),
      ),
      child: Container(
        key: ValueKey(status),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.3), width: 1),
        ),
        child: Text(
          _tr(context, label),
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w600,
            fontSize: 12,
          ),
        ),
      ),
    );
  }
}

class _RecordPaymentSheet extends ConsumerStatefulWidget {
  const _RecordPaymentSheet({required this.businessId, required this.invoice});
  final String businessId;
  final Invoice invoice;
  @override
  ConsumerState<_RecordPaymentSheet> createState() =>
      _RecordPaymentSheetState();
}

class _RecordPaymentSheetState extends ConsumerState<_RecordPaymentSheet> {
  final _formKey = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String _method = 'Cash';
  bool _saving = false;

  int get _remaining =>
      ref.read(invoiceRepositoryProvider).balance(widget.invoice);
  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final amountPaise = _parseRupees(_amount.text);
      await ref
          .read(invoiceRepositoryProvider)
          .recordPayment(
            businessId: widget.businessId,
            invoiceId: widget.invoice.id,
            amountPaise: amountPaise,
            method: _method,
            note: _note.text.trim().isEmpty ? null : _note.text.trim(),
          );

      try {
        final db = ref.read(databaseProvider);
        final updatedInvoice = await (db.select(
          db.invoices,
        )..where((i) => i.id.equals(widget.invoice.id))).getSingleOrNull();
        final customer = updatedInvoice == null
            ? null
            : await (db.select(db.customers)
                    ..where((c) => c.id.equals(updatedInvoice.customerId)))
                  .getSingleOrNull();
        final latestPayment =
            await (db.select(db.payments)
                  ..where((p) => p.invoiceId.equals(widget.invoice.id))
                  ..orderBy([(p) => OrderingTerm.desc(p.createdAt)]))
                .get()
                .then((list) => list.firstOrNull);

        if (updatedInvoice != null && latestPayment != null) {
          final totalPaise =
              updatedInvoice.subtotalPaise +
              updatedInvoice.interestPaise -
              updatedInvoice.discountPaise;
          final remainingPaise = totalPaise - updatedInvoice.paidPaise;
          final isFullyPaid = remainingPaise <= 0;

          await ref
              .read(notificationServiceProvider)
              .notifyPaymentRecorded(
                payment: latestPayment,
                invoice: updatedInvoice,
                customer: customer,
                isFullyPaid: isFullyPaid,
              );
        }
      } catch (_) {}

      ref.read(syncWorkerProvider).syncBusiness(widget.businessId);

      if (mounted) {
        Navigator.pop(context);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _cleanErrorMessage(
                error,
                _tr(context, 'Could not record payment'),
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  bool get _isDirty => _amount.text.isNotEmpty || _note.text.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isDirty && !_saving,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop || _saving) return;
        final discard = await _showDiscardChangesDialog(context);
        if (discard && context.mounted) {
          Navigator.pop(context);
        }
      },
      child: SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              24,
              20,
              24,
              20 +
                  MediaQuery.viewInsetsOf(context).bottom +
                  MediaQuery.paddingOf(context).bottom,
            ),
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _tr(context, 'Record payment'),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text('${_tr(context, "Due")}: ${_rupees(_remaining)}'),
                  const SizedBox(height: 20),
                  TextFormField(
                    controller: _amount,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: _tr(context, 'Amount received (₹)'),
                    ),
                    onChanged: (_) => setState(() {}),
                    validator: (value) {
                      if (_remaining <= 0) {
                        return _tr(
                          context,
                          'This invoice is already fully paid.',
                        );
                      }
                      if (value == null ||
                          !RegExp(
                            r'^\d+(\.\d{1,2})?$',
                          ).hasMatch(value.trim())) {
                        return _tr(
                          context,
                          'Enter a valid amount, such as 125 or 125.50.',
                        );
                      }
                      final parsed = _parseRupees(value);
                      if (parsed <= 0) {
                        return _tr(
                          context,
                          'Amount must be greater than zero.',
                        );
                      }
                      if (parsed > _remaining) {
                        return '${_tr(context, 'Payment cannot exceed')} ${_rupees(_remaining)}.';
                      }
                      return null;
                    },
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _saving
                          ? null
                          : () {
                              setState(() {
                                _amount.text =
                                    (_remaining / 100).toStringAsFixed(2);
                              });
                            },
                      child: Text(_tr(context, 'Use full balance')),
                    ),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    initialValue: _method,
                    decoration: InputDecoration(
                      labelText: _tr(context, 'Payment method'),
                    ),
                    items: [
                      DropdownMenuItem(
                        value: 'Cash',
                        child: Text(_tr(context, 'Cash')),
                      ),
                      DropdownMenuItem(
                        value: 'UPI',
                        child: Text(_tr(context, 'UPI')),
                      ),
                      DropdownMenuItem(
                        value: 'Bank transfer',
                        child: Text(_tr(context, 'Bank transfer')),
                      ),
                      DropdownMenuItem(
                        value: 'Other',
                        child: Text(_tr(context, 'Other')),
                      ),
                    ],
                    onChanged: (value) => setState(() => _method = value!),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _note,
                    decoration: InputDecoration(
                      labelText: _tr(context, 'Note (optional)'),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(
                      _saving
                          ? _tr(context, 'Recording...')
                          : _tr(context, 'Confirm payment'),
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
}

class _CreateInvoiceSheet extends ConsumerStatefulWidget {
  const _CreateInvoiceSheet({
    required this.businessId,
    required this.customerId,
  });
  final String businessId;
  final String customerId;
  @override
  ConsumerState<_CreateInvoiceSheet> createState() =>
      _CreateInvoiceSheetState();
}

class _CreateInvoiceSheetState extends ConsumerState<_CreateInvoiceSheet> {
  final _formKey = GlobalKey<FormState>();
  final List<_InvoiceItemDraft> _items = [_InvoiceItemDraft()];
  final _discount = TextEditingController();
  final _interest = TextEditingController();
  final _notes = TextEditingController();
  DateTime? _dueAt;
  bool _saving = false;
  String? _paperReceiptImage;
  File? _paperReceiptFile;

  @override
  void dispose() {
    for (final item in _items) {
      item.dispose();
    }
    _discount.dispose();
    _interest.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickReceipt(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: source,
        imageQuality: 65,
        maxWidth: 1024,
        maxHeight: 1024,
      );
      if (picked != null && mounted) {
        final bytes = await picked.readAsBytes();
        try {
          final appDir = await getApplicationDocumentsDirectory();
          final receiptsDir = Directory('${appDir.path}/receipts');
          if (!receiptsDir.existsSync()) {
            receiptsDir.createSync(recursive: true);
          }
          final localFile = File(
            '${receiptsDir.path}/receipt_new_${DateTime.now().millisecondsSinceEpoch}.jpg',
          );
          await localFile.writeAsBytes(bytes);
          setState(() {
            _paperReceiptFile = localFile;
            _paperReceiptImage = localFile.path;
          });
        } catch (_) {
          setState(() {
            _paperReceiptFile = File(picked.path);
            _paperReceiptImage = picked.path;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _cleanErrorMessage(e, _tr(context, 'Unable to select image')),
            ),
          ),
        );
      }
    }
  }

  void _showPickOptionsSheet(BuildContext context) {
    final theme = Theme.of(context);
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _tr(context, 'Attach Paper Receipt'),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.camera_alt_rounded,
                    color: theme.colorScheme.primary,
                  ),
                ),
                title: Text(_tr(context, 'Take Photo')),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickReceipt(ImageSource.camera);
                },
              ),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.secondaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.photo_library_rounded,
                    color: theme.colorScheme.secondary,
                  ),
                ),
                title: Text(_tr(context, 'Choose from Gallery')),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickReceipt(ImageSource.gallery);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildReceiptThumbnail(String raw) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('data:image/') || trimmed.length > 500) {
      try {
        final base64Data = trimmed.contains(',')
            ? trimmed.split(',').last
            : trimmed;
        return Image.memory(base64Decode(base64Data), fit: BoxFit.cover);
      } catch (_) {}
    }
    final file = File(trimmed);
    if (file.existsSync()) {
      return Image.file(file, fit: BoxFit.cover);
    }
    return const Icon(Icons.receipt_long, size: 28);
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final invoiceId = await ref
          .read(invoiceRepositoryProvider)
          .createInvoice(
            businessId: widget.businessId,
            customerId: widget.customerId,
            items: _items.map((item) => item.toInput()).toList(),
            discountPaise: _parseOptionalRupees(_discount.text),
            interestPaise: _parseOptionalRupees(_interest.text),
            dueAt: _dueAt,
            notes: _notes.text,
            paperReceiptImage: _paperReceiptImage,
          );

      try {
        final db = ref.read(databaseProvider);
        final createdInvoice = await (db.select(
          db.invoices,
        )..where((i) => i.id.equals(invoiceId))).getSingleOrNull();
        final customer = await (db.select(
          db.customers,
        )..where((c) => c.id.equals(widget.customerId))).getSingleOrNull();

        if (createdInvoice != null) {
          await ref
              .read(notificationServiceProvider)
              .notifyInvoiceCreated(createdInvoice, customer);
        }
      } catch (_) {}

      ref.read(syncWorkerProvider).syncBusiness(widget.businessId);

      if (mounted) {
        Navigator.pop(context);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _cleanErrorMessage(
                error,
                _tr(context, 'Could not create invoice'),
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _selectDueDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _dueAt ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (selected != null && mounted) setState(() => _dueAt = selected);
  }

  bool get _isDirty =>
      _items.any(
        (i) => i.description.text.isNotEmpty || i.unitPrice.text.isNotEmpty,
      ) ||
      _discount.text.isNotEmpty ||
      _interest.text.isNotEmpty ||
      _notes.text.isNotEmpty ||
      _paperReceiptImage != null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subtotalPaise = _items.fold<int>(
      0,
      (sum, i) => sum + i.lineTotalPaise,
    );
    final discountPaise = _tryParseRupees(_discount.text);
    final interestPaise = _tryParseRupees(_interest.text);
    final grandTotalPaise = (subtotalPaise - discountPaise + interestPaise)
        .clamp(0, 1 << 62);
    return PopScope(
      canPop: !_isDirty && !_saving,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop || _saving) return;
        final discard = await _showDiscardChangesDialog(context);
        if (discard && context.mounted) {
          Navigator.pop(context);
        }
      },
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.95,
        minChildSize: 0.6,
        maxChildSize: 0.96,
        builder: (context, scrollController) => SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              24,
              12,
              24,
              16 + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Form(
              key: _formKey,
              child: ListView(
                controller: scrollController,
                children: <Widget>[
                  Text(
                    _tr(context, 'Create invoice'),
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 14),

                  ...List.generate(
                    _items.length,
                    (index) => _InvoiceItemEditor(
                      key: ObjectKey(_items[index]),
                      draft: _items[index],
                      itemNumber: index + 1,
                      canRemove: _items.length > 1,
                      onChanged: () => setState(() {}),
                      onRemove: () => setState(() {
                        final removed = _items.removeAt(index);
                        removed.dispose();
                      }),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: theme.colorScheme.primary,
                          backgroundColor: theme.colorScheme.primary.withValues(
                            alpha: 0.08,
                          ),
                          side: BorderSide(
                            color: theme.colorScheme.primary.withValues(
                              alpha: 0.35,
                            ),
                            width: 1,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                        ),
                        onPressed: _saving
                            ? null
                            : () => setState(
                                () => _items.add(_InvoiceItemDraft()),
                              ),
                        icon: const Icon(
                          Icons.add_circle_outline_rounded,
                          size: 18,
                        ),
                        label: Text(
                          _tr(context, 'Add Another Item'),
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                    ),
                  ),

                  TextFormField(
                    controller: _discount,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: _tr(context, 'Discount (₹)'),
                      hintText: '0.00',
                      prefixIcon: _buildCircularFieldIcon(
                        context,
                        icon: Icons.discount_outlined,
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 46,
                        minHeight: 36,
                      ),
                      filled: true,
                      fillColor: theme.colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.35),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: theme.colorScheme.primary,
                          width: 1.5,
                        ),
                      ),
                    ),
                    validator: (val) {
                      final nonNegErr = _optionalNonNegativeAmountValidator(
                        val,
                      );
                      if (nonNegErr != null) return nonNegErr;
                      if (val != null && val.trim().isNotEmpty) {
                        final disc = _parseRupees(val);
                        if (disc > subtotalPaise) {
                          return _tr(
                            context,
                            'Discount cannot exceed invoice subtotal',
                          );
                        }
                      }
                      return null;
                    },
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 12),

                  TextFormField(
                    controller: _interest,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: _tr(context, 'Extra charge (₹)'),
                      hintText: '0.00',
                      prefixIcon: _buildCircularFieldIcon(
                        context,
                        icon: Icons.percent_rounded,
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 46,
                        minHeight: 36,
                      ),
                      filled: true,
                      fillColor: theme.colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.35),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: theme.colorScheme.primary,
                          width: 1.5,
                        ),
                      ),
                    ),
                    validator: _optionalNonNegativeAmountValidator,
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 12),

                  TextFormField(
                    controller: _notes,
                    minLines: 1,
                    maxLines: 3,
                    decoration: InputDecoration(
                      labelText: _tr(context, 'Notes'),
                      hintText: _tr(context, 'Add any additional notes...'),
                      prefixIcon: _buildCircularFieldIcon(
                        context,
                        icon: Icons.description_outlined,
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 46,
                        minHeight: 36,
                      ),
                      filled: true,
                      fillColor: theme.colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.35),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: theme.colorScheme.primary,
                          width: 1.5,
                        ),
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 12),

                  _DatePickerField(
                    label: _tr(context, 'Payment Due Date'),
                    selectedDate: _dueAt,
                    onTap: _saving ? () {} : _selectDueDate,
                    onClear: () => setState(() => _dueAt = null),
                  ),
                  const SizedBox(height: 14),

                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _tr(context, 'Paper Receipt (Optional)'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (_paperReceiptImage != null &&
                          _paperReceiptImage!.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surfaceContainerHighest
                                .withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: theme.colorScheme.primary.withValues(
                                alpha: 0.35,
                              ),
                              width: 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: SizedBox(
                                  width: 48,
                                  height: 48,
                                  child:
                                      _paperReceiptFile != null &&
                                          _paperReceiptFile!.existsSync()
                                      ? Image.file(
                                          _paperReceiptFile!,
                                          fit: BoxFit.cover,
                                        )
                                      : _buildReceiptThumbnail(
                                          _paperReceiptImage!,
                                        ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _tr(context, 'Receipt Attached'),
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.bold,
                                            color: theme.colorScheme.primary,
                                          ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _tr(context, 'Tap to change or remove'),
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                            fontSize: 11,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.edit_outlined, size: 20),
                                tooltip: _tr(context, 'Change Photo'),
                                onPressed: _saving
                                    ? null
                                    : () => _showPickOptionsSheet(context),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                icon: Icon(
                                  Icons.delete_outline_rounded,
                                  color: theme.colorScheme.error,
                                  size: 20,
                                ),
                                tooltip: _tr(context, 'Remove Receipt'),
                                onPressed: _saving
                                    ? null
                                    : () {
                                        setState(() {
                                          _paperReceiptImage = null;
                                          _paperReceiptFile = null;
                                        });
                                      },
                              ),
                            ],
                          ),
                        )
                      else
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: theme.colorScheme.primary,
                                  backgroundColor: theme
                                      .colorScheme
                                      .surfaceContainerHighest
                                      .withValues(alpha: 0.35),
                                  side: BorderSide(
                                    color: theme.colorScheme.outlineVariant
                                        .withValues(alpha: 0.4),
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 12,
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.camera_alt_outlined,
                                  size: 18,
                                ),
                                label: Text(
                                  _tr(context, 'Take Photo'),
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                onPressed: _saving
                                    ? null
                                    : () => _pickReceipt(ImageSource.camera),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: theme.colorScheme.primary,
                                  backgroundColor: theme
                                      .colorScheme
                                      .surfaceContainerHighest
                                      .withValues(alpha: 0.35),
                                  side: BorderSide(
                                    color: theme.colorScheme.outlineVariant
                                        .withValues(alpha: 0.4),
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 12,
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.photo_library_outlined,
                                  size: 18,
                                ),
                                label: Text(
                                  _tr(context, 'Choose from Gallery'),
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                onPressed: _saving
                                    ? null
                                    : () => _pickReceipt(ImageSource.gallery),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primaryContainer.withValues(
                        alpha: 0.35,
                      ),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: theme.colorScheme.primary.withValues(alpha: 0.3),
                        width: 1,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _tr(context, 'Grand Total'),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                        Text(
                          _rupees(grandTotalPaise),
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  SizedBox(
                    height: 50,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: theme.colorScheme.primary,
                        foregroundColor: theme.colorScheme.onPrimary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: _saving ? null : _save,
                      icon: _saving
                          ? SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: theme.colorScheme.onPrimary,
                              ),
                            )
                          : const Icon(Icons.check_circle_rounded, size: 20),
                      label: Text(
                        _saving
                            ? _tr(context, 'Creating Invoice...')
                            : _tr(context, 'Create Invoice'),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InvoiceItemDraft {
  final description = TextEditingController();
  final quantity = TextEditingController(text: '1');
  final unitPrice = TextEditingController();

  int get quantityMilliunits => _parseQuantityMilliunits(quantity.text);
  int get lineTotalPaise =>
      quantityMilliunits * _tryParseRupees(unitPrice.text) ~/ 1000;
  InvoiceLineInput toInput() => InvoiceLineInput(
    description: description.text,
    quantityMilliunits: quantityMilliunits,
    unitPricePaise: _parseOptionalRupees(unitPrice.text),
  );
  void dispose() {
    description.dispose();
    quantity.dispose();
    unitPrice.dispose();
  }
}

class _InvoiceItemEditor extends StatelessWidget {
  const _InvoiceItemEditor({
    super.key,
    required this.draft,
    required this.itemNumber,
    required this.canRemove,
    required this.onChanged,
    required this.onRemove,
  });
  final _InvoiceItemDraft draft;
  final int itemNumber;
  final bool canRemove;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.35,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
          width: 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: theme.colorScheme.primary.withValues(alpha: 0.3),
                      width: 1,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.sell_outlined,
                        size: 13,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '${_tr(context, 'Item')} #$itemNumber',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: theme.colorScheme.primary,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                if (canRemove)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: _tr(context, 'Remove item'),
                    onPressed: onRemove,
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      color: theme.colorScheme.error.withValues(alpha: 0.85),
                      size: 20,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: draft.description,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: _tr(context, 'Item / Service Description *'),
                hintText: _tr(context, 'Enter item or service description'),
                prefixIcon: _buildCircularFieldIcon(
                  context,
                  icon: Icons.edit_note_rounded,
                ),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 46,
                  minHeight: 36,
                ),
                filled: true,
                fillColor: theme.colorScheme.surface.withValues(alpha: 0.5),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.4,
                    ),
                  ),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.4,
                    ),
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(
                    color: theme.colorScheme.primary,
                    width: 1.5,
                  ),
                ),
              ),
              validator: _required,
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 2,
                  child: TextFormField(
                    controller: draft.quantity,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: _tr(context, 'Qty *'),
                      hintText: '1',
                      prefixIcon: _buildCircularFieldIcon(
                        context,
                        icon: Icons.tag_rounded,
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 46,
                        minHeight: 36,
                      ),
                      filled: true,
                      fillColor: theme.colorScheme.surface.withValues(
                        alpha: 0.5,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: theme.colorScheme.primary,
                          width: 1.5,
                        ),
                      ),
                    ),
                    validator: _quantityValidator,
                    onChanged: (_) => onChanged(),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 3,
                  child: TextFormField(
                    controller: draft.unitPrice,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: _tr(context, 'Unit Price (₹) *'),
                      hintText: '0.00',
                      prefixIcon: _buildCircularFieldIcon(context, text: '₹'),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 46,
                        minHeight: 36,
                      ),
                      filled: true,
                      fillColor: theme.colorScheme.surface.withValues(
                        alpha: 0.5,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: theme.colorScheme.primary,
                          width: 1.5,
                        ),
                      ),
                    ),
                    validator: _amountValidator,
                    onChanged: (_) => onChanged(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 4, right: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _tr(context, 'Line Total'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(
                    _rupees(draft.lineTotalPaise),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AddCustomerSheet extends ConsumerStatefulWidget {
  const _AddCustomerSheet({required this.businessId});
  final String businessId;
  @override
  ConsumerState<_AddCustomerSheet> createState() => _AddCustomerSheetState();
}

class _AddCustomerSheetState extends ConsumerState<_AddCustomerSheet> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  bool _saving = false;
  bool _verifyingPhone = false;
  bool _phoneValid = false;
  bool _pickingContact = false;
  String? _phoneError;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _pickFromContacts() async {
    setState(() {
      _pickingContact = true;
      _phoneError = null;
    });

    try {
      final contactService = ref.read(contactServiceProvider);
      final contact = await contactService.pickSingleContact();
      if (!mounted || contact == null) {
        // User cancelled or pressed back
        return;
      }

      final name = contact.name.trim();
      final chosenNumber = contact.phone.trim();

      if (chosenNumber.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(_tr(context, 'No phone number found')),
              duration: const Duration(seconds: 2),
            ),
          );
        }
      }

      final normalized = ContactService.normalizePhone(chosenNumber);

      // Check if this contact already exists as a OneBill customer
      if (normalized.isNotEmpty) {
        final db = ref.read(databaseProvider);
        final existing =
            await (db.select(db.customers)..where(
                  (c) =>
                      c.businessId.equals(widget.businessId) &
                      c.phone.equals(normalized) &
                      c.deletedAt.isNull(),
                ))
                .getSingleOrNull();

        if (existing != null && mounted) {
          Navigator.pop(context, existing);
          return;
        }
      }

      // Populate form for new customer
      if (mounted) {
        setState(() {
          if (name.isNotEmpty) {
            _name.text = name;
          }
          if (normalized.isNotEmpty) {
            _phone.text = normalized;
          } else if (chosenNumber.isNotEmpty) {
            _phone.text = chosenNumber;
          }
        });
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_tr(context, 'Unable to access contacts')),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _pickingContact = false);
      }
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _verifyingPhone = true;
      _phoneError = null;
      _phoneValid = false;
    });

    final normalized = ContactService.normalizePhone(_phone.text);
    if (!RegExp(r'^[0-9]{7,15}$').hasMatch(normalized)) {
      if (mounted) {
        setState(() {
          _verifyingPhone = false;
          _phoneError = _tr(
            context,
            'Enter a valid phone number (7 to 15 digits).',
          );
        });
      }
      return;
    }

    try {
      final db = ref.read(databaseProvider);
      final existing =
          await (db.select(db.customers)..where(
                (c) =>
                    c.businessId.equals(widget.businessId) &
                    c.phone.equals(normalized) &
                    c.deletedAt.isNull(),
              ))
              .getSingleOrNull();

      if (existing != null) {
        if (mounted) {
          setState(() {
            _verifyingPhone = false;
            _phoneError = 'Customer with this number already exists';
          });
        }
        return;
      }
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _verifyingPhone = false;
      _phoneValid = true;
      _saving = true;
    });

    try {
      await ref
          .read(customerRepositoryProvider)
          .create(
            businessId: widget.businessId,
            name: _name.text,
            phone: normalized,
          );

      if (mounted) {
        Navigator.pop(context);
      }
    } catch (error) {
      if (mounted) {
        final msg = error
            .toString()
            .replaceAll('ArgumentError: ', '')
            .replaceAll('StateError: ', '');
        setState(() {
          _phoneError = msg;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  bool get _isDirty =>
      _name.text.trim().isNotEmpty || _phone.text.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return PopScope(
      canPop: !_isDirty && !_saving && !_verifyingPhone && !_pickingContact,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop || _saving || _verifyingPhone || _pickingContact) return;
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
            32 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _tr(context, 'Add customer'),
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 20),
                OutlinedButton.icon(
                  onPressed: (_saving || _verifyingPhone || _pickingContact)
                      ? null
                      : _pickFromContacts,
                  icon: _pickingContact
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.contacts_outlined),
                  label: Text(_tr(context, 'Add from Contacts')),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    const Expanded(child: Divider()),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        _tr(context, 'OR'),
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant.withValues(
                            alpha: 0.7,
                          ),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const Expanded(child: Divider()),
                  ],
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _name,
                  decoration: InputDecoration(
                    labelText: _tr(context, 'Customer name'),
                    prefixIcon: const Icon(Icons.person_outline_rounded),
                  ),
                  validator: _required,
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  onChanged: (_) {
                    setState(() {
                      if (_phoneError != null) {
                        _phoneError = null;
                      }
                    });
                  },
                  decoration: InputDecoration(
                    labelText: _tr(context, 'Mobile number'),
                    prefixIcon: const Icon(Icons.phone_outlined),
                    errorText: _phoneError,
                    suffixIcon: _verifyingPhone
                        ? const Padding(
                            padding: EdgeInsets.all(12),
                            child: SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : _phoneValid
                        ? const Icon(
                            Icons.check_circle_rounded,
                            color: Color(0xFF10B981),
                          )
                        : _phoneError != null
                        ? const Icon(
                            Icons.error_outline_rounded,
                            color: Color(0xFFEF4444),
                          )
                        : null,
                  ),
                  validator: _required,
                ),
                if (_phoneError != null) ...[
                  const SizedBox(height: 8),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 300),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.errorContainer.withValues(
                        alpha: 0.5,
                      ),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: theme.colorScheme.error.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          size: 18,
                          color: theme.colorScheme.error,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _phoneError!,
                            style: TextStyle(
                              color: theme.colorScheme.onErrorContainer,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: (_saving || _verifyingPhone || _pickingContact)
                      ? null
                      : _save,
                  child: Text(
                    _verifyingPhone
                        ? _tr(context, 'Verifying number...')
                        : _saving
                        ? _tr(context, 'Saving...')
                        : _tr(context, 'Save customer'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyCustomers extends StatelessWidget {
  const _EmptyCustomers();
  @override
  Widget build(BuildContext context) => const _EmptyState(
    icon: Icons.people_outline_rounded,
    title: 'No customers yet',
    message: 'Add your first customer to begin creating invoices.',
  );
}

class _LoadingScreen extends StatelessWidget {
  const _LoadingScreen();
  @override
  Widget build(BuildContext context) => const _SkeletonListLoader(itemCount: 6);
}

class _ErrorScreen extends StatelessWidget {
  const _ErrorScreen({
    required this.message,
    this.onRetry,
    this.onSignOut,
  });
  final String message;
  final VoidCallback? onRetry;
  final VoidCallback? onSignOut;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  size: 56,
                  color: Theme.of(context).colorScheme.error,
                ),
                const SizedBox(height: 16),
                Text(
                  _tr(context, 'Unable to Load Workspace'),
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                if (onRetry != null || onSignOut != null) ...[
                  const SizedBox(height: 24),
                  if (onRetry != null)
                    FilledButton.icon(
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh),
                      label: Text(_tr(context, 'Retry')),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                    ),
                  if (onSignOut != null) ...[
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: onSignOut,
                      icon: const Icon(Icons.logout),
                      label: Text(_tr(context, 'Sign Out')),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

String? _required(String? value) =>
    value == null || value.trim().isEmpty ? 'This field is required.' : null;

String? _emailValidator(String? value) =>
    value == null ||
        !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(value.trim())
    ? 'Enter a valid email address.'
    : null;

String? _optionalEmailValidator(String? value) =>
    value == null || value.trim().isEmpty ? null : _emailValidator(value);

String? _passwordValidator(String? value) =>
    value == null || value.length < 8 ? 'Use at least 8 characters.' : null;

String? _phoneValidator(String? value) {
  if (value == null || value.trim().isEmpty) return null;
  final digits = value.replaceAll(RegExp(r'[^0-9]'), '');
  return RegExp(r'^[0-9]{7,15}$').hasMatch(digits)
      ? null
      : 'Enter a valid phone number (7 to 15 digits).';
}

String? _amountValidator(String? value) {
  if (value == null ||
      !RegExp(r'^\d{1,12}(\.\d{1,2})?$').hasMatch(value.trim())) {
    return 'Enter a valid amount, such as 125 or 125.50.';
  }
  return _parseRupees(value) > 0 ? null : 'Amount must be greater than zero.';
}

String? _nonNegativeAmountValidator(String? value) {
  if (value == null ||
      !RegExp(r'^\d{1,12}(\.\d{1,2})?$').hasMatch(value.trim())) {
    return 'Enter a valid amount, such as 0 or 125.50.';
  }
  return _parseRupees(value) >= 0 ? null : 'Amount cannot be negative.';
}

String? _optionalNonNegativeAmountValidator(String? value) =>
    value == null || value.trim().isEmpty
    ? null
    : _nonNegativeAmountValidator(value);

String? _quantityValidator(String? value) {
  if (value == null ||
      !RegExp(r'^\d{1,9}(\.\d{1,3})?$').hasMatch(value.trim()) ||
      _parseQuantityMilliunits(value) <= 0) {
    return 'Enter a quantity greater than zero.';
  }
  return null;
}

int _parseRupees(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return 0;
  if (!RegExp(r'^\d{1,12}(\.\d+)?$').hasMatch(trimmed)) return 0;
  final parts = trimmed.split('.');
  final rupees = int.tryParse(parts.first) ?? 0;
  final paise = parts.length == 1
      ? 0
      : (int.tryParse(parts[1].length > 2 ? parts[1].substring(0, 2) : parts[1].padRight(2, '0')) ?? 0);
  return rupees * 100 + paise;
}

int _parseOptionalRupees(String value) =>
    value.trim().isEmpty ? 0 : _parseRupees(value);

int _tryParseRupees(String value) => _parseRupees(value);

int _parseQuantityMilliunits(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return 0;
  if (!RegExp(r'^\d{1,9}(\.\d+)?$').hasMatch(trimmed)) return 0;
  final parts = trimmed.split('.');
  final whole = int.tryParse(parts.first) ?? 0;
  final fraction = parts.length == 1
      ? 0
      : (int.tryParse(parts[1].length > 3 ? parts[1].substring(0, 3) : parts[1].padRight(3, '0')) ?? 0);
  return whole * 1000 + fraction;
}

final _indianIntFormat = NumberFormat.decimalPattern('en_IN');

String _rupees(int paise) {
  final sign = paise < 0 ? '-' : '';
  final absolute = paise.abs();
  final whole = _indianIntFormat.format(absolute ~/ 100);
  final frac = (absolute % 100).toString().padLeft(2, '0');
  return '$sign₹$whole.$frac';
}

String _date(DateTime value) =>
    '${value.day.toString().padLeft(2, '0')}/${value.month.toString().padLeft(2, '0')}/${value.year}';
String _monthLabel(DateTime value) {
  const names = <String>[
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  return '${names[value.month - 1]} ${value.year}';
}

String _quantity(int milliunits) =>
    (milliunits / 1000).toStringAsFixed(milliunits % 1000 == 0 ? 0 : 3);

class _OverdueInvoicesSheet extends ConsumerWidget {
  const _OverdueInvoicesSheet({
    required this.businessId,
    this.isOverdueOnly = false,
  });
  final String businessId;
  final bool isOverdueOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final database = ref.watch(databaseProvider);
    final invoiceRepo = ref.watch(invoiceRepositoryProvider);
    final theme = Theme.of(context);

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (context, scrollController) {
        return StreamBuilder<List<Invoice>>(
          stream:
              (database.select(database.invoices)
                    ..where(
                      (i) =>
                          i.businessId.equals(businessId) &
                          i.deletedAt.isNull(),
                    )
                    ..orderBy([(i) => OrderingTerm.desc(i.issuedAt)]))
                  .watch(),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }

            final allInvoices = snapshot.data ?? [];
            final displayedInvoices = isOverdueOnly
                ? allInvoices
                      .where(
                        (inv) =>
                            invoiceRepo.status(inv) ==
                            InvoicePaymentStatus.overdue,
                      )
                      .toList()
                : allInvoices
                      .where((inv) => invoiceRepo.balance(inv) > 0)
                      .toList();

            final totalAmountPaise = displayedInvoices.fold<int>(
              0,
              (sum, inv) => sum + invoiceRepo.balance(inv),
            );

            final title = isOverdueOnly ? 'Overdue Payments' : 'Due Payments';
            final summaryLabel = isOverdueOnly ? 'Total Overdue' : 'Total Due';
            final emptyTitle = isOverdueOnly
                ? 'No overdue invoices'
                : 'No due invoices';

            return SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _tr(context, title),
                                style: theme.textTheme.headlineSmall?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${displayedInvoices.length} ${displayedInvoices.length == 1 ? _tr(context, "invoice") : _tr(context, "invoices")}  •  ${_tr(context, summaryLabel)} ${_rupees(totalAmountPaise)}',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (displayedInvoices.isEmpty)
                      Expanded(
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.check_circle_outline_rounded,
                                size: 48,
                                color: theme.colorScheme.primary,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                _tr(context, emptyTitle),
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _tr(
                                  context,
                                  'All customer payments are up to date.',
                                ),
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    else
                      Expanded(
                        child: ListView.separated(
                          controller: scrollController,
                          itemCount: displayedInvoices.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final invoice = displayedInvoices[index];
                            return _OverdueInvoiceCard(
                              invoice: invoice,
                              invoiceRepo: invoiceRepo,
                              database: database,
                            );
                          },
                        ),
                      ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            _tr(context, summaryLabel),
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            _rupees(totalAmountPaise),
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: theme.colorScheme.error,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _OverdueInvoiceCard extends ConsumerWidget {
  const _OverdueInvoiceCard({
    required this.invoice,
    required this.invoiceRepo,
    required this.database,
  });

  final Invoice invoice;
  final InvoiceRepository invoiceRepo;
  final AppDatabase database;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final balancePaise = invoiceRepo.balance(invoice);
    final dueAt = invoice.dueAt?.toLocal();
    final today = DateTime.now().toLocal();

    int daysOverdue = 0;
    if (dueAt != null) {
      final dueDateStart = DateTime(dueAt.year, dueAt.month, dueAt.day);
      final todayStart = DateTime(today.year, today.month, today.day);
      daysOverdue = todayStart.difference(dueDateStart).inDays;
    }

    return StreamBuilder<Customer?>(
      stream: (database.select(
        database.customers,
      )..where((c) => c.id.equals(invoice.customerId))).watchSingleOrNull(),
      builder: (context, customerSnapshot) {
        final customerName = customerSnapshot.data?.name ?? 'Customer';

        return StreamBuilder<BusinessesData?>(
          stream: (database.select(
            database.businesses,
          )..where((b) => b.id.equals(invoice.businessId))).watchSingleOrNull(),
          builder: (context, bizSnapshot) {
            final bizName = bizSnapshot.data?.name;

            return Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: theme.colorScheme.outlineVariant),
              ),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                onTap: () {
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => _InvoiceDetailsSheet(
                      businessId: invoice.businessId,
                      invoice: invoice,
                    ),
                  );
                },
                title: Row(
                  children: [
                    Expanded(
                      child: Text(
                        customerName,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      _rupees(balancePaise),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ],
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 4),
                    Text(
                      '${invoice.invoiceNumber}${bizName != null ? ' • $bizName' : ''}',
                      style: TextStyle(
                        fontSize: 13,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      dueAt == null
                          ? _tr(context, 'Unpaid')
                          : (daysOverdue > 0
                                ? '${_tr(context, "Due")} ${_date(dueAt)} • $daysOverdue ${daysOverdue == 1 ? _tr(context, "day") : _tr(context, "days")} ${_tr(context, "overdue")}'
                                : '${_tr(context, "Due")} ${_date(dueAt)}'),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: daysOverdue > 0
                            ? theme.colorScheme.error
                            : theme.colorScheme.onSurfaceVariant,
                        fontWeight: daysOverdue > 0
                            ? FontWeight.w600
                            : FontWeight.normal,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          onPressed: () {
                            showModalBottomSheet<void>(
                              context: context,
                              isScrollControlled: true,
                              builder: (_) => _RecordPaymentSheet(
                                businessId: invoice.businessId,
                                invoice: invoice,
                              ),
                            );
                          },
                          icon: const Icon(Icons.payments_outlined, size: 16),
                          label: Text(_tr(context, 'Record payment')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
