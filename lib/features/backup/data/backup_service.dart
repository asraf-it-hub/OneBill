import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';

class BackupValidationResult {
  const BackupValidationResult({
    required this.businessName,
    required this.exportedAt,
    required this.customersCount,
    required this.invoicesCount,
    required this.invoiceItemsCount,
    required this.paymentsCount,
    required this.incomeCount,
    required this.expensesCount,
    required this.paperReceiptsCount,
  });

  final String businessName;
  final DateTime? exportedAt;
  final int customersCount;
  final int invoicesCount;
  final int invoiceItemsCount;
  final int paymentsCount;
  final int incomeCount;
  final int expensesCount;
  final int paperReceiptsCount;
}

class BackupService {
  BackupService(this._db);
  final AppDatabase _db;
  static const _uuid = Uuid();

  Future<String> exportBusiness(String businessId) async {
    final businesses = await (_db.select(
      _db.businesses,
    )..where((b) => b.id.equals(businessId))).get();

    final customers =
        await (_db.select(_db.customers)..where(
              (c) => c.businessId.equals(businessId) & c.deletedAt.isNull(),
            ))
            .get();

    final invoices =
        await (_db.select(_db.invoices)..where(
              (i) => i.businessId.equals(businessId) & i.deletedAt.isNull(),
            ))
            .get();

    final invoiceIds = invoices.map((i) => i.id).toList();

    List<InvoiceItem> invoiceItems = [];
    if (invoiceIds.isNotEmpty) {
      invoiceItems = await (_db.select(
        _db.invoiceItems,
      )..where((it) => it.invoiceId.isIn(invoiceIds))).get();
    }

    final payments =
        await (_db.select(_db.payments)..where(
              (p) => p.businessId.equals(businessId) & p.deletedAt.isNull(),
            ))
            .get();

    final income =
        await (_db.select(_db.incomeEntries)..where(
              (e) => e.businessId.equals(businessId) & e.deletedAt.isNull(),
            ))
            .get();

    final expenses =
        await (_db.select(_db.expenses)..where(
              (e) => e.businessId.equals(businessId) & e.deletedAt.isNull(),
            ))
            .get();
    final paperReceipts =
        await (_db.select(_db.paperReceipts)..where(
              (r) => r.businessId.equals(businessId) & r.deletedAt.isNull(),
            ))
            .get();

    String dt(DateTime v) => v.toUtc().toIso8601String();
    String? dtOpt(DateTime? v) => v?.toUtc().toIso8601String();
    final receiptBackups = <Map<String, Object?>>[];
    for (final receipt in paperReceipts) {
      String? imageBase64;
      try {
        final file = File(receipt.imagePath);
        if (await file.exists()) {
          imageBase64 = base64Encode(await file.readAsBytes());
        }
      } catch (_) {}
      receiptBackups.add({
        'id': receipt.id,
        'customerId': receipt.customerId,
        'remoteImageUrl': receipt.remoteImageUrl,
        'notes': receipt.notes,
        'receiptDate': dt(receipt.receiptDate),
        'createdAt': dt(receipt.createdAt),
        'updatedAt': dt(receipt.updatedAt),
        'imageBase64': imageBase64,
      });
    }

    final invoiceBackups = <Map<String, Object?>>[];
    for (final i in invoices) {
      String? receiptImage = i.paperReceiptImage;
      if (receiptImage != null && receiptImage.trim().isNotEmpty) {
        final trimmed = receiptImage.trim();
        if (!trimmed.startsWith('data:image/') && !trimmed.startsWith('http')) {
          try {
            final file = File(trimmed);
            if (await file.exists()) {
              receiptImage =
                  'data:image/jpeg;base64,${base64Encode(await file.readAsBytes())}';
            }
          } catch (_) {}
        }
      }
      invoiceBackups.add({
        'id': i.id,
        'customerId': i.customerId,
        'invoiceNumber': i.invoiceNumber,
        'issuedAt': dt(i.issuedAt),
        'dueAt': dtOpt(i.dueAt),
        'subtotalPaise': i.subtotalPaise,
        'discountPaise': i.discountPaise,
        'interestPaise': i.interestPaise,
        'paidPaise': i.paidPaise,
        'notes': i.notes,
        'paperReceiptImage': receiptImage,
        'createdAt': dt(i.createdAt),
        'updatedAt': dt(i.updatedAt),
      });
    }

    return const JsonEncoder.withIndent('  ').convert({
      'app': 'OneBill',
      'format': 'onebill-backup-v2',
      'exportedAt': dt(DateTime.now()),
      'businessId': businessId,
      'businesses': businesses
          .map(
            (b) => {
              'id': b.id,
              'name': b.name,
              'ownerName': b.ownerName,
              'businessType': b.businessType,
              'phone': b.phone,
              'email': b.email,
              'address': b.address,
              'upiId': b.upiId,
              'upiName': b.upiName,
              'paymentQrImage': b.paymentQrImage,
              'logoImage': b.logoImage,
              'website': b.website,
              'gstin': b.gstin,
              'invoiceNotes': b.invoiceNotes,
              'termsAndConditions': b.termsAndConditions,
              'tagline': b.tagline,
              'preferredLanguage': b.preferredLanguage,
              'createdAt': dt(b.createdAt),
              'updatedAt': dt(b.updatedAt),
            },
          )
          .toList(),
      'customers': customers
          .map(
            (c) => {
              'id': c.id,
              'name': c.name,
              'phone': c.phone,
              'email': c.email,
              'notes': c.notes,
              'createdAt': dt(c.createdAt),
              'updatedAt': dt(c.updatedAt),
            },
          )
          .toList(),
      'invoices': invoiceBackups,
      'invoiceItems': invoiceItems
          .map(
            (it) => {
              'id': it.id,
              'invoiceId': it.invoiceId,
              'description': it.description,
              'quantityMilliunits': it.quantityMilliunits,
              'unitPricePaise': it.unitPricePaise,
              'lineTotalPaise': it.lineTotalPaise,
              'sortOrder': it.sortOrder,
            },
          )
          .toList(),
      'payments': payments
          .map(
            (p) => {
              'id': p.id,
              'invoiceId': p.invoiceId,
              'amountPaise': p.amountPaise,
              'method': p.method,
              'note': p.note,
              'receivedAt': dt(p.receivedAt),
              'createdAt': dt(p.createdAt),
            },
          )
          .toList(),
      'income': income
          .map(
            (e) => {
              'id': e.id,
              'amountPaise': e.amountPaise,
              'description': e.description,
              'incomeDate': dt(e.incomeDate),
              'createdAt': dt(e.createdAt),
              'updatedAt': dt(e.updatedAt),
            },
          )
          .toList(),
      'expenses': expenses
          .map(
            (e) => {
              'id': e.id,
              'amountPaise': e.amountPaise,
              'category': e.category,
              'description': e.description,
              'expenseDate': dt(e.expenseDate),
              'createdAt': dt(e.createdAt),
              'updatedAt': dt(e.updatedAt),
            },
          )
          .toList(),
      'paperReceipts': receiptBackups,
    });
  }

  Future<File> exportToFile(String businessId, {String? businessName}) async {
    final jsonString = await exportBusiness(businessId);
    final tempDir = await getTemporaryDirectory();
    // Keep exports in a business-scoped directory so account deletion can
    // remove files created by this app without touching unrelated temporary
    // files owned by the operating system or another account.
    final businessExportDirectory = Directory(
      '${tempDir.path}/onebill_backups/$businessId',
    );
    await businessExportDirectory.create(recursive: true);
    final safeName = (businessName ?? 'business').replaceAll(
      RegExp(r'[^a-zA-Z0-9_\-]'),
      '_',
    );
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final file = File(
      '${businessExportDirectory.path}/onebill_backup_${safeName}_$timestamp.json',
    );
    await file.writeAsString(jsonString);
    return file;
  }

  BackupValidationResult validateBackup(String jsonStr) {
    const maxBytes = 50 * 1024 * 1024;
    const maxRecordsPerCollection = 100000;
    const maxStringLength = 10000;
    if (jsonStr.length > maxBytes) {
      throw const FormatException('Backup file is too large (maximum 50 MB).');
    }
    if (jsonStr.length * 3 > maxBytes) {
      var byteCount = 0;
      for (final rune in jsonStr.runes) {
        byteCount += rune <= 0x7F
            ? 1
            : rune <= 0x7FF
            ? 2
            : rune <= 0xFFFF
            ? 3
            : 4;
        if (byteCount > maxBytes) {
          throw const FormatException(
            'Backup file is too large (maximum 50 MB).',
          );
        }
      }
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(jsonStr);
    } catch (_) {
      throw const FormatException(
        'The selected file is not a valid JSON document.',
      );
    }

    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid OneBill backup file format.');
    }

    final format = decoded['format'] as String?;
    if (format != 'onebill-backup-v1' && format != 'onebill-backup-v2') {
      throw const FormatException('Unrecognized OneBill backup format.');
    }

    bool isId(Object? value) =>
        value is String &&
        value.length <= 128 &&
        RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]*$').hasMatch(value);
    String? stringValue(
      Object? value,
      String field, {
      int maxLength = maxStringLength,
    }) {
      if (value == null) return null;
      if (value is! String || value.length > maxLength) {
        throw FormatException('Invalid or oversized backup field: $field.');
      }
      return value;
    }

    void requireId(Object? value, String field) {
      if (!isId(value)) throw FormatException('Invalid backup ID: $field.');
    }

    void requireList(String key, List? value) {
      if (value == null) return;
      if (value.length > maxRecordsPerCollection) {
        throw FormatException('Too many records in backup collection: $key.');
      }
      for (final item in value) {
        if (item is! Map) throw FormatException('Invalid record in $key.');
      }
    }

    int nonNegativeInt(Object? value, String field) {
      if (value is! num ||
          !value.isFinite ||
          value < 0 ||
          value > 9000000000000000) {
        throw FormatException('Invalid amount in backup field: $field.');
      }
      return value.toInt();
    }

    int positiveInt(Object? value, String field) {
      final parsed = nonNegativeInt(value, field);
      if (parsed <= 0) {
        throw FormatException(
          'Amount must be positive in backup field: $field.',
        );
      }
      return parsed;
    }

    final businesses = decoded['businesses'] as List? ?? [];
    String bizName = 'Unknown Business';
    if (businesses.isNotEmpty && businesses.first is Map) {
      bizName = (businesses.first['name'] as String?)?.trim() ?? bizName;
    }

    final customers = decoded['customers'] as List? ?? [];
    final invoices = decoded['invoices'] as List? ?? [];
    final invoiceItems = decoded['invoiceItems'] as List? ?? [];
    final payments = decoded['payments'] as List? ?? [];
    final income = decoded['income'] as List? ?? [];
    final expenses = decoded['expenses'] as List? ?? [];
    final paperReceipts = decoded['paperReceipts'] as List? ?? [];
    for (final entry in {
      'businesses': businesses,
      'customers': customers,
      'invoices': invoices,
      'invoiceItems': invoiceItems,
      'payments': payments,
      'income': income,
      'expenses': expenses,
      'paperReceipts': paperReceipts,
    }.entries) {
      requireList(entry.key, entry.value);
    }
    for (final entry in {
      'businesses': businesses,
      'customers': customers,
      'invoices': invoices,
      'invoiceItems': invoiceItems,
      'payments': payments,
      'income': income,
      'expenses': expenses,
      'paperReceipts': paperReceipts,
    }.entries) {
      for (final item in entry.value) {
        final map = Map<String, dynamic>.from(item as Map);
        for (final field in map.entries) {
          if (field.value is String) {
            final isImageField =
                field.key == 'imageBase64' ||
                field.key == 'paymentQrImage' ||
                field.key == 'logoImage' ||
                field.key == 'paperReceiptImage';
            stringValue(
              field.value,
              '${entry.key}.${field.key}',
              maxLength: isImageField ? 45 * 1024 * 1024 : maxStringLength,
            );
          }
        }
      }
    }
    final businessIds = <String>{};
    for (final item in businesses) {
      final map = Map<String, dynamic>.from(item as Map);
      requireId(map['id'], 'businesses.id');
      if (!businessIds.add(map['id'] as String)) {
        throw const FormatException('Duplicate business ID in backup.');
      }
      stringValue(map['name'], 'businesses.name');
    }
    final customerIds = <String>{};
    for (final item in customers) {
      final map = Map<String, dynamic>.from(item as Map);
      requireId(map['id'], 'customers.id');
      if (!customerIds.add(map['id'] as String)) {
        throw const FormatException('Duplicate customer ID in backup.');
      }
      stringValue(map['name'], 'customers.name');
      stringValue(map['phone'], 'customers.phone');
      stringValue(map['email'], 'customers.email');
      stringValue(map['notes'], 'customers.notes');
    }
    final invoiceIds = <String>{};
    for (final item in invoices) {
      final map = Map<String, dynamic>.from(item as Map);
      requireId(map['id'], 'invoices.id');
      if (!invoiceIds.add(map['id'] as String)) {
        throw const FormatException('Duplicate invoice ID in backup.');
      }
      final subtotal = nonNegativeInt(
        map['subtotalPaise'],
        'invoices.subtotalPaise',
      );
      final discount = nonNegativeInt(
        map['discountPaise'] ?? 0,
        'invoices.discountPaise',
      );
      final interest = nonNegativeInt(
        map['interestPaise'] ?? 0,
        'invoices.interestPaise',
      );
      final paid = nonNegativeInt(map['paidPaise'] ?? 0, 'invoices.paidPaise');
      if (discount > subtotal + interest ||
          paid > subtotal - discount + interest) {
        throw const FormatException('Invoice totals are invalid in backup.');
      }
      requireId(map['customerId'], 'invoices.customerId');
      stringValue(map['invoiceNumber'], 'invoices.invoiceNumber');
      stringValue(map['notes'], 'invoices.notes');
    }
    for (final item in invoiceItems) {
      final map = Map<String, dynamic>.from(item as Map);
      requireId(map['id'], 'invoiceItems.id');
      requireId(map['invoiceId'], 'invoiceItems.invoiceId');
      nonNegativeInt(
        map['quantityMilliunits'],
        'invoiceItems.quantityMilliunits',
      );
      nonNegativeInt(map['unitPricePaise'], 'invoiceItems.unitPricePaise');
      nonNegativeInt(map['lineTotalPaise'], 'invoiceItems.lineTotalPaise');
    }
    for (final item in payments) {
      final map = Map<String, dynamic>.from(item as Map);
      requireId(map['id'], 'payments.id');
      requireId(map['invoiceId'], 'payments.invoiceId');
      positiveInt(map['amountPaise'], 'payments.amountPaise');
    }
    for (final item in [...income, ...expenses]) {
      final map = Map<String, dynamic>.from(item as Map);
      requireId(map['id'], 'financial-record.id');
      positiveInt(map['amountPaise'], 'financial-record.amountPaise');
    }
    for (final item in paperReceipts) {
      final map = Map<String, dynamic>.from(item as Map);
      requireId(map['id'], 'paperReceipts.id');
      requireId(map['customerId'], 'paperReceipts.customerId');
      stringValue(
        map['imageBase64'],
        'paperReceipts.imageBase64',
        maxLength: 45 * 1024 * 1024,
      );
    }

    DateTime? exportedAt;
    final dtStr = decoded['exportedAt'] as String?;
    if (dtStr != null) {
      exportedAt = DateTime.tryParse(dtStr);
    }

    return BackupValidationResult(
      businessName: bizName,
      exportedAt: exportedAt,
      customersCount: customers.length,
      invoicesCount: invoices.length,
      invoiceItemsCount: invoiceItems.length,
      paymentsCount: payments.length,
      incomeCount: income.length,
      expensesCount: expenses.length,
      paperReceiptsCount: paperReceipts.length,
    );
  }

  Future<BackupValidationResult> restoreBusiness({
    required String targetBusinessId,
    required String jsonStr,
  }) async {
    final validation = validateBackup(jsonStr);
    final decoded = jsonDecode(jsonStr);
    if (decoded is! Map) {
      throw const FormatException('Invalid backup file structure.');
    }

    // Restores are always additive copies. Reusing IDs would allow an old
    // backup to silently overwrite newer records in the target business.

    final now = DateTime.now().toUtc();
    final customers = (decoded['customers'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final invoices = (decoded['invoices'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final invoiceItems = (decoded['invoiceItems'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final payments = (decoded['payments'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final incomeEntries = (decoded['income'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final expenses = (decoded['expenses'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final paperReceipts = (decoded['paperReceipts'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    await _db.transaction(() async {
      final customerIdMap = <String, String>{};
      final invoiceIdMap = <String, String>{};
      final invoiceItemIdMap = <String, String>{
        for (final item in invoiceItems)
          if ((item['id'] as String?)?.trim().isNotEmpty == true)
            (item['id'] as String).trim(): _uuid.v4(),
      };

      // 1. Restore Customers
      for (final c in customers) {
        final originalId = (c['id'] as String?)?.trim() ?? '';
        final name = (c['name'] as String?)?.trim() ?? 'Customer';
        final phone = (c['phone'] as String?)?.trim() ?? '';
        final email = (c['email'] as String?)?.trim();
        final notes = (c['notes'] as String?)?.trim();
        final createdAt =
            DateTime.tryParse(c['createdAt'] as String? ?? '')?.toUtc() ?? now;
        final updatedAt =
            DateTime.tryParse(c['updatedAt'] as String? ?? '')?.toUtc() ?? now;

        final existingById = originalId.isNotEmpty
            ? await (_db.select(_db.customers)..where(
                  (cust) =>
                      cust.businessId.equals(targetBusinessId) &
                      cust.id.equals(originalId),
                )).getSingleOrNull()
            : null;
        final existingByPhone = phone.isNotEmpty
            ? await (_db.select(_db.customers)..where(
                  (cust) =>
                      cust.businessId.equals(targetBusinessId) &
                      cust.phone.equals(phone) &
                      cust.deletedAt.isNull(),
                )).getSingleOrNull()
            : null;
        final existing = existingById ?? existingByPhone;
        final effectiveId =
            existing?.id ?? (originalId.isNotEmpty ? originalId : _uuid.v4());
        if (originalId.isNotEmpty) {
          customerIdMap[originalId] = effectiveId;
        }

        await _db
            .into(_db.customers)
            .insertOnConflictUpdate(
              CustomersCompanion.insert(
                id: effectiveId,
                businessId: targetBusinessId,
                name: name,
                phone: phone,
                email: Value(email?.isEmpty == true ? null : email),
                notes: Value(notes?.isEmpty == true ? null : notes),
                createdAt: createdAt,
                updatedAt: updatedAt,
              ),
            );

        if (existing == null) {
          await _db
              .into(_db.syncOperations)
              .insert(
                SyncOperationsCompanion.insert(
                  id: _uuid.v4(),
                  businessId: Value(targetBusinessId),
                  entityType: 'customer',
                  entityId: effectiveId,
                  operationType: 'CustomerCreated',
                  payloadJson: jsonEncode({
                    'customer': {
                      'id': effectiveId,
                      'businessId': targetBusinessId,
                      'name': name,
                      'phone': phone,
                      'email': email,
                      'notes': notes,
                      'createdAt': createdAt.toIso8601String(),
                      'updatedAt': updatedAt.toIso8601String(),
                    },
                  }),
                  createdAt: now,
                ),
              );
        }
      }

      String? fallbackCustomerId;
      Future<String> ensureCustomerId(String originalCustId) async {
        if (originalCustId.isNotEmpty &&
            customerIdMap.containsKey(originalCustId)) {
          return customerIdMap[originalCustId]!;
        }
        if (originalCustId.isNotEmpty) {
          final found =
              await (_db.select(_db.customers)..where(
                    (c) =>
                        c.id.equals(originalCustId) &
                        c.businessId.equals(targetBusinessId),
                  ))
                  .getSingleOrNull();
          if (found != null) {
            customerIdMap[originalCustId] = found.id;
            return found.id;
          }
        }
        if (fallbackCustomerId != null) return fallbackCustomerId!;
        fallbackCustomerId = _uuid.v4();
        await _db
            .into(_db.customers)
            .insertOnConflictUpdate(
              CustomersCompanion.insert(
                id: fallbackCustomerId!,
                businessId: targetBusinessId,
                name: 'Restored Customer',
                phone: '',
                createdAt: now,
                updatedAt: now,
              ),
            );
        await _db
            .into(_db.syncOperations)
            .insert(
              SyncOperationsCompanion.insert(
                id: _uuid.v4(),
                businessId: Value(targetBusinessId),
                entityType: 'customer',
                entityId: fallbackCustomerId!,
                operationType: 'CustomerCreated',
                payloadJson: jsonEncode({
                  'id': fallbackCustomerId,
                  'businessId': targetBusinessId,
                  'name': 'Restored Customer',
                  'phone': '',
                  'createdAt': now.toIso8601String(),
                  'updatedAt': now.toIso8601String(),
                  'expectedVersion': 1,
                }),
                createdAt: now,
              ),
            );
        if (originalCustId.isNotEmpty) {
          customerIdMap[originalCustId] = fallbackCustomerId!;
        }
        return fallbackCustomerId!;
      }

      // 2. Restore Invoices
      for (final inv in invoices) {
        final originalId = (inv['id'] as String?)?.trim() ?? '';
        final invoiceNumber =
            (inv['invoiceNumber'] as String?)?.trim().isNotEmpty == true
            ? (inv['invoiceNumber'] as String).trim()
            : 'INV-${DateTime.now().millisecondsSinceEpoch}';

        final existingById = originalId.isNotEmpty
            ? await (_db.select(_db.invoices)..where(
                  (i) =>
                      i.businessId.equals(targetBusinessId) &
                      i.id.equals(originalId),
                )).getSingleOrNull()
            : null;
        final existingByNumber = await (_db.select(_db.invoices)..where(
              (i) =>
                  i.businessId.equals(targetBusinessId) &
                  i.invoiceNumber.equals(invoiceNumber),
            )).getSingleOrNull();
        final existing = existingById ?? existingByNumber;
        final effectiveId =
            existing?.id ?? (originalId.isNotEmpty ? originalId : _uuid.v4());
        if (originalId.isNotEmpty) {
          invoiceIdMap[originalId] = effectiveId;
        }

        final originalCustomerId = (inv['customerId'] as String?)?.trim() ?? '';
        final customerId = await ensureCustomerId(originalCustomerId);

        final issuedAt =
            DateTime.tryParse(inv['issuedAt'] as String? ?? '')?.toUtc() ?? now;
        final dueAt = DateTime.tryParse(inv['dueAt'] as String? ?? '')?.toUtc();
        final subtotal = (inv['subtotalPaise'] as num?)?.toInt() ?? 0;
        final discount = (inv['discountPaise'] as num?)?.toInt() ?? 0;
        final interest = (inv['interestPaise'] as num?)?.toInt() ?? 0;
        final paid = (inv['paidPaise'] as num?)?.toInt() ?? 0;
        final notes = (inv['notes'] as String?)?.trim();
        final receipt = (inv['paperReceiptImage'] as String?)?.trim();
        String? localReceiptPath = receipt;
        if (receipt != null && receipt.isNotEmpty) {
          if (receipt.startsWith('data:image/') || receipt.length > 500) {
            try {
              final appDirectory = await getApplicationDocumentsDirectory();
              final receiptsDir = Directory('${appDirectory.path}/receipts');
              await receiptsDir.create(recursive: true);
              final base64Data =
                  receipt.contains(',') ? receipt.split(',').last : receipt;
              final bytes = base64Decode(base64Data);
              final file = File('${receiptsDir.path}/receipt_$effectiveId.jpg');
              await file.writeAsBytes(bytes, flush: true);
              localReceiptPath = file.path;
            } catch (_) {}
          }
        }
        final createdAt =
            DateTime.tryParse(inv['createdAt'] as String? ?? '')?.toUtc() ??
            now;
        final updatedAt =
            DateTime.tryParse(inv['updatedAt'] as String? ?? '')?.toUtc() ??
            now;

        await _db
            .into(_db.invoices)
            .insertOnConflictUpdate(
              InvoicesCompanion.insert(
                id: effectiveId,
                businessId: targetBusinessId,
                customerId: customerId,
                invoiceNumber: invoiceNumber,
                issuedAt: issuedAt,
                dueAt: Value(dueAt),
                subtotalPaise: subtotal,
                discountPaise: Value(discount),
                interestPaise: Value(interest),
                paidPaise: Value(paid),
                notes: Value(notes?.isEmpty == true ? null : notes),
                paperReceiptImage: Value(
                  localReceiptPath?.isEmpty == true ? null : localReceiptPath,
                ),
                createdAt: createdAt,
                updatedAt: updatedAt,
              ),
            );

        if (existing == null) {
          await _db
              .into(_db.syncOperations)
              .insert(
                SyncOperationsCompanion.insert(
                  id: _uuid.v4(),
                  businessId: Value(targetBusinessId),
                  entityType: 'invoice',
                  entityId: effectiveId,
                  operationType: 'InvoiceCreated',
                  payloadJson: jsonEncode({
                    'invoice': {
                      'id': effectiveId,
                      'businessId': targetBusinessId,
                      'customerId': customerId,
                      'invoiceNumber': invoiceNumber,
                      'subtotalPaise': subtotal,
                      'discountPaise': discount,
                      'interestPaise': interest,
                      'paidPaise': paid,
                      'notes': notes,
                      'issuedAt': issuedAt.toIso8601String(),
                      'dueAt': dueAt?.toIso8601String(),
                      'createdAt': createdAt.toIso8601String(),
                      'updatedAt': updatedAt.toIso8601String(),
                    },
                    'items': invoiceItems
                        .where((item) => item['invoiceId'] == originalId)
                        .map(
                          (item) => {
                            'id': invoiceItemIdMap[item['id']] ?? _uuid.v4(),
                            'invoiceId': effectiveId,
                            'description': item['description'],
                            'quantityMilliunits': item['quantityMilliunits'],
                            'unitPricePaise': item['unitPricePaise'],
                            'lineTotalPaise': item['lineTotalPaise'],
                            'sortOrder': item['sortOrder'],
                          },
                        )
                        .toList(),
                  }),
                  createdAt: now,
                ),
              );
        }
      }

      // 3. Restore Invoice Items
      for (final it in invoiceItems) {
        final originalInvoiceId = (it['invoiceId'] as String?)?.trim() ?? '';
        final effectiveInvoiceId =
            invoiceIdMap[originalInvoiceId] ?? originalInvoiceId;
        final invoiceExists =
            (invoiceIdMap.values.contains(effectiveInvoiceId)) ||
            ((await (_db.select(_db.invoices)
                      ..where((i) => i.id.equals(effectiveInvoiceId)))
                    .getSingleOrNull()) !=
                null);
        if (!invoiceExists) continue;

        final originalItemId = (it['id'] as String?)?.trim() ?? '';
        final existingItem = originalItemId.isNotEmpty
            ? await (_db.select(_db.invoiceItems)
                  ..where((item) => item.id.equals(originalItemId)))
                .getSingleOrNull()
            : null;
        final itemId =
            existingItem?.id ??
            (invoiceItemIdMap[originalItemId] ??
                (originalItemId.isNotEmpty ? originalItemId : _uuid.v4()));
        final description = (it['description'] as String?)?.trim() ?? 'Item';
        final quantity = (it['quantityMilliunits'] as num?)?.toInt() ?? 1000;
        final unitPrice = (it['unitPricePaise'] as num?)?.toInt() ?? 0;
        final lineTotal =
            (it['lineTotalPaise'] as num?)?.toInt() ??
            (quantity * unitPrice ~/ 1000);
        final sortOrder = (it['sortOrder'] as num?)?.toInt() ?? 0;

        await _db
            .into(_db.invoiceItems)
            .insertOnConflictUpdate(
              InvoiceItemsCompanion.insert(
                id: itemId,
                invoiceId: effectiveInvoiceId,
                description: description,
                quantityMilliunits: quantity,
                unitPricePaise: unitPrice,
                lineTotalPaise: lineTotal,
                sortOrder: sortOrder,
              ),
            );
      }

      // 4. Restore Payments
      for (final p in payments) {
        final originalInvoiceId = (p['invoiceId'] as String?)?.trim() ?? '';
        final effectiveInvoiceId =
            invoiceIdMap[originalInvoiceId] ?? originalInvoiceId;
        final invoiceExists =
            (invoiceIdMap.values.contains(effectiveInvoiceId)) ||
            ((await (_db.select(_db.invoices)
                      ..where((i) => i.id.equals(effectiveInvoiceId)))
                    .getSingleOrNull()) !=
                null);
        if (!invoiceExists) continue;

        final originalPaymentId = (p['id'] as String?)?.trim() ?? '';
        final existingPayment = originalPaymentId.isNotEmpty
            ? await (_db.select(_db.payments)
                  ..where((pm) => pm.id.equals(originalPaymentId)))
                .getSingleOrNull()
            : null;
        final paymentId =
            existingPayment?.id ??
            (originalPaymentId.isNotEmpty ? originalPaymentId : _uuid.v4());
        final amount = (p['amountPaise'] as num?)?.toInt() ?? 0;
        final method = (p['method'] as String?)?.trim() ?? 'Cash';
        final note = (p['note'] as String?)?.trim();
        final receivedAt =
            DateTime.tryParse(p['receivedAt'] as String? ?? '')?.toUtc() ?? now;
        final createdAt =
            DateTime.tryParse(p['createdAt'] as String? ?? '')?.toUtc() ?? now;

        await _db
            .into(_db.payments)
            .insertOnConflictUpdate(
              PaymentsCompanion.insert(
                id: paymentId,
                businessId: targetBusinessId,
                invoiceId: effectiveInvoiceId,
                amountPaise: amount,
                method: method,
                note: Value(note?.isEmpty == true ? null : note),
                receivedAt: receivedAt,
                createdAt: createdAt,
              ),
            );

        if (existingPayment == null) {
          await _db
              .into(_db.syncOperations)
              .insert(
                SyncOperationsCompanion.insert(
                  id: _uuid.v4(),
                  businessId: Value(targetBusinessId),
                  entityType: 'payment',
                  entityId: paymentId,
                  operationType: 'PaymentRecorded',
                  payloadJson: jsonEncode({'paymentId': paymentId}),
                  createdAt: now,
                ),
              );
        }
      }

      // The payment rows are authoritative. Never carry a stale exported
      // paidPaise counter into the restored invoice.
      for (final restoredInvoiceId in invoiceIdMap.values) {
        final restoredPayments =
            await (_db.select(_db.payments)..where(
                  (p) =>
                      p.invoiceId.equals(restoredInvoiceId) &
                      p.businessId.equals(targetBusinessId) &
                      p.deletedAt.isNull(),
                ))
                .get();
        final paid = restoredPayments.fold<int>(
          0,
          (sum, payment) => sum + payment.amountPaise,
        );
        await (_db.update(
          _db.invoices,
        )..where((i) => i.id.equals(restoredInvoiceId))).write(
          InvoicesCompanion(paidPaise: Value(paid), updatedAt: Value(now)),
        );
      }

      // Bump InvoiceSequences past any restored OB-XXXXXX invoice number so
      // future invoices never collide with restored numbers.
      final obPattern = RegExp(r'^OB-(\d+)$');
      var maxRestoredSeq = 0;
      for (final inv in invoices) {
        final numStr = (inv['invoiceNumber'] as String?)?.trim() ?? '';
        final match = obPattern.firstMatch(numStr);
        if (match != null) {
          final parsed = int.tryParse(match.group(1)!);
          if (parsed != null && parsed > maxRestoredSeq) {
            maxRestoredSeq = parsed;
          }
        }
      }
      if (maxRestoredSeq > 0) {
        final existingSeq = await (_db.select(
          _db.invoiceSequences,
        )..where((s) => s.businessId.equals(targetBusinessId)))
            .getSingleOrNull();
        if (existingSeq == null) {
          await _db.into(_db.invoiceSequences).insert(
            InvoiceSequencesCompanion.insert(
              businessId: targetBusinessId,
              lastSequence: Value(maxRestoredSeq),
            ),
          );
        } else if (maxRestoredSeq > existingSeq.lastSequence) {
          await (_db.update(_db.invoiceSequences)
                ..where((s) => s.businessId.equals(targetBusinessId)))
              .write(InvoiceSequencesCompanion(
                lastSequence: Value(maxRestoredSeq),
              ));
        }
      }

      // 5. Restore Income Entries
      for (final inc in incomeEntries) {
        final originalIncomeId = (inc['id'] as String?)?.trim() ?? '';
        final existingIncome = originalIncomeId.isNotEmpty
            ? await (_db.select(_db.incomeEntries)
                  ..where((e) =>
                      e.id.equals(originalIncomeId) &
                      e.businessId.equals(targetBusinessId)))
                .getSingleOrNull()
            : null;
        final incomeId =
            existingIncome?.id ??
            (originalIncomeId.isNotEmpty ? originalIncomeId : _uuid.v4());
        final amount = (inc['amountPaise'] as num?)?.toInt() ?? 0;
        final description = (inc['description'] as String?)?.trim();
        final incomeDate =
            DateTime.tryParse(inc['incomeDate'] as String? ?? '')?.toUtc() ??
            now;
        final createdAt =
            DateTime.tryParse(inc['createdAt'] as String? ?? '')?.toUtc() ??
            now;
        final updatedAt =
            DateTime.tryParse(inc['updatedAt'] as String? ?? '')?.toUtc() ??
            now;

        await _db
            .into(_db.incomeEntries)
            .insertOnConflictUpdate(
              IncomeEntriesCompanion.insert(
                id: incomeId,
                businessId: targetBusinessId,
                amountPaise: amount,
                description: Value(
                  description?.isEmpty == true ? null : description,
                ),
                incomeDate: incomeDate,
                createdAt: createdAt,
                updatedAt: updatedAt,
              ),
            );

        if (existingIncome == null) {
          await _db
              .into(_db.syncOperations)
              .insert(
                SyncOperationsCompanion.insert(
                  id: _uuid.v4(),
                  businessId: Value(targetBusinessId),
                  entityType: 'income',
                  entityId: incomeId,
                  operationType: 'IncomeCreated',
                  payloadJson: jsonEncode({'incomeId': incomeId}),
                  createdAt: now,
                ),
              );
        }
      }

      // 6. Restore Expenses
      for (final exp in expenses) {
        final originalExpenseId = (exp['id'] as String?)?.trim() ?? '';
        final existingExpense = originalExpenseId.isNotEmpty
            ? await (_db.select(_db.expenses)
                  ..where((e) =>
                      e.id.equals(originalExpenseId) &
                      e.businessId.equals(targetBusinessId)))
                .getSingleOrNull()
            : null;
        final expenseId =
            existingExpense?.id ??
            (originalExpenseId.isNotEmpty ? originalExpenseId : _uuid.v4());
        final amount = (exp['amountPaise'] as num?)?.toInt() ?? 0;
        final category = (exp['category'] as String?)?.trim() ?? 'General';
        final description = (exp['description'] as String?)?.trim();
        final expenseDate =
            DateTime.tryParse(exp['expenseDate'] as String? ?? '')?.toUtc() ??
            now;
        final createdAt =
            DateTime.tryParse(exp['createdAt'] as String? ?? '')?.toUtc() ??
            now;
        final updatedAt =
            DateTime.tryParse(exp['updatedAt'] as String? ?? '')?.toUtc() ??
            now;

        await _db
            .into(_db.expenses)
            .insertOnConflictUpdate(
              ExpensesCompanion.insert(
                id: expenseId,
                businessId: targetBusinessId,
                amountPaise: amount,
                category: category,
                description: Value(
                  description?.isEmpty == true ? null : description,
                ),
                expenseDate: expenseDate,
                createdAt: createdAt,
                updatedAt: updatedAt,
              ),
            );

        if (existingExpense == null) {
          await _db
              .into(_db.syncOperations)
              .insert(
                SyncOperationsCompanion.insert(
                  id: _uuid.v4(),
                  businessId: Value(targetBusinessId),
                  entityType: 'expense',
                  entityId: expenseId,
                  operationType: 'ExpenseCreated',
                  payloadJson: jsonEncode({'expenseId': expenseId}),
                  createdAt: now,
                ),
              );
        }
      }

      // 7. Restore paper receipt metadata and embedded image files.
      if (paperReceipts.isNotEmpty) {
        final receiptDirectory = Directory(
          '${(await getApplicationDocumentsDirectory()).path}/receipts',
        );
        await receiptDirectory.create(recursive: true);
        for (final receipt in paperReceipts) {
          final originalCustomerId =
              (receipt['customerId'] as String?)?.trim() ?? '';
          final customerId = await ensureCustomerId(originalCustomerId);
          final originalReceiptId = (receipt['id'] as String?)?.trim() ?? '';
          final existingReceipt = originalReceiptId.isNotEmpty
              ? await (_db.select(_db.paperReceipts)
                    ..where((r) =>
                        r.id.equals(originalReceiptId) &
                        r.businessId.equals(targetBusinessId)))
                  .getSingleOrNull()
              : null;
          final receiptId =
              existingReceipt?.id ??
              (originalReceiptId.isNotEmpty ? originalReceiptId : _uuid.v4());
          final imagePath = '${receiptDirectory.path}/$receiptId.jpg';
          final imageBase64 = (receipt['imageBase64'] as String?)?.trim();
          var imageAvailable = false;
          if (imageBase64 != null && imageBase64.isNotEmpty) {
            try {
              await File(
                imagePath,
              ).writeAsBytes(base64Decode(imageBase64), flush: true);
              imageAvailable = true;
            } catch (_) {}
          }
          final createdAt =
              DateTime.tryParse(
                receipt['createdAt'] as String? ?? '',
              )?.toUtc() ??
              now;
          final updatedAt =
              DateTime.tryParse(
                receipt['updatedAt'] as String? ?? '',
              )?.toUtc() ??
              now;
          await _db
              .into(_db.paperReceipts)
              .insertOnConflictUpdate(
                PaperReceiptsCompanion.insert(
                  id: receiptId,
                  businessId: targetBusinessId,
                  customerId: customerId,
                  imagePath: imagePath,
                  remoteImageUrl: Value(receipt['remoteImageUrl'] as String?),
                  notes: Value(receipt['notes'] as String?),
                  receiptDate:
                      DateTime.tryParse(
                        receipt['receiptDate'] as String? ?? '',
                      )?.toUtc() ??
                      now,
                  createdAt: createdAt,
                  updatedAt: updatedAt,
                ),
              );
          if (imageAvailable && existingReceipt == null) {
            await _db
                .into(_db.syncOperations)
                .insert(
                  SyncOperationsCompanion.insert(
                    id: _uuid.v4(),
                    businessId: Value(targetBusinessId),
                    entityType: 'PaperReceipt',
                    entityId: receiptId,
                    operationType: 'PaperReceiptCreated',
                    payloadJson: jsonEncode({'receiptId': receiptId}),
                    createdAt: now,
                  ),
                );
          }
        }
      }
    });

    return validation;
  }
}
