import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';

class InvoiceRepository {
  InvoiceRepository(this._database);
  final AppDatabase _database;
  static const _uuid = Uuid();
  static const _maxAmountPaise = 1000000000000;
  static const _maxQuantityMilliunits = 1000000000;
  static const _maxInvoiceItems = 100;
  static const _maxDescriptionLength = 500;
  static const _maxNotesLength = 5000;

  void _validateLineItems(List<InvoiceLineInput> items) {
    if (items.isEmpty) throw ArgumentError('Add at least one invoice item.');
    if (items.length > _maxInvoiceItems) {
      throw ArgumentError(
        'An invoice cannot contain more than $_maxInvoiceItems items.',
      );
    }
    for (final item in items) {
      if (item.description.trim().length > _maxDescriptionLength) {
        throw ArgumentError('Invoice item descriptions are too long.');
      }
      if (item.quantityMilliunits <= 0 ||
          item.quantityMilliunits > _maxQuantityMilliunits) {
        throw ArgumentError(
          'Invoice item quantity is outside the allowed range.',
        );
      }
      if (item.unitPricePaise < 0 ||
          item.unitPricePaise > _maxAmountPaise ||
          item.lineTotalPaise < 0 ||
          item.lineTotalPaise > _maxAmountPaise) {
        throw ArgumentError(
          'Invoice item amount is outside the allowed range.',
        );
      }
    }
  }

  int _sumLineItems(List<InvoiceLineInput> items) {
    var subtotal = 0;
    for (final item in items) {
      if (subtotal > _maxAmountPaise - item.lineTotalPaise) {
        throw ArgumentError('Invoice total is too large.');
      }
      subtotal += item.lineTotalPaise;
    }
    return subtotal;
  }

  void _validateMoney(int value, String field, {bool allowZero = true}) {
    if ((!allowZero && value <= 0) || value < 0 || value > _maxAmountPaise) {
      throw ArgumentError('$field is outside the allowed range.');
    }
  }

  void _validateNotes(String? notes) {
    if (notes != null && notes.trim().length > _maxNotesLength) {
      throw ArgumentError('Invoice notes are too long.');
    }
  }

  int total(Invoice invoice) =>
      invoice.subtotalPaise - invoice.discountPaise + invoice.interestPaise;
  int balance(Invoice invoice) => total(invoice) - invoice.paidPaise;

  InvoicePaymentStatus status(Invoice invoice, {DateTime? now}) {
    if (balance(invoice) <= 0) return InvoicePaymentStatus.paid;
    final today = (now ?? DateTime.now()).toLocal();
    final dueAt = invoice.dueAt?.toLocal();
    if (dueAt != null &&
        DateTime(
          dueAt.year,
          dueAt.month,
          dueAt.day,
        ).isBefore(DateTime(today.year, today.month, today.day))) {
      return InvoicePaymentStatus.overdue;
    }
    return invoice.paidPaise > 0
        ? InvoicePaymentStatus.partiallyPaid
        : InvoicePaymentStatus.unpaid;
  }

  Stream<List<Invoice>> watchInvoicesForCustomer({
    required String businessId,
    required String customerId,
  }) =>
      (_database.select(_database.invoices)
            ..where(
              (invoice) =>
                  invoice.businessId.equals(businessId) &
                  invoice.customerId.equals(customerId) &
                  invoice.deletedAt.isNull(),
            )
            ..orderBy([(invoice) => OrderingTerm.desc(invoice.issuedAt)]))
          .watch();

  Stream<BillingSummary> watchBusinessSummary(String businessId) =>
      (_database.select(_database.invoices)..where(
            (invoice) =>
                invoice.businessId.equals(businessId) &
                invoice.deletedAt.isNull(),
          ))
          .watch()
          .map(BillingSummary.fromInvoices);

  Stream<Invoice?> watchInvoice({
    required String businessId,
    required String invoiceId,
  }) =>
      (_database.select(_database.invoices)..where(
            (i) => i.id.equals(invoiceId) & i.businessId.equals(businessId),
          ))
          .watchSingleOrNull();

  Stream<int> watchOutstandingForCustomer({
    required String businessId,
    required String customerId,
  }) => watchInvoicesForCustomer(businessId: businessId, customerId: customerId)
      .map(
        (invoices) =>
            invoices.fold<int>(0, (sum, invoice) => sum + balance(invoice)),
      );

  Stream<List<Payment>> watchPayments({
    required String businessId,
    required String invoiceId,
  }) =>
      (_database.select(_database.payments)
            ..where(
              (payment) =>
                  payment.businessId.equals(businessId) &
                  payment.invoiceId.equals(invoiceId) &
                  payment.deletedAt.isNull(),
            )
            ..orderBy([(payment) => OrderingTerm.desc(payment.receivedAt)]))
          .watch();

  Stream<List<Payment>> watchAllPayments(String businessId) =>
      (_database.select(_database.payments)
            ..where(
              (p) => p.businessId.equals(businessId) & p.deletedAt.isNull(),
            )
            ..orderBy([(p) => OrderingTerm.desc(p.receivedAt)]))
          .watch();

  Stream<List<InvoiceItem>> watchInvoiceItems(String invoiceId) =>
      (_database.select(_database.invoiceItems)
            ..where((item) => item.invoiceId.equals(invoiceId))
            ..orderBy([(item) => OrderingTerm.asc(item.sortOrder)]))
          .watch();

  Future<String> createInvoice({
    required String businessId,
    required String customerId,
    required List<InvoiceLineInput> items,
    int discountPaise = 0,
    int interestPaise = 0,
    DateTime? dueAt,
    String? notes,
    String? paperReceiptImage,
  }) async {
    _validateLineItems(items);
    _validateMoney(discountPaise, 'Discount');
    _validateMoney(interestPaise, 'Extra charge');
    _validateNotes(notes);
    if (paperReceiptImage != null &&
        paperReceiptImage.length > _maxNotesLength) {
      throw ArgumentError('Receipt image reference is too long.');
    }
    final now = DateTime.now().toUtc();
    final subtotal = _sumLineItems(items);
    if (discountPaise > subtotal + interestPaise) {
      throw ArgumentError('Discount cannot make an invoice total negative.');
    }
    final invoiceId = _uuid.v4();
    await _database.transaction(() async {
      final customer =
          await (_database.select(_database.customers)..where(
                (customer) =>
                    customer.id.equals(customerId) &
                    customer.businessId.equals(businessId) &
                    customer.deletedAt.isNull(),
              ))
              .getSingleOrNull();
      if (customer == null) {
        throw StateError('Customer not found in the active business.');
      }
      final invoiceNumber = await _getNextInvoiceNumber(businessId);
      await _database
          .into(_database.invoices)
          .insert(
            InvoicesCompanion.insert(
              id: invoiceId,
              businessId: businessId,
              customerId: customerId,
              invoiceNumber: invoiceNumber,
              issuedAt: now,
              dueAt: Value(dueAt?.toUtc()),
              subtotalPaise: subtotal,
              discountPaise: Value(discountPaise),
              interestPaise: Value(interestPaise),
              notes: Value(
                notes?.trim().isEmpty ?? true ? null : notes!.trim(),
              ),
              paperReceiptImage: Value(paperReceiptImage),
              createdAt: now,
              updatedAt: now,
            ),
          );

      final itemPayloads = <Map<String, dynamic>>[];
      for (var index = 0; index < items.length; index++) {
        final item = items[index];
        final itemId = _uuid.v4();
        await _database
            .into(_database.invoiceItems)
            .insert(
              InvoiceItemsCompanion.insert(
                id: itemId,
                invoiceId: invoiceId,
                description: item.description.trim(),
                quantityMilliunits: item.quantityMilliunits,
                unitPricePaise: item.unitPricePaise,
                lineTotalPaise: item.lineTotalPaise,
                sortOrder: index,
              ),
            );
        itemPayloads.add({
          'id': itemId,
          'description': item.description.trim().isEmpty
              ? 'Item'
              : item.description.trim(),
          'quantityMilliunits': item.quantityMilliunits <= 0
              ? 1000
              : item.quantityMilliunits,
          'unitPricePaise': item.unitPricePaise,
          'lineTotalPaise': item.lineTotalPaise,
          'sortOrder': index,
        });
      }
      await _database
          .into(_database.syncOperations)
          .insert(
            SyncOperationsCompanion.insert(
              id: _uuid.v4(),
              businessId: Value(businessId),
              entityType: 'invoice',
              entityId: invoiceId,
              operationType: 'InvoiceCreated',
              payloadJson: jsonEncode({
                'invoice': {
                  'id': invoiceId,
                  'businessId': businessId,
                  'customerId': customerId,
                  'invoiceNumber': invoiceNumber,
                  'subtotalPaise': subtotal,
                  'discountPaise': discountPaise,
                  'interestPaise': interestPaise,
                  'paidPaise': 0,
                  'notes': notes,
                  'issuedAt': now.toIso8601String(),
                  'dueAt': dueAt?.toUtc().toIso8601String(),
                  'createdAt': now.toIso8601String(),
                  'updatedAt': now.toIso8601String(),
                },
                'items': itemPayloads,
              }),
              createdAt: now,
            ),
          );
    });
    return invoiceId;
  }

  Future<Invoice> _reconcileInvoicePaid(Invoice invoice, DateTime now) async {
    final payments =
        await (_database.select(_database.payments)..where(
              (p) =>
                  p.invoiceId.equals(invoice.id) &
                  p.businessId.equals(invoice.businessId) &
                  p.deletedAt.isNull(),
            ))
            .get();
    final paid = payments.fold<int>(0, (sum, payment) {
      if (payment.amountPaise < 0 ||
          sum > _maxAmountPaise - payment.amountPaise) {
        throw StateError('Payment totals are invalid for this invoice.');
      }
      return sum + payment.amountPaise;
    });
    if (paid != invoice.paidPaise) {
      await (_database.update(
        _database.invoices,
      )..where((i) => i.id.equals(invoice.id))).write(
        InvoicesCompanion(paidPaise: Value(paid), updatedAt: Value(now)),
      );
      return invoice.copyWith(paidPaise: paid, updatedAt: now);
    }
    return invoice;
  }

  Future<void> recordPayment({
    required String businessId,
    required String invoiceId,
    required int amountPaise,
    required String method,
    String? note,
  }) async {
    _validateMoney(amountPaise, 'Payment amount', allowZero: false);
    if (method.trim().isEmpty || method.trim().length > 100) {
      throw ArgumentError('Payment method is invalid.');
    }
    if (note != null && note.trim().length > _maxNotesLength) {
      throw ArgumentError('Payment note is too long.');
    }
    final now = DateTime.now().toUtc();
    await _database.transaction(() async {
      final invoice =
          await (_database.select(_database.invoices)..where(
                (i) =>
                    i.id.equals(invoiceId) &
                    i.businessId.equals(businessId) &
                    i.deletedAt.isNull(),
              ))
              .getSingleOrNull();
      if (invoice == null) {
        throw StateError('Invoice not found in the active business.');
      }
      final reconciledInvoice = await _reconcileInvoicePaid(invoice, now);
      final remaining = balance(reconciledInvoice);
      if (amountPaise > remaining) {
        throw ArgumentError('Payment cannot exceed the outstanding balance.');
      }
      final paymentId = _uuid.v4();
      await _database
          .into(_database.payments)
          .insert(
            PaymentsCompanion.insert(
              id: paymentId,
              businessId: businessId,
              invoiceId: invoiceId,
              amountPaise: amountPaise,
              method: method,
              note: Value(note),
              receivedAt: now,
              createdAt: now,
            ),
          );
      await (_database.update(
        _database.invoices,
      )..where((i) => i.id.equals(invoiceId))).write(
        InvoicesCompanion(
          paidPaise: Value(reconciledInvoice.paidPaise + amountPaise),
          updatedAt: Value(now),
        ),
      );
      await _database
          .into(_database.syncOperations)
          .insert(
            SyncOperationsCompanion.insert(
              id: _uuid.v4(),
              businessId: Value(businessId),
              entityType: 'payment',
              entityId: paymentId,
              operationType: 'PaymentRecorded',
              payloadJson: jsonEncode({
                'paymentId': paymentId,
                'invoiceId': invoiceId,
              }),
              createdAt: now,
            ),
          );
    });
  }

  Future<void> reversePayment({
    required String businessId,
    required String paymentId,
  }) async {
    final now = DateTime.now().toUtc();
    await _database.transaction(() async {
      final payment =
          await (_database.select(_database.payments)..where(
                (p) =>
                    p.id.equals(paymentId) &
                    p.businessId.equals(businessId) &
                    p.deletedAt.isNull(),
              ))
              .getSingleOrNull();
      if (payment == null) {
        throw StateError('Payment not found or already reversed.');
      }
      final invoice =
          await (_database.select(_database.invoices)..where(
                (i) =>
                    i.id.equals(payment.invoiceId) &
                    i.businessId.equals(businessId),
              ))
              .getSingle();
      final reconciledBefore = await _reconcileInvoicePaid(invoice, now);
      await (_database.update(_database.payments)
            ..where((p) => p.id.equals(paymentId)))
          .write(PaymentsCompanion(deletedAt: Value(now)));
      await _reconcileInvoicePaid(reconciledBefore, now);
      await _database
          .into(_database.syncOperations)
          .insert(
            SyncOperationsCompanion.insert(
              id: _uuid.v4(),
              businessId: Value(businessId),
              entityType: 'payment',
              entityId: paymentId,
              operationType: 'PaymentReversed',
              payloadJson: jsonEncode({
                'id': paymentId,
                'paymentId': paymentId,
                'businessId': businessId,
                'invoiceId': payment.invoiceId,
                'amountPaise': payment.amountPaise,
                'reversedAt': now.toIso8601String(),
                'deletedAt': now.toIso8601String(),
              }),
              createdAt: now,
            ),
          );
      await _database
          .into(_database.syncOperations)
          .insert(
            SyncOperationsCompanion.insert(
              id: _uuid.v4(),
              businessId: Value(businessId),
              entityType: 'invoice',
              entityId: invoice.id,
              operationType: 'InvoiceUpdated',
              payloadJson: jsonEncode({
                'id': invoice.id,
                'businessId': businessId,
              }),
              createdAt: now,
            ),
          );
    });
  }

  Future<void> restoreInvoice({
    required String businessId,
    required String invoiceId,
  }) async {
    final now = DateTime.now().toUtc();
    await _database.transaction(() async {
      final invoice =
          await (_database.select(_database.invoices)..where(
                (entry) =>
                    entry.id.equals(invoiceId) &
                    entry.businessId.equals(businessId) &
                    entry.deletedAt.isNotNull(),
              ))
              .getSingleOrNull();
      if (invoice == null) {
        throw StateError('Deleted invoice not found in the active business.');
      }
      await (_database.update(
        _database.invoices,
      )..where((entry) => entry.id.equals(invoiceId))).write(
        InvoicesCompanion(deletedAt: const Value(null), updatedAt: Value(now)),
      );
      await _database
          .into(_database.syncOperations)
          .insert(
            SyncOperationsCompanion.insert(
              id: _uuid.v4(),
              businessId: Value(businessId),
              entityType: 'invoice',
              entityId: invoiceId,
              operationType: 'InvoiceUpdated',
              payloadJson: jsonEncode({'invoiceId': invoiceId}),
              createdAt: now,
            ),
          );
    });
  }

  Future<void> voidInvoice({
    required String businessId,
    required String invoiceId,
  }) async {
    final now = DateTime.now().toUtc();
    await _database.transaction(() async {
      final invoice =
          await (_database.select(_database.invoices)..where(
                (entry) =>
                    entry.id.equals(invoiceId) &
                    entry.businessId.equals(businessId) &
                    entry.deletedAt.isNull(),
              ))
              .getSingleOrNull();
      if (invoice == null) {
        throw StateError('Invoice not found in the active business.');
      }
      if (invoice.paidPaise > 0) {
        throw StateError('An invoice with payments cannot be voided.');
      }
      await (_database.update(
        _database.invoices,
      )..where((entry) => entry.id.equals(invoiceId))).write(
        InvoicesCompanion(deletedAt: Value(now), updatedAt: Value(now)),
      );
      await _database
          .into(_database.syncOperations)
          .insert(
            SyncOperationsCompanion.insert(
              id: _uuid.v4(),
              businessId: Value(businessId),
              entityType: 'invoice',
              entityId: invoiceId,
              operationType: 'InvoiceVoided',
              payloadJson: jsonEncode({'invoiceId': invoiceId}),
              createdAt: now,
            ),
          );
    });
  }

  Future<void> updateInvoiceDetails({
    required String businessId,
    required String invoiceId,
    required int discountPaise,
    required int interestPaise,
    required DateTime? dueAt,
    required String? notes,
    List<InvoiceLineInput>? items,
    Value<String?> paperReceiptImage = const Value.absent(),
  }) async {
    _validateMoney(discountPaise, 'Discount');
    _validateMoney(interestPaise, 'Extra charge');
    _validateNotes(notes);
    if (paperReceiptImage.present &&
        paperReceiptImage.value != null &&
        paperReceiptImage.value!.length > _maxNotesLength) {
      throw ArgumentError('Receipt image reference is too long.');
    }
    if (items != null) _validateLineItems(items);
    final now = DateTime.now().toUtc();
    await _database.transaction(() async {
      final invoice =
          await (_database.select(_database.invoices)..where(
                (i) =>
                    i.id.equals(invoiceId) &
                    i.businessId.equals(businessId) &
                    i.deletedAt.isNull(),
              ))
              .getSingleOrNull();
      if (invoice == null) throw StateError('Invoice not found.');
      if (invoice.paidPaise > 0) {
        throw StateError('Paid invoices cannot be edited.');
      }
      final subtotal = items == null
          ? invoice.subtotalPaise
          : _sumLineItems(items);
      if (discountPaise > subtotal + interestPaise) {
        throw ArgumentError('Discount cannot make the invoice negative.');
      }
      await (_database.update(
        _database.invoices,
      )..where((i) => i.id.equals(invoiceId))).write(
        InvoicesCompanion(
          subtotalPaise: items == null ? const Value.absent() : Value(subtotal),
          discountPaise: Value(discountPaise),
          interestPaise: Value(interestPaise),
          dueAt: Value(dueAt?.toUtc()),
          notes: Value(notes?.trim().isEmpty ?? true ? null : notes!.trim()),
          paperReceiptImage: paperReceiptImage,
          updatedAt: Value(now),
        ),
      );
      if (items != null) {
        await (_database.delete(
          _database.invoiceItems,
        )..where((i) => i.invoiceId.equals(invoiceId))).go();
        for (var index = 0; index < items.length; index++) {
          final item = items[index];
          await _database
              .into(_database.invoiceItems)
              .insert(
                InvoiceItemsCompanion.insert(
                  id: _uuid.v4(),
                  invoiceId: invoiceId,
                  description: item.description.trim(),
                  quantityMilliunits: item.quantityMilliunits,
                  unitPricePaise: item.unitPricePaise,
                  lineTotalPaise: item.lineTotalPaise,
                  sortOrder: index,
                ),
              );
        }
      }
      await _database
          .into(_database.syncOperations)
          .insert(
            SyncOperationsCompanion.insert(
              id: _uuid.v4(),
              businessId: Value(businessId),
              entityType: 'invoice',
              entityId: invoiceId,
              operationType: 'InvoiceUpdated',
              payloadJson: jsonEncode({'invoiceId': invoiceId}),
              createdAt: now,
            ),
          );
    });
  }

  Future<String> _getNextInvoiceNumber(String businessId) async {
    final existing = await (_database.select(
      _database.invoiceSequences,
    )..where((tbl) => tbl.businessId.equals(businessId))).getSingleOrNull();

    int nextSeq;
    if (existing == null) {
      final allInvoices = await (_database.select(
        _database.invoices,
      )..where((tbl) => tbl.businessId.equals(businessId))).get();
      int maxSeq = 0;
      final regExp = RegExp(r'^OB-(\d+)$');
      for (final inv in allInvoices) {
        final match = regExp.firstMatch(inv.invoiceNumber);
        if (match != null) {
          final val = int.tryParse(match.group(1)!);
          if (val != null && val > maxSeq) {
            maxSeq = val;
          }
        }
      }
      nextSeq = maxSeq + 1;
      await _database
          .into(_database.invoiceSequences)
          .insert(
            InvoiceSequencesCompanion.insert(
              businessId: businessId,
              lastSequence: Value(nextSeq),
            ),
          );
    } else {
      nextSeq = existing.lastSequence + 1;
      await (_database.update(_database.invoiceSequences)
            ..where((tbl) => tbl.businessId.equals(businessId)))
          .write(InvoiceSequencesCompanion(lastSequence: Value(nextSeq)));
    }

    final padded = nextSeq.toString().padLeft(6, '0');
    return 'OB-$padded';
  }
}

class BillingSummary {
  const BillingSummary({
    required this.invoiceCount,
    required this.totalBilledPaise,
    required this.totalReceivedPaise,
    required this.totalOutstandingPaise,
    required this.overduePaise,
    required this.overdueInvoiceCount,
  });

  factory BillingSummary.fromInvoices(List<Invoice> invoices) {
    var billed = 0;
    var received = 0;
    var overdue = 0;
    var overdueCount = 0;
    final today = DateTime.now();
    for (final invoice in invoices) {
      billed +=
          invoice.subtotalPaise - invoice.discountPaise + invoice.interestPaise;
      received += invoice.paidPaise;
      final balance =
          invoice.subtotalPaise -
          invoice.discountPaise +
          invoice.interestPaise -
          invoice.paidPaise;
      final dueAt = invoice.dueAt?.toLocal();
      if (balance > 0 &&
          dueAt != null &&
          DateTime(
            dueAt.year,
            dueAt.month,
            dueAt.day,
          ).isBefore(DateTime(today.year, today.month, today.day))) {
        overdue += balance;
        overdueCount++;
      }
    }
    return BillingSummary(
      invoiceCount: invoices.length,
      totalBilledPaise: billed,
      totalReceivedPaise: received,
      totalOutstandingPaise: billed - received,
      overduePaise: overdue,
      overdueInvoiceCount: overdueCount,
    );
  }

  final int invoiceCount;
  final int totalBilledPaise;
  final int totalReceivedPaise;
  final int totalOutstandingPaise;
  final int overduePaise;
  final int overdueInvoiceCount;
}

enum InvoicePaymentStatus { unpaid, partiallyPaid, paid, overdue }

class InvoiceLineInput {
  const InvoiceLineInput({
    required this.description,
    required this.quantityMilliunits,
    required this.unitPricePaise,
  });
  final String description;
  final int quantityMilliunits;
  final int unitPricePaise;
  int get lineTotalPaise {
    if (description.trim().isEmpty ||
        quantityMilliunits <= 0 ||
        unitPricePaise < 0) {
      throw ArgumentError(
        'Invoice items must have a description, quantity, and valid price.',
      );
    }
    return (quantityMilliunits * unitPricePaise) ~/ 1000;
  }
}
