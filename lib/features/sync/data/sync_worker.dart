import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';

class SyncWorker {
  SyncWorker(this._database, this._client);
  final AppDatabase _database;
  final SupabaseClient _client;
  bool _running = false;
  // Serialize sync requests.  The profile screen waits for this future; the
  // previous implementation returned immediately when an automatic sync was
  // already running, which could show "sync successful" while the newly
  // queued profile update was still only local.
  Future<void> _syncChain = Future<void>.value();
  StreamSubscription? _autoSyncSubscription;
  Future<String>? _deviceIdFuture;

  Future<String> _getDeviceId() {
    return _deviceIdFuture ??= () async {
      final directory = await getApplicationSupportDirectory();
      final file = File('${directory.path}/device_id');
      try {
        final existing = (await file.readAsString()).trim();
        if (RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
        ).hasMatch(existing)) {
          return existing;
        }
      } catch (_) {}
      final generated = const Uuid().v4();
      await directory.create(recursive: true);
      await file.writeAsString(generated, flush: true);
      return generated;
    }();
  }

  void listenToPendingOperations() {
    _autoSyncSubscription?.cancel();
    _autoSyncSubscription =
        (_database.select(_database.syncOperations)
              ..where((op) => op.status.equals('pending')))
            .watch()
            .listen((pendingOps) async {
              if (pendingOps.isNotEmpty && !_running) {
                final businessIds = pendingOps
                    .map((op) => op.businessId)
                    .whereType<String>()
                    .toSet();
                for (final bId in businessIds) {
                  await syncBusiness(bId);
                }
              }
            });
  }

  void dispose() {
    _autoSyncSubscription?.cancel();
  }

  /// Older releases stored invoice receipt images only as local files. Queue
  /// a normal invoice update for those files so they are uploaded once and
  /// become available on the owner's other devices.
  Future<void> _queueLegacyInvoiceReceiptUploads(
    String userId,
    String businessId,
  ) async {
    final invoices =
        await (_database.select(_database.invoices)..where(
              (invoice) =>
                  invoice.businessId.equals(businessId) &
                  invoice.paperReceiptImage.isNotNull(),
            ))
            .get();
    for (final invoice in invoices) {
      final value = invoice.paperReceiptImage?.trim();
      if (value == null || value.isEmpty || value.startsWith('$userId/')) {
        continue;
      }
      final file = File(value);
      if (!await file.exists()) continue;
      final queued =
          await (_database.select(_database.syncOperations)..where(
                (operation) =>
                    operation.entityType.equals('invoice') &
                    operation.entityId.equals(invoice.id) &
                    // Once a legacy receipt migration has created an
                    // InvoiceUpdated operation, do not create another one on
                    // the next startup. This must include synced operations;
                    // checking only non-synced rows caused an upload loop.
                    operation.operationType.equals('InvoiceUpdated'),
              ))
              .get();
      if (queued.isNotEmpty) continue;
      await _database
          .into(_database.syncOperations)
          .insert(
            SyncOperationsCompanion.insert(
              id: const Uuid().v4(),
              businessId: Value(businessId),
              entityType: 'invoice',
              entityId: invoice.id,
              operationType: 'InvoiceUpdated',
              payloadJson: '{}',
              createdAt: DateTime.now().toUtc(),
            ),
          );
    }
  }

  Future<void> restoreAccount({
    String? expectedUserId,
    bool cloudFetch = true,
  }) async {
    final user = _client.auth.currentUser;
    if (user == null || (expectedUserId != null && user.id != expectedUserId)) {
      return;
    }

    final now = DateTime.now().toUtc();
    // On startup, honor the retry back-off. Explicitly tapping Retry is the
    // only path that force-requeues a failed operation. Requeueing every
    // failure on every app launch caused the same invoice to be uploaded and
    // reported as backed up repeatedly while the network was unavailable.
    await _requeueTransientFailures(force: false);

    await _database
        .into(_database.userAccounts)
        .insertOnConflictUpdate(
          UserAccountsCompanion.insert(
            id: user.id,
            displayName: user.email ?? 'Owner',
            email: Value(user.email),
            createdAt: now,
            updatedAt: now,
          ),
        );

    // 1. Inspect local database for businesses belonging to THIS user account.
    final localBusinesses =
        await (_database.select(_database.businesses)
              ..where((b) => b.accountId.equals(user.id) & b.deletedAt.isNull())
              ..orderBy([(b) => OrderingTerm.asc(b.name)]))
            .get();

    if (localBusinesses.isNotEmpty) {
      final sessions =
          await (_database.select(_database.localSessions)
                ..where((s) => s.accountId.equals(user.id))
                ..orderBy([(s) => OrderingTerm.desc(s.updatedAt)]))
              .get();
      final currentSession = sessions.firstOrNull;
      final existingActiveId = currentSession?.activeBusinessId;
      final bool hasValidActiveBusiness =
          existingActiveId != null &&
          localBusinesses.any((b) => b.id == existingActiveId);
      final activeId = hasValidActiveBusiness
          ? existingActiveId
          : localBusinesses.first.id;

      if (sessions.isEmpty) {
        await _database
            .into(_database.localSessions)
            .insert(
              LocalSessionsCompanion.insert(
                accountId: Value(user.id),
                activeBusinessId: Value(activeId),
                localeCode: Value(localBusinesses.first.preferredLanguage),
                updatedAt: now,
              ),
            );
      } else {
        final keep = sessions.first;
        final activeBusiness = localBusinesses.firstWhere(
          (business) => business.id == activeId,
          orElse: () => localBusinesses.first,
        );
        if (keep.activeBusinessId != activeId ||
            keep.localeCode != activeBusiness.preferredLanguage) {
          await (_database.update(
            _database.localSessions,
          )..where((row) => row.id.equals(keep.id))).write(
            LocalSessionsCompanion(
              accountId: Value(user.id),
              activeBusinessId: Value(activeId),
              localeCode: Value(activeBusiness.preferredLanguage),
              updatedAt: Value(now),
            ),
          );
        }
        if (sessions.length > 1) {
          final duplicateIds = sessions.skip(1).map((s) => s.id).toList();
          await (_database.delete(
            _database.localSessions,
          )..where((row) => row.id.isIn(duplicateIds))).go();
        }
      }

      // Retry every business owned by this account, not only the currently
      // selected one. This is important after an offline edit on another
      // business: reopening the app should resume its upload automatically.
      for (final business in localBusinesses) {
        await _queueLegacyInvoiceReceiptUploads(user.id, business.id);
        unawaited(syncBusiness(business.id));
      }
    }

    // A local workspace is enough to open the app immediately. The home screen
    // performs a full restore in the background. This avoids making offline
    // startup wait for the cloud timeout while still fetching cloud-only data
    // when the device has no local workspace yet.
    if (!cloudFetch && localBusinesses.isNotEmpty) return;

    // 2. Fetch cloud snapshot. Wrapped in try-catch so network RPC delays or timeouts
    // never block access to local data or force the user onto a creation screen.
    dynamic rawSnapshot;
    try {
      rawSnapshot = await _client
          .rpc('get_sync_snapshot')
          .timeout(const Duration(seconds: 15));
    } catch (_) {}

    if (rawSnapshot == null ||
        rawSnapshot is! Map ||
        (rawSnapshot['businesses'] as List? ?? []).isEmpty) {
      // Fallback: Query Supabase tables directly if RPC is unavailable or empty
      try {
        final bList = await _client
            .from('businesses')
            .select()
            .eq('owner_id', user.id);
        if (bList.isNotEmpty) {
          final cList = await _client
              .from('customers')
              .select()
              .eq('owner_id', user.id);
          final iList = await _client
              .from('invoices')
              .select()
              .eq('owner_id', user.id);
          final iiList = await _client
              .from('invoice_items')
              .select()
              .eq('owner_id', user.id);
          final pList = await _client
              .from('payments')
              .select()
              .eq('owner_id', user.id);
          final ieList = await _client
              .from('income_entries')
              .select()
              .eq('owner_id', user.id);
          final exList = await _client
              .from('expenses')
              .select()
              .eq('owner_id', user.id);
          List<dynamic> receiptList = const [];
          try {
            receiptList = await _client.from('paper_receipts').select();
          } catch (_) {
            // Paper-receipt restoration is optional for older deployments.
            // Never discard core account/business restoration because that
            // table or its storage policy is not deployed yet.
          }
          rawSnapshot = {
            'businesses': bList,
            'customers': cList,
            'invoices': iList,
            'invoice_items': iiList,
            'payments': pList,
            'income_entries': ieList,
            'expenses': exList,
            'paper_receipts': receiptList,
          };
        }
      } catch (_) {
        if (rawSnapshot == null || rawSnapshot is! Map) return;
      }
    }

    if (rawSnapshot == null || rawSnapshot is! Map) return;
    final snapshot = Map<String, dynamic>.from(rawSnapshot);
    var businesses = List<Map<String, dynamic>>.from(
      (snapshot['businesses'] as List? ?? []).map(
        (r) => Map<String, dynamic>.from(r as Map),
      ),
    );

    // Refresh business profiles directly from the owner-scoped table. Older
    // deployed snapshot RPCs may omit newer profile fields or return a stale
    // shape even though the cloud row is current. This query is still bound
    // to the authenticated owner and is merged only by business ID.
    try {
      final cloudBusinesses = await _client
          .from('businesses')
          .select()
          .eq('owner_id', user.id);
      final merged = <String, Map<String, dynamic>>{
        for (final row in businesses)
          if (row['id'] != null) row['id'].toString(): row,
      };
      for (final row in cloudBusinesses) {
        final mapped = Map<String, dynamic>.from(row as Map);
        final id = mapped['id']?.toString();
        if (id != null) merged[id] = mapped;
      }
      businesses = merged.values.toList();
    } catch (_) {
      // Keep the snapshot result when the direct refresh is unavailable.
    }
    final allCustomers = _snapshotRows(snapshot, 'customers');
    final allInvoices = _snapshotRows(snapshot, 'invoices');
    final allItems = _snapshotRows(snapshot, 'invoice_items');
    final allPayments = _snapshotRows(snapshot, 'payments');
    final allIncome = _snapshotRows(snapshot, 'income_entries');
    final allExpenses = _snapshotRows(snapshot, 'expenses');
    final allPaperReceipts = _snapshotRows(snapshot, 'paper_receipts');
    if (businesses.isEmpty) return;

    String? getVal(Map<String, dynamic> r, String sKey, String cKey) {
      final v = r[sKey] ?? r[cKey];
      return v?.toString();
    }

    int getInt(
      Map<String, dynamic> r,
      String sKey,
      String cKey, [
      int def = 0,
    ]) {
      final v = r[sKey] ?? r[cKey];
      if (v is int) return v;
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v) ?? def;
      return def;
    }

    DateTime getDate(Map<String, dynamic> r, String sKey, String cKey) {
      final v = r[sKey] ?? r[cKey];
      if (v is String && v.isNotEmpty) {
        try {
          return DateTime.parse(v).toUtc();
        } catch (_) {}
      }
      return now;
    }

    DateTime? getDateOpt(Map<String, dynamic> r, String sKey, String cKey) {
      final v = r[sKey] ?? r[cKey];
      if (v is String && v.isNotEmpty) {
        try {
          return DateTime.parse(v).toUtc();
        } catch (_) {}
      }
      return null;
    }

    Future<bool> hasPendingOperation({
      required String entityType,
      required String entityId,
    }) async {
      final rows = await (_database.select(_database.syncOperations)..where(
            (op) =>
                op.entityType.equals(entityType) &
                op.entityId.equals(entityId) &
                op.status.isNotValue('synced'),
          ))
          .get();
      return rows.isNotEmpty;
    }

    // Pre-download remote business assets, invoice receipts, and paper receipts
    // outside the SQLite transaction so network latency never blocks the database.
    final restoredLogos = <String, String?>{};
    final restoredQrs = <String, String?>{};
    for (final row in businesses) {
      final bId = getVal(row, 'id', 'id');
      if (bId == null) continue;
      final existing = await (_database.select(
        _database.businesses,
      )..where((b) => b.id.equals(bId))).getSingleOrNull();
      final cloudUpdatedAt = getDate(row, 'updated_at', 'updatedAt');
      final assetRefreshNeeded =
          existing == null || cloudUpdatedAt.isAfter(existing.updatedAt);
      restoredLogos[bId] = await _restoreBusinessAsset(
        getVal(row, 'logo_image', 'logoImage'),
        user.id,
        bId,
        'logo',
        forceRefresh: assetRefreshNeeded,
      );
      restoredQrs[bId] = await _restoreBusinessAsset(
        getVal(row, 'payment_qr_image', 'paymentQrImage'),
        user.id,
        bId,
        'qr',
        forceRefresh: assetRefreshNeeded,
      );
    }

    final restoredInvoiceReceipts = <String, String?>{};
    for (final row in allInvoices) {
      final invId = getVal(row, 'id', 'id');
      if (invId == null) continue;
      final rawNotes = getVal(row, 'notes', 'notes');
      String? parsedReceipt = getVal(
        row,
        'paper_receipt_image',
        'paperReceiptImage',
      );
      if (rawNotes != null && rawNotes.contains('---ONEBILL_RECEIPT_IMAGE---')) {
        final parts = rawNotes.split('---ONEBILL_RECEIPT_IMAGE---');
        parsedReceipt = parts.length > 1 && parts[1].trim().isNotEmpty
            ? parts[1].trim()
            : parsedReceipt;
      }
      final existingInvoice = await (_database.select(
        _database.invoices,
      )..where((i) => i.id.equals(invId))).getSingleOrNull();
      final cloudUpdatedAt = getDate(row, 'updated_at', 'updatedAt');
      final refreshNeeded =
          existingInvoice == null || cloudUpdatedAt.isAfter(existingInvoice.updatedAt);
      restoredInvoiceReceipts[invId] = await _restoreInvoiceReceiptImage(
        parsedReceipt,
        invId,
        forceRefresh: refreshNeeded,
      );
    }

    final receiptDirectory = Directory(
      '${(await getApplicationDocumentsDirectory()).path}/receipts',
    );
    await receiptDirectory.create(recursive: true);
    for (final row in allPaperReceipts) {
      final receiptId = getVal(row, 'id', 'id');
      final storagePath = getVal(row, 'image_url', 'imageUrl');
      if (receiptId != null && storagePath != null && storagePath.isNotEmpty) {
        final localPath = '${receiptDirectory.path}/$receiptId.jpg';
        final file = File(localPath);
        final existing = await (_database.select(
          _database.paperReceipts,
        )..where((r) => r.id.equals(receiptId))).getSingleOrNull();
        final cloudUpdatedAt = getDate(row, 'updated_at', 'updatedAt');
        final refreshNeeded =
            existing == null ||
            cloudUpdatedAt.isAfter(existing.updatedAt) ||
            !await file.exists();
        if (refreshNeeded) {
          try {
            final bytes = await _client.storage
                .from('paper-receipts')
                .download(storagePath);
            await file.writeAsBytes(bytes, flush: true);
          } catch (_) {}
        }
      }
    }

    await _database.customStatement('PRAGMA foreign_keys = OFF;');
    try {
      await _database.transaction(() async {
        await _database
            .into(_database.userAccounts)
            .insertOnConflictUpdate(
              UserAccountsCompanion.insert(
                id: user.id,
                displayName: user.email ?? 'Owner',
                email: Value(user.email),
                createdAt: now,
                updatedAt: now,
              ),
            );

        for (final row in businesses) {
          final bId = getVal(row, 'id', 'id');
          if (bId == null) continue;
          final existing = await (_database.select(
            _database.businesses,
          )..where((b) => b.id.equals(bId))).getSingleOrNull();

          final pendingDelete =
              await (_database.select(_database.syncOperations)..where(
                    (op) =>
                        op.entityType.equals('business') &
                        op.entityId.equals(bId) &
                        op.operationType.equals('BusinessDeleted'),
                  ))
                  .getSingleOrNull();

          // Never let a stale cloud snapshot overwrite a newer local profile
          // that is still queued for upload. This is especially important on
          // sign-out/sign-in: restoration must not make an offline edit look
          // lost while its operation is pending or failed.
          final pendingProfileUpdate =
              existing != null &&
              await (_database.select(_database.syncOperations)..where(
                        (op) =>
                            op.entityId.equals(bId) &
                            op.entityType.equals('business') &
                            (op.operationType.equals('BusinessCreated') |
                                op.operationType.equals('BusinessUpdated') |
                                op.operationType.equals(
                                  'BusinessProfileUpdated',
                                )) &
                            op.status.isNotValue('synced'),
                      ))
                      .getSingleOrNull() !=
                  null;
          if (pendingProfileUpdate) continue;
          final cloudDeletedAt = getDateOpt(row, 'deleted_at', 'deletedAt');
          final isLocallyDeleted =
              existing?.deletedAt != null || pendingDelete != null;
          final effectiveDeletedAt = isLocallyDeleted
              ? (existing?.deletedAt ?? now)
              : cloudDeletedAt;

          final langToUse =
              existing?.preferredLanguage ??
              (getVal(row, 'preferred_language', 'preferredLanguage') ?? 'en');
          await _database
              .into(_database.businesses)
              .insertOnConflictUpdate(
                BusinessesCompanion.insert(
                  id: bId,
                  accountId: user.id,
                  ownerName: getVal(row, 'owner_name', 'ownerName') ?? 'Owner',
                  name: getVal(row, 'name', 'name') ?? 'My Business',
                  businessType: Value(
                    getVal(row, 'business_type', 'businessType'),
                  ),
                  phone: Value(getVal(row, 'phone', 'phone')),
                  email: Value(getVal(row, 'email', 'email')),
                  address: Value(getVal(row, 'address', 'address')),
                  website: Value(getVal(row, 'website', 'website')),
                  tagline: Value(getVal(row, 'tagline', 'tagline')),
                  gstin: Value(getVal(row, 'gstin', 'gstin')),
                  upiId: Value(getVal(row, 'upi_id', 'upiId')),
                  upiName: Value(getVal(row, 'upi_name', 'upiName')),
                  invoiceNotes: Value(
                    getVal(row, 'invoice_notes', 'invoiceNotes'),
                  ),
                  termsAndConditions: Value(
                    getVal(row, 'terms_and_conditions', 'termsAndConditions'),
                  ),
                  logoImage: Value(restoredLogos[bId]),
                  paymentQrImage: Value(restoredQrs[bId]),
                  preferredLanguage: Value(langToUse),
                  createdAt: getDate(row, 'created_at', 'createdAt'),
                  updatedAt: getDate(row, 'updated_at', 'updatedAt'),
                  deletedAt: Value(effectiveDeletedAt),
                ),
              );
        }
        final localActiveBusinesses =
            await (_database.select(_database.businesses)
                  ..where(
                    (b) => b.accountId.equals(user.id) & b.deletedAt.isNull(),
                  )
                  ..orderBy([(b) => OrderingTerm.asc(b.name)]))
                .get();
        final businessIds = localActiveBusinesses.map((b) => b.id).toList();

        if (businessIds.isEmpty) {
          final sessions = await _database
              .select(_database.localSessions)
              .get();
          if (sessions.isEmpty) {
            await _database
                .into(_database.localSessions)
                .insert(
                  LocalSessionsCompanion.insert(
                    accountId: Value(user.id),
                    activeBusinessId: const Value(null),
                    localeCode: const Value('en'),
                    updatedAt: now,
                  ),
                );
          } else {
            final keep = sessions.first;
            await (_database.update(
              _database.localSessions,
            )..where((row) => row.id.equals(keep.id))).write(
              LocalSessionsCompanion(
                accountId: Value(user.id),
                activeBusinessId: const Value(null),
                updatedAt: Value(now),
              ),
            );
            if (sessions.length > 1) {
              final duplicateIds = sessions.skip(1).map((s) => s.id).toList();
              await (_database.delete(
                _database.localSessions,
              )..where((row) => row.id.isIn(duplicateIds))).go();
            }
          }
          return;
        }

        for (final businessId in businessIds) {
          final customers = allCustomers.where(
            (r) => getVal(r, 'business_id', 'businessId') == businessId,
          );
          for (final row in customers) {
            final cId = getVal(row, 'id', 'id');
            if (cId == null) continue;
            if (await hasPendingOperation(
              entityType: 'customer',
              entityId: cId,
            )) {
              continue;
            }
            await _database
                .into(_database.customers)
                .insertOnConflictUpdate(
                  CustomersCompanion.insert(
                    id: cId,
                    businessId: businessId,
                    name: getVal(row, 'name', 'name') ?? 'Customer',
                    phone: getVal(row, 'phone', 'phone') ?? '',
                    email: Value(getVal(row, 'email', 'email')),
                    notes: Value(getVal(row, 'notes', 'notes')),
                    createdAt: getDate(row, 'created_at', 'createdAt'),
                    updatedAt: getDate(row, 'updated_at', 'updatedAt'),
                    deletedAt: Value(
                      getDateOpt(row, 'deleted_at', 'deletedAt'),
                    ),
                  ),
                );
          }
          final invoices = allInvoices
              .where(
                (r) => getVal(r, 'business_id', 'businessId') == businessId,
              )
              .toList();
          final invoiceIds = invoices
              .map((r) => getVal(r, 'id', 'id'))
              .whereType<String>()
              .toSet();
          final protectedInvoiceIds = <String>{};
          for (final row in invoices) {
            final invId = getVal(row, 'id', 'id');
            if (invId == null) continue;
            // A pending local invoice operation owns both the invoice and its
            // line items until it reaches the cloud. Do not replace it with a
            // stale snapshot during restore.
            if (await hasPendingOperation(
              entityType: 'invoice',
              entityId: invId,
            )) {
              protectedInvoiceIds.add(invId);
              continue;
            }
            var custId = getVal(row, 'customer_id', 'customerId');
            if (custId == null || custId.trim().isEmpty) {
              custId = '00000000-0000-0000-0000-000000000000';
            }
            final rawNotes = getVal(row, 'notes', 'notes');
            String? parsedNotes = rawNotes;
            String? parsedReceipt = getVal(
              row,
              'paper_receipt_image',
              'paperReceiptImage',
            );
            if (rawNotes != null &&
                rawNotes.contains('---ONEBILL_RECEIPT_IMAGE---')) {
              final parts = rawNotes.split('---ONEBILL_RECEIPT_IMAGE---');
              parsedNotes = parts[0].trim().isEmpty ? null : parts[0].trim();
              if (parts.length > 1 && parts[1].trim().isNotEmpty) {
                parsedReceipt ??= parts[1].trim();
              }
            }
            parsedReceipt =
                restoredInvoiceReceipts[invId] ?? parsedReceipt;
            await _database
                .into(_database.invoices)
                .insertOnConflictUpdate(
                  InvoicesCompanion.insert(
                    id: invId,
                    businessId: businessId,
                    customerId: custId,
                    invoiceNumber:
                        getVal(row, 'invoice_number', 'invoiceNumber') ??
                        'INV-001',
                    issuedAt: getDate(row, 'issued_at', 'issuedAt'),
                    dueAt: Value(getDateOpt(row, 'due_at', 'dueAt')),
                    subtotalPaise: getInt(
                      row,
                      'subtotal_paise',
                      'subtotalPaise',
                    ),
                    discountPaise: Value(
                      getInt(row, 'discount_paise', 'discountPaise'),
                    ),
                    interestPaise: Value(
                      getInt(row, 'interest_paise', 'interestPaise'),
                    ),
                    paidPaise: Value(getInt(row, 'paid_paise', 'paidPaise')),
                    notes: Value(parsedNotes),
                    paperReceiptImage: Value(parsedReceipt),
                    createdAt: getDate(row, 'created_at', 'createdAt'),
                    updatedAt: getDate(row, 'updated_at', 'updatedAt'),
                    deletedAt: Value(
                      getDateOpt(row, 'deleted_at', 'deletedAt'),
                    ),
                  ),
                );
          }
          final items = allItems.where(
            (r) =>
                invoiceIds.contains(getVal(r, 'invoice_id', 'invoiceId')) &&
                !protectedInvoiceIds.contains(
                  getVal(r, 'invoice_id', 'invoiceId'),
                ),
          );
          final cloudItemIdsByInvoice = <String, Set<String>>{};
          for (final row in items) {
            final itemId = getVal(row, 'id', 'id');
            final invId = getVal(row, 'invoice_id', 'invoiceId');
            if (itemId == null || invId == null || invId.trim().isEmpty) {
              continue;
            }
            cloudItemIdsByInvoice
                .putIfAbsent(invId, () => <String>{})
                .add(itemId);
            await _database
                .into(_database.invoiceItems)
                .insertOnConflictUpdate(
                  InvoiceItemsCompanion.insert(
                    id: itemId,
                    invoiceId: invId,
                    description:
                        getVal(row, 'description', 'description') ?? '',
                    quantityMilliunits: getInt(
                      row,
                      'quantity_milliunits',
                      'quantityMilliunits',
                    ),
                    unitPricePaise: getInt(
                      row,
                      'unit_price_paise',
                      'unitPricePaise',
                    ),
                    lineTotalPaise: getInt(
                      row,
                      'line_total_paise',
                      'lineTotalPaise',
                    ),
                    sortOrder: getInt(row, 'sort_order', 'sortOrder'),
                  ),
                );
          }
          // Remove local line items that no longer exist in the authoritative
          // cloud invoice, but only for invoices without pending local edits.
          for (final invId in invoiceIds) {
            if (await hasPendingOperation(
              entityType: 'invoice',
              entityId: invId,
            )) {
              continue;
            }
            final cloudItemIds =
                cloudItemIdsByInvoice[invId] ?? const <String>{};
            final localItems = await (_database.select(
              _database.invoiceItems,
            )..where((item) => item.invoiceId.equals(invId))).get();
            final staleIds = localItems
                .where((item) => !cloudItemIds.contains(item.id))
                .map((item) => item.id)
                .toList();
            if (staleIds.isNotEmpty) {
              await (_database.delete(
                _database.invoiceItems,
              )..where((item) => item.id.isIn(staleIds))).go();
            }
          }
          final payments = allPayments.where(
            (r) => getVal(r, 'business_id', 'businessId') == businessId,
          );
          for (final row in payments) {
            final pId = getVal(row, 'id', 'id');
            final invId = getVal(row, 'invoice_id', 'invoiceId');
            if (pId == null || invId == null || invId.trim().isEmpty) continue;
            if (await hasPendingOperation(
              entityType: 'payment',
              entityId: pId,
            )) {
              continue;
            }
            await _database
                .into(_database.payments)
                .insertOnConflictUpdate(
                  PaymentsCompanion.insert(
                    id: pId,
                    businessId: businessId,
                    invoiceId: invId,
                    amountPaise: getInt(row, 'amount_paise', 'amountPaise'),
                    method: getVal(row, 'method', 'method') ?? 'cash',
                    note: Value(getVal(row, 'note', 'note')),
                    receivedAt: getDate(row, 'received_at', 'receivedAt'),
                    createdAt: getDate(row, 'created_at', 'createdAt'),
                    deletedAt: Value(
                      getDateOpt(row, 'deleted_at', 'deletedAt'),
                    ),
                  ),
                );
          }
          // Reconcile the denormalized invoice counter against active payment
          // rows after cloud restore. This repairs older or partially synced
          // data instead of trusting an inconsistent paid_paise value.
          for (final row in invoices) {
            final invId = getVal(row, 'id', 'id');
            if (invId == null || protectedInvoiceIds.contains(invId)) continue;
            final localInvoice =
                await (_database.select(_database.invoices)..where(
                      (i) =>
                          i.id.equals(invId) & i.businessId.equals(businessId),
                    ))
                    .getSingleOrNull();
            if (localInvoice == null) continue;
            final localPayments =
                await (_database.select(_database.payments)..where(
                      (p) =>
                          p.invoiceId.equals(invId) &
                          p.businessId.equals(businessId) &
                          p.deletedAt.isNull(),
                    ))
                    .get();
            final reconciledPaid = localPayments.fold<int>(
              0,
              (sum, payment) => sum + payment.amountPaise,
            );
            if (localInvoice.paidPaise != reconciledPaid) {
              await (_database.update(
                _database.invoices,
              )..where((i) => i.id.equals(invId))).write(
                InvoicesCompanion(
                  paidPaise: Value(reconciledPaid),
                  updatedAt: Value(DateTime.now().toUtc()),
                ),
              );
            }
          }
          final income = allIncome.where(
            (r) => getVal(r, 'business_id', 'businessId') == businessId,
          );
          for (final row in income) {
            final incId = getVal(row, 'id', 'id');
            if (incId == null) continue;
            if (await hasPendingOperation(
              entityType: 'income',
              entityId: incId,
            )) {
              continue;
            }
            await _database
                .into(_database.incomeEntries)
                .insertOnConflictUpdate(
                  IncomeEntriesCompanion.insert(
                    id: incId,
                    businessId: businessId,
                    amountPaise: getInt(row, 'amount_paise', 'amountPaise'),
                    description: Value(
                      getVal(row, 'description', 'description'),
                    ),
                    incomeDate: getDate(row, 'income_date', 'incomeDate'),
                    createdAt: getDate(row, 'created_at', 'createdAt'),
                    updatedAt: getDate(row, 'updated_at', 'updatedAt'),
                    deletedAt: Value(
                      getDateOpt(row, 'deleted_at', 'deletedAt'),
                    ),
                  ),
                );
          }
          final expenses = allExpenses.where(
            (r) => getVal(r, 'business_id', 'businessId') == businessId,
          );
          for (final row in expenses) {
            final expId = getVal(row, 'id', 'id');
            if (expId == null) continue;
            if (await hasPendingOperation(
              entityType: 'expense',
              entityId: expId,
            )) {
              continue;
            }
            await _database
                .into(_database.expenses)
                .insertOnConflictUpdate(
                  ExpensesCompanion.insert(
                    id: expId,
                    businessId: businessId,
                    amountPaise: getInt(row, 'amount_paise', 'amountPaise'),
                    category: getVal(row, 'category', 'category') ?? 'General',
                    description: Value(
                      getVal(row, 'description', 'description'),
                    ),
                    expenseDate: getDate(row, 'expense_date', 'expenseDate'),
                    createdAt: getDate(row, 'created_at', 'createdAt'),
                    updatedAt: getDate(row, 'updated_at', 'updatedAt'),
                    deletedAt: Value(
                      getDateOpt(row, 'deleted_at', 'deletedAt'),
                    ),
                  ),
                );
          }
          final paperReceipts = allPaperReceipts.where(
            (r) => getVal(r, 'business_id', 'businessId') == businessId,
          );
          final receiptDirectory = Directory(
            '${(await getApplicationDocumentsDirectory()).path}/receipts',
          );
          await receiptDirectory.create(recursive: true);
          for (final row in paperReceipts) {
            final receiptId = getVal(row, 'id', 'id');
            final customerId = getVal(row, 'customer_id', 'customerId');
            if (receiptId == null || customerId == null) continue;
            final customer =
                await (_database.select(_database.customers)..where(
                      (c) =>
                          c.id.equals(customerId) &
                          c.businessId.equals(businessId),
                    ))
                    .getSingleOrNull();
            if (customer == null) {
              continue;
            }
            final existing = await (_database.select(
              _database.paperReceipts,
            )..where((r) => r.id.equals(receiptId))).getSingleOrNull();
            final pendingDelete =
                await (_database.select(_database.syncOperations)..where(
                      (op) =>
                          op.entityId.equals(receiptId) &
                          op.operationType.equals('PaperReceiptDeleted') &
                          op.status.isNotValue('synced'),
                    ))
                    .getSingleOrNull();
            if (pendingDelete != null || existing?.deletedAt != null) continue;
            final storagePath = getVal(row, 'image_url', 'imageUrl');
            final localPath = '${receiptDirectory.path}/$receiptId.jpg';
            await _database
                .into(_database.paperReceipts)
                .insertOnConflictUpdate(
                  PaperReceiptsCompanion.insert(
                    id: receiptId,
                    businessId: businessId,
                    customerId: customerId,
                    imagePath: existing?.imagePath ?? localPath,
                    remoteImageUrl: Value(storagePath),
                    notes: Value(getVal(row, 'notes', 'notes')),
                    receiptDate: getDate(row, 'receipt_date', 'receiptDate'),
                    createdAt: getDate(row, 'created_at', 'createdAt'),
                    updatedAt: getDate(row, 'updated_at', 'updatedAt'),
                    deletedAt: Value(
                      getDateOpt(row, 'deleted_at', 'deletedAt'),
                    ),
                  ),
                );
          }
        }
        final preferredLanguage = localActiveBusinesses.first.preferredLanguage;
        final sessions =
            await (_database.select(_database.localSessions)
                  ..where((s) => s.accountId.equals(user.id))
                  ..orderBy([(s) => OrderingTerm.desc(s.updatedAt)]))
                .get();
        final currentSession = sessions.firstOrNull;
        final existingActiveId = currentSession?.activeBusinessId;
        final hasValidActiveBusiness =
            existingActiveId != null && businessIds.contains(existingActiveId);
        final targetActiveId = hasValidActiveBusiness
            ? existingActiveId
            : businessIds.first;

        if (sessions.isEmpty) {
          await _database
              .into(_database.localSessions)
              .insert(
                LocalSessionsCompanion.insert(
                  accountId: Value(user.id),
                  activeBusinessId: Value(targetActiveId),
                  localeCode: Value(preferredLanguage),
                  updatedAt: now,
                ),
              );
        } else {
          final keep = sessions.first;
          if (keep.activeBusinessId != targetActiveId) {
            await (_database.update(
              _database.localSessions,
            )..where((row) => row.id.equals(keep.id))).write(
              LocalSessionsCompanion(
                accountId: Value(user.id),
                activeBusinessId: Value(targetActiveId),
                updatedAt: Value(now),
              ),
            );
          }
          if (sessions.length > 1) {
            final duplicateIds = sessions.skip(1).map((session) => session.id);
            await (_database.delete(
              _database.localSessions,
            )..where((row) => row.id.isIn(duplicateIds))).go();
          }
        }
      });
    } finally {
      await _database.customStatement('PRAGMA foreign_keys = ON;');
    }
  }

  List<Map<String, dynamic>> _snapshotRows(
    Map<String, dynamic> snapshot,
    String key,
  ) => List<Map<String, dynamic>>.from(
    (snapshot[key] as List? ?? []).map(
      (r) => Map<String, dynamic>.from(r as Map),
    ),
  );

  Future<void> syncBusiness(String businessId) async {
    final previous = _syncChain;
    final done = Completer<void>();
    _syncChain = done.future;
    try {
      await previous;
      await _syncBusinessNow(businessId);
    } finally {
      if (!done.isCompleted) done.complete();
    }
  }

  Future<void> _syncBusinessNow(String businessId) async {
    if (_running) return;
    var session = _client.auth.currentSession;
    if (session == null || session.isExpired) {
      try {
        final res = await _client.auth.refreshSession();
        session = res.session;
      } catch (_) {}
    }
    if (session == null) return;
    final userId = session.user.id;
    // A sync call must never re-parent local businesses to the current user.
    // That old repair path could upload another account's queue under this
    // account after a sign-out/sign-in transition.
    final ownedBusiness =
        await (_database.select(_database.businesses)..where(
              (row) => row.id.equals(businessId) & row.accountId.equals(userId),
            ))
            .getSingleOrNull();
    if (ownedBusiness == null) return;

    _running = true;
    var hadTransportFailure = false;
    var hadCloudResponse = false;
    try {
      // Automatic sync honours retry back-off. Explicit retryFailedOperations
      // performs the force requeue before calling this method.
      // Automatic/background sync must honor retry back-off. The explicit
      // retry action calls retryFailedOperations(), which intentionally uses
      // force=true.
      await _requeueTransientFailures(businessId: businessId, force: false);
      int processedBatches = 0;
      while (processedBatches < 20) {
        final operations =
            await (_database.select(_database.syncOperations)
                  ..where(
                    (operation) =>
                        operation.status.equals('pending') &
                        operation.businessId.equals(businessId),
                  )
                  ..orderBy([
                    (operation) => OrderingTerm.asc(operation.createdAt),
                  ])
                  ..limit(50))
                .get();
        if (operations.isEmpty) break;
        processedBatches++;
        final deviceId = await _getDeviceId();
        final payload = <Map<String, Object?>>[];
        final buildableOperations = <SyncOperation>[];
        for (final operation in operations) {
          try {
            final item = await _toPayload(operation);
            if (item != null) {
              payload.add(item);
              buildableOperations.add(operation);
            } else {
              await _markSynced(operation.id);
            }
          } catch (error) {
            await _markFailed(
              operation.id,
              'Unbuildable payload: $error',
              permanent: !_isTransientFailureReason(error.toString()),
            );
            if (_isTransientFailureReason(error.toString())) break;
          }
        }
        if (payload.isEmpty) break;
        bool edgeSucceeded = false;
        var transportFailure = false;
        FunctionResponse? result;
        try {
          result = await _client.functions.invoke(
            'sync',
            body: {'deviceId': deviceId, 'operations': payload},
          );
          if (result.status == 200 &&
              result.data is Map &&
              (result.data as Map).containsKey('acknowledgedOperationIds')) {
            edgeSucceeded = true;
          }
        } on FunctionException catch (fe) {
          transportFailure = true;
          if (fe.status == 401) {
            try {
              final refreshed = await _client.auth.refreshSession();
              if (refreshed.session != null) {
                result = await _client.functions.invoke(
                  'sync',
                  body: {'deviceId': deviceId, 'operations': payload},
                );
                if (result.status == 200 &&
                    result.data is Map &&
                    (result.data as Map).containsKey(
                      'acknowledgedOperationIds',
                    )) {
                  edgeSucceeded = true;
                }
              }
            } catch (_) {}
          }
        } catch (_) {
          transportFailure = true;
        }

        if (edgeSucceeded && result != null) {
          hadCloudResponse = true;
          final body = result.data is Map
              ? Map<String, dynamic>.from(result.data as Map)
              : <String, dynamic>{};
          final acknowledged = (body['acknowledgedOperationIds'] as List? ?? [])
              .whereType<String>()
              .toSet();
          final conflicts = (body['conflicts'] as List? ?? [])
              .whereType<Map>()
              .map((entry) => Map<String, dynamic>.from(entry))
              .toList();
          final failed = (body['failed'] as List? ?? [])
              .whereType<Map>()
              .map((entry) => Map<String, dynamic>.from(entry))
              .toList();
          for (final operation in buildableOperations) {
            if (acknowledged.contains(operation.id)) {
              await _markSynced(operation.id);
            } else {
              final conflict = conflicts
                  .cast<Map<String, dynamic>?>()
                  .firstWhere(
                    (entry) => entry?['operationId'] == operation.id,
                    orElse: () => null,
                  );
              final failure = failed.cast<Map<String, dynamic>?>().firstWhere(
                (entry) => entry?['operationId'] == operation.id,
                orElse: () => null,
              );
              final reason =
                  (conflict?['reason'] ??
                          failure?['reason'] ??
                          'Sync was not acknowledged')
                      .toString();
              if (_isAlreadyApplied(operation.operationType, reason)) {
                await _markSynced(operation.id);
              } else {
                await _markFailed(
                  operation.id,
                  reason,
                  permanent: !_isTransientFailureReason(reason),
                );
              }
            }
          }
        } else {
          // Direct RPC fallback per operation when Edge Function is unavailable
          final user = _client.auth.currentUser;
          if (user != null) {
            for (int i = 0; i < buildableOperations.length; i++) {
              final operation = buildableOperations[i];
              final opPayload = payload[i];
              try {
                final rpcRes = await _client.rpc(
                  'apply_sync_operation',
                  params: {
                    'p_owner_id': user.id,
                    'p_device_id': deviceId,
                    'p_operation': opPayload,
                  },
                );
                hadCloudResponse = true;
                if (rpcRes is Map && rpcRes['acknowledged'] == true) {
                  await _markSynced(operation.id);
                } else {
                  final reason =
                      (rpcRes is Map ? rpcRes['reason'] : null)?.toString() ??
                      'Operation rejected by cloud RPC';
                  if (_isAlreadyApplied(operation.operationType, reason)) {
                    await _markSynced(operation.id);
                  } else {
                    await _markFailed(
                      operation.id,
                      reason,
                      permanent: !_isTransientFailureReason(reason),
                    );
                  }
                }
              } catch (error) {
                // RPC failed due to network outage or permissions; keep pending to retry
                transportFailure = true;
              }
            }
          }
        }
        // A network outage must end this pass. Pending rows are intentionally
        // left untouched and the periodic retry will try again later; without
        // this break the same batch can spin indefinitely while offline.
        if (transportFailure) {
          hadTransportFailure = true;
          break;
        }
      }
      if (!hadTransportFailure && hadCloudResponse) {
        await _markLastSuccessfulSync(userId);
      }
    } catch (error) {
      // Network outages, 503 errors, timeouts, or socket exceptions do NOT
      // mark pending items as failed in SQLite. They remain 'pending' so they
      // automatically sync as soon as connectivity is restored.
    } finally {
      _running = false;
    }
  }

  Future<void> retryFailedOperations([String? businessId]) async {
    await _requeueTransientFailures(businessId: businessId, force: true);
    if (businessId != null && businessId.isNotEmpty) {
      await syncBusiness(businessId);
    }
  }

  Future<void> _markLastSuccessfulSync(String accountId) async {
    await (_database.update(
      _database.localSessions,
    )..where((session) => session.accountId.equals(accountId))).write(
      LocalSessionsCompanion(
        lastSuccessfulSyncAt: Value(DateTime.now().toUtc()),
      ),
    );
  }

  Future<void> _requeueTransientFailures({
    String? businessId,
    bool force = false,
  }) async {
    final cutoff = DateTime.now().toUtc().subtract(const Duration(minutes: 5));
    final query = _database.select(_database.syncOperations);
    if (force) {
      query.where(
        (operation) =>
            operation.status.isNotValue('pending') &
            operation.status.isNotValue('synced'),
      );
    } else {
      query.where(
        (operation) =>
            operation.status.isNotValue('pending') &
            operation.status.isNotValue('synced') &
            (operation.lastAttemptAt.isNull() |
                operation.lastAttemptAt.isSmallerThan(Variable(cutoff))),
      );
    }
    if (businessId != null && businessId.isNotEmpty) {
      query.where((operation) => operation.businessId.equals(businessId));
    }
    final operations = await query.get();
    for (final operation in operations) {
      // Non-transient errors (such as data constraint conflicts) are capped
      // at 10 automatic retries so they do not hammer the server. Transient
      // network/storage errors continue retrying whenever backoff expires.
      final isTransient = _isTransientFailureReason(operation.status);
      if (!force && !isTransient && operation.attemptCount >= 10) {
        continue;
      }
      if (operation.status.startsWith('failed_permanent:') && !isTransient) {
        continue;
      }
      await (_database.update(
        _database.syncOperations,
      )..where((row) => row.id.equals(operation.id))).write(
        const SyncOperationsCompanion(
          status: Value('pending'),
          attemptCount: Value(0),
        ),
      );
    }
  }

  bool _isTransientFailureReason(String reason) {
    final value = reason.toLowerCase();
    return value.contains('socketexception') ||
        value.contains('clientexception') ||
        value.contains('failed host lookup') ||
        value.contains('no address associated with hostname') ||
        value.contains('timeoutexception') ||
        value.contains('network') ||
        value.contains('connection') ||
        value.contains('storage') ||
        value.contains('503') ||
        value.contains('temporarily unavailable');
  }

  bool _isAlreadyApplied(String _, String reason) {
    final r = reason.toLowerCase();
    return r.contains('already exists') ||
        r.contains('duplicate key') ||
        r.contains('unique constraint') ||
        r.contains('idempotent') ||
        r.contains('already applied');
  }

  Future<Map<String, Object?>?> _toPayload(SyncOperation operation) async {
    final database = _database;
    final entityType = operation.entityType;
    final entityId = operation.entityId;

    Map<String, Object?>? payload;

    switch (operation.operationType) {
      case 'BusinessCreated':
        final b = await (database.select(
          database.businesses,
        )..where((e) => e.id.equals(entityId))).getSingleOrNull();
        if (b != null) {
          payload = await _businessPayload(b);
        } else if (operation.payloadJson.isNotEmpty) {
          try {
            final raw =
                jsonDecode(operation.payloadJson) as Map<String, dynamic>;
            final lang = {'en', 'hi', 'te'}.contains(raw['preferredLanguage'])
                ? raw['preferredLanguage'] as String
                : 'en';
            payload = {
              'id': operation.entityId,
              'name': (raw['name'] as String?)?.trim().isNotEmpty == true
                  ? (raw['name'] as String).trim()
                  : 'My Business',
              'ownerName':
                  (raw['ownerName'] as String?)?.trim().isNotEmpty == true
                  ? (raw['ownerName'] as String).trim()
                  : 'Owner',
              'preferredLanguage': lang,
              'preferred_language': lang,
              'createdAt': operation.createdAt.toUtc().toIso8601String(),
              'updatedAt': operation.createdAt.toUtc().toIso8601String(),
            };
          } catch (_) {}
        }
        break;

      case 'BusinessUpdated':
      case 'BusinessProfileUpdated':
        final b = await (database.select(
          database.businesses,
        )..where((e) => e.id.equals(entityId))).getSingleOrNull();
        if (b != null) {
          payload = {...await _businessPayload(b), 'expectedVersion': 1};
        }
        break;

      case 'BusinessDeleted':
        final b = await (database.select(
          database.businesses,
        )..where((e) => e.id.equals(entityId))).getSingleOrNull();
        if (b != null) {
          payload = {
            ...await _businessPayload(b),
            'deletedAt': (b.deletedAt ?? DateTime.now().toUtc())
                .toIso8601String(),
          };
        } else {
          payload = {
            'id': entityId,
            'deletedAt': DateTime.now().toUtc().toIso8601String(),
          };
        }
        break;

      case 'CustomerCreated':
      case 'CustomerUpdated':
      case 'CustomerArchived':
        final c = await (database.select(
          database.customers,
        )..where((e) => e.id.equals(entityId))).getSingleOrNull();
        if (c != null &&
            (operation.operationType != 'CustomerCreated' ||
                c.deletedAt == null)) {
          payload = _customerPayload(c, expectedVersion: 1);
        } else if (operation.payloadJson.isNotEmpty) {
          try {
            final raw = jsonDecode(operation.payloadJson);
            if (raw is Map) payload = Map<String, Object?>.from(raw);
          } catch (_) {}
        }
        if (payload == null && c != null) {
          payload = _customerPayload(c, expectedVersion: 1);
        }
        break;

      case 'InvoiceCreated':
      case 'InvoiceUpdated':
        final inv = await (database.select(
          database.invoices,
        )..where((e) => e.id.equals(entityId))).getSingleOrNull();
        if (inv != null &&
            (operation.operationType != 'InvoiceCreated' ||
                inv.deletedAt == null)) {
          final items = await (database.select(
            database.invoiceItems,
          )..where((e) => e.invoiceId.equals(entityId))).get();
          payload = await _invoicePayload(inv, items);
        } else if (operation.payloadJson.isNotEmpty) {
          try {
            final raw = jsonDecode(operation.payloadJson);
            if (raw is Map) payload = Map<String, Object?>.from(raw);
          } catch (_) {}
        }
        if (payload == null && inv != null) {
          final items = await (database.select(
            database.invoiceItems,
          )..where((e) => e.invoiceId.equals(entityId))).get();
          payload = await _invoicePayload(inv, items);
        }
        break;

      case 'InvoiceVoided':
        payload = {
          'expectedVersion': 1,
          'deletedAt': DateTime.now().toUtc().toIso8601String(),
        };
        break;

      case 'PaymentRecorded':
        final p = await (database.select(
          database.payments,
        )..where((e) => e.id.equals(entityId))).getSingleOrNull();
        if (p != null) {
          payload = {..._paymentPayload(p), 'deletedAt': null};
        } else if (operation.payloadJson.isNotEmpty) {
          try {
            final raw = jsonDecode(operation.payloadJson);
            if (raw is Map) payload = Map<String, Object?>.from(raw);
          } catch (_) {}
        }
        break;

      case 'PaymentReversed':
        final p = await (database.select(
          database.payments,
        )..where((e) => e.id.equals(entityId))).getSingleOrNull();
        if (p != null) {
          payload = {
            ..._paymentPayload(p),
            'reversedAt': (p.deletedAt ?? DateTime.now().toUtc())
                .toIso8601String(),
            'deletedAt': (p.deletedAt ?? DateTime.now().toUtc())
                .toIso8601String(),
          };
        } else if (operation.payloadJson.isNotEmpty) {
          try {
            final raw = jsonDecode(operation.payloadJson);
            if (raw is Map) {
              payload = Map<String, Object?>.from(raw);
            }
          } catch (_) {}
        }
        break;

      case 'IncomeCreated':
      case 'IncomeUpdated':
      case 'IncomeDeleted':
        final inc = await (database.select(
          database.incomeEntries,
        )..where((e) => e.id.equals(entityId))).getSingleOrNull();
        if (inc != null &&
            (operation.operationType != 'IncomeCreated' ||
                inc.deletedAt == null)) {
          payload = _incomePayload(inc);
        } else if (operation.payloadJson.isNotEmpty) {
          try {
            final raw = jsonDecode(operation.payloadJson);
            if (raw is Map) payload = Map<String, Object?>.from(raw);
          } catch (_) {}
        }
        if (payload == null && inc != null) {
          payload = _incomePayload(inc);
        }
        break;

      case 'ExpenseCreated':
      case 'ExpenseUpdated':
      case 'ExpenseDeleted':
        final exp = await (database.select(
          database.expenses,
        )..where((e) => e.id.equals(entityId))).getSingleOrNull();
        if (exp != null &&
            (operation.operationType != 'ExpenseCreated' ||
                exp.deletedAt == null)) {
          payload = _expensePayload(exp);
        } else if (operation.payloadJson.isNotEmpty) {
          try {
            final raw = jsonDecode(operation.payloadJson);
            if (raw is Map) payload = Map<String, Object?>.from(raw);
          } catch (_) {}
        }
        if (payload == null && exp != null) {
          payload = _expensePayload(exp);
        }
        break;

      case 'PaperReceiptCreated':
        final r = await (database.select(
          database.paperReceipts,
        )..where((e) => e.id.equals(entityId))).getSingleOrNull();
        if (r != null) {
          final storagePath = await _uploadPaperReceiptImage(r);
          if (r.remoteImageUrl != storagePath) {
            await (database.update(database.paperReceipts)
                  ..where((e) => e.id.equals(r.id)))
                .write(PaperReceiptsCompanion(remoteImageUrl: Value(storagePath)));
          }
          payload = {
            'id': r.id,
            'businessId': r.businessId,
            'customerId': r.customerId,
            'storagePath': storagePath,
            'receiptDate': r.receiptDate.toUtc().toIso8601String(),
            'notes': r.notes,
            'createdAt': r.createdAt.toUtc().toIso8601String(),
            'updatedAt': r.updatedAt.toUtc().toIso8601String(),
          };
        }
        break;

      case 'PaperReceiptDeleted':
        final r = await (database.select(
          database.paperReceipts,
        )..where((e) => e.id.equals(entityId))).getSingleOrNull();
        if (r != null) {
          payload = {
            'id': r.id,
            'businessId': r.businessId,
            'customerId': r.customerId,
            if (r.remoteImageUrl != null && r.remoteImageUrl!.isNotEmpty)
              'storagePath': r.remoteImageUrl,
            'deletedAt': (r.deletedAt ?? DateTime.now().toUtc())
                .toIso8601String(),
          };
        }
        break;
    }

    if (payload == null && operation.payloadJson.isNotEmpty) {
      try {
        final raw = jsonDecode(operation.payloadJson);
        if (raw is Map) {
          payload = Map<String, Object?>.from(raw);
        }
      } catch (_) {}
    }

    if (payload == null) {
      return null;
    }

    return {
      'operationId': operation.id,
      'businessId':
          (operation.businessId != null && operation.businessId!.isNotEmpty)
          ? operation.businessId!
          : (payload['businessId'] as String? ??
                payload['id'] as String? ??
                ''),
      'entityType': entityType,
      'entityId': entityId,
      'operationType': operation.operationType,
      'occurredAt': operation.createdAt.toUtc().toIso8601String(),
      'payload': payload,
    };
  }

  Future<String> _uploadPaperReceiptImage(PaperReceipt receipt) async {
    final user = _client.auth.currentUser;
    if (user == null) throw StateError('Not signed in for receipt upload');
    final file = File(receipt.imagePath);
    if (!await file.exists()) {
      throw StateError('Receipt image is missing locally');
    }
    final path = '${user.id}/${receipt.businessId}/${receipt.id}.jpg';
    await _client.storage
        .from('paper-receipts')
        .uploadBinary(
          path,
          await file.readAsBytes(),
          fileOptions: const FileOptions(
            contentType: 'image/jpeg',
            upsert: true,
          ),
        );
    return path;
  }

  Future<Map<String, Object?>> _businessPayload(BusinessesData business) async {
    final lang = {'en', 'hi', 'te'}.contains(business.preferredLanguage)
        ? business.preferredLanguage
        : 'en';
    final name = business.name.trim().isEmpty
        ? 'My Business'
        : business.name.trim();
    final ownerName = business.ownerName.trim().isEmpty
        ? 'Owner'
        : business.ownerName.trim();
    final logoImage = await _uploadBusinessAsset(
      business,
      business.logoImage,
      'logo',
    );
    final paymentQrImage = await _uploadBusinessAsset(
      business,
      business.paymentQrImage,
      'qr',
    );
    if (logoImage != business.logoImage ||
        paymentQrImage != business.paymentQrImage) {
      await (_database.update(
        _database.businesses,
      )..where((row) => row.id.equals(business.id))).write(
        BusinessesCompanion(
          logoImage: Value(logoImage),
          paymentQrImage: Value(paymentQrImage),
        ),
      );
    }
    return {
      'id': business.id,
      'name': name,
      'ownerName': ownerName,
      'businessType': business.businessType,
      'phone': business.phone,
      'email': business.email,
      'address': business.address,
      'upiId': business.upiId,
      'logoImage': logoImage,
      'paymentQrImage': paymentQrImage,
      'website': business.website,
      'gstin': business.gstin,
      'upiName': business.upiName,
      'invoiceNotes': business.invoiceNotes,
      'termsAndConditions': business.termsAndConditions,
      'tagline': business.tagline,
      'preferredLanguage': lang,
      'preferred_language': lang,
      'createdAt': business.createdAt.toUtc().toIso8601String(),
      'updatedAt': business.updatedAt.toUtc().toIso8601String(),
      'deletedAt': business.deletedAt?.toUtc().toIso8601String(),
    };
  }

  Future<String?> _uploadBusinessAsset(
    BusinessesData business,
    String? value,
    String assetType,
  ) async {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    final user = _client.auth.currentUser;
    if (user == null) {
      throw StateError('Not signed in for business asset upload');
    }
    if (trimmed.startsWith('${user.id}/')) return trimmed;

    final file = File(trimmed);
    if (!await file.exists()) {
      // Keep supporting older Base64-backed profile images.
      try {
        base64Decode(trimmed.contains(',') ? trimmed.split(',').last : trimmed);
        return trimmed;
      } catch (_) {
        return null;
      }
    }
    final extension = file.path.toLowerCase().endsWith('.png') ? 'png' : 'jpg';
    final path = '${user.id}/${business.id}/profile/$assetType.$extension';
    await _client.storage
        .from('paper-receipts')
        .uploadBinary(
          path,
          await file.readAsBytes(),
          fileOptions: FileOptions(
            contentType: extension == 'png' ? 'image/png' : 'image/jpeg',
            upsert: true,
          ),
        );
    return path;
  }

  Future<String?> _restoreBusinessAsset(
    String? storagePath,
    String userId,
    String businessId,
    String assetType, {
    bool forceRefresh = false,
  }) async {
    final value = storagePath?.trim();
    if (value == null || value.isEmpty) return null;
    if (!value.startsWith('$userId/')) return value;

    final appDirectory = await getApplicationDocumentsDirectory();
    final assetsDirectory = Directory('${appDirectory.path}/business_assets');
    await assetsDirectory.create(recursive: true);
    final localFile = File(
      '${assetsDirectory.path}/remote_${assetType}_$businessId.jpg',
    );
    if (!forceRefresh && await localFile.exists()) return localFile.path;
    try {
      final bytes = await _client.storage
          .from('paper-receipts')
          .download(value);
      await localFile.writeAsBytes(bytes, flush: true);
      return localFile.path;
    } catch (_) {
      // Keep any existing local image or the remote path so a later restore
      // can retry the download without losing offline display.
      return await localFile.exists() ? localFile.path : value;
    }
  }

  Map<String, Object?> _customerPayload(
    Customer customer, {
    required int expectedVersion,
  }) => {
    'id': customer.id,
    'businessId': customer.businessId,
    'name': customer.name,
    'phone': customer.phone,
    'email': customer.email,
    'notes': customer.notes,
    'createdAt': customer.createdAt.toUtc().toIso8601String(),
    'updatedAt': customer.updatedAt.toUtc().toIso8601String(),
    'deletedAt': customer.deletedAt?.toUtc().toIso8601String(),
    'expectedVersion': expectedVersion,
  };

  Future<Map<String, Object?>> _invoicePayload(
    Invoice invoice,
    List<InvoiceItem> items,
  ) async {
    final receiptPath = await _uploadInvoiceReceiptImage(invoice);
    return {
      'invoice': {
        'id': invoice.id,
        'businessId': invoice.businessId,
        'customerId': invoice.customerId,
        'invoiceNumber': invoice.invoiceNumber,
        'issuedAt': invoice.issuedAt.toUtc().toIso8601String(),
        'dueAt': invoice.dueAt?.toUtc().toIso8601String(),
        'subtotalPaise': invoice.subtotalPaise,
        'discountPaise': invoice.discountPaise,
        'interestPaise': invoice.interestPaise,
        'paidPaise': invoice.paidPaise,
        'notes': invoice.notes,
        'paperReceiptImage': receiptPath,
        'createdAt': invoice.createdAt.toUtc().toIso8601String(),
        'updatedAt': invoice.updatedAt.toUtc().toIso8601String(),
        'deletedAt': invoice.deletedAt?.toUtc().toIso8601String(),
      },
      'items': items
          .map(
            (item) => {
              'id': item.id,
              'description': item.description.trim().isEmpty
                  ? 'Item'
                  : item.description.trim(),
              'quantityMilliunits': item.quantityMilliunits <= 0
                  ? 1000
                  : item.quantityMilliunits,
              'unitPricePaise': item.unitPricePaise,
              'lineTotalPaise': item.lineTotalPaise,
              'sortOrder': item.sortOrder,
            },
          )
          .toList(),
    };
  }

  Future<String?> _uploadInvoiceReceiptImage(Invoice invoice) async {
    final value = invoice.paperReceiptImage?.trim();
    if (value == null || value.isEmpty) return null;

    final user = _client.auth.currentUser;
    if (user == null) throw StateError('Not signed in for receipt upload');

    // Already a private cloud path from an earlier sync.
    if (value.startsWith('${user.id}/')) return value;

    final file = File(value);
    Uint8List? bytes;
    if (await file.exists()) {
      bytes = await file.readAsBytes();
    } else {
      // Preserve compatibility with older backups that stored image bytes
      // directly in the invoice field.
      final encoded = value.contains(',') ? value.split(',').last : value;
      try {
        bytes = base64Decode(encoded);
      } catch (_) {
        return null;
      }
    }

    final path = '${user.id}/${invoice.businessId}/invoices/${invoice.id}.jpg';
    await _client.storage
        .from('paper-receipts')
        .uploadBinary(
          path,
          bytes,
          fileOptions: const FileOptions(
            contentType: 'image/jpeg',
            upsert: true,
          ),
        );
    return path;
  }

  Future<String?> _restoreInvoiceReceiptImage(
    String? storagePath,
    String invoiceId, {
    bool forceRefresh = false,
  }) async {
    final value = storagePath?.trim();
    if (value == null || value.isEmpty) return null;
    final user = _client.auth.currentUser;
    if (user == null || !value.startsWith('${user.id}/')) return value;

    final appDirectory = await getApplicationDocumentsDirectory();
    final receiptsDirectory = Directory('${appDirectory.path}/receipts');
    await receiptsDirectory.create(recursive: true);
    final localFile = File('${receiptsDirectory.path}/receipt_$invoiceId.jpg');
    if (!forceRefresh && await localFile.exists()) return localFile.path;
    try {
      final bytes = await _client.storage
          .from('paper-receipts')
          .download(value);
      await localFile.writeAsBytes(bytes, flush: true);
      return localFile.path;
    } catch (_) {
      // Keep any existing local image or remote path so a later restore can retry
      return await localFile.exists() ? localFile.path : value;
    }
  }

  Map<String, Object?> _paymentPayload(Payment payment) => {
    'id': payment.id,
    'businessId': payment.businessId,
    'invoiceId': payment.invoiceId,
    'amountPaise': payment.amountPaise,
    'method': payment.method,
    'note': payment.note,
    'receivedAt': payment.receivedAt.toUtc().toIso8601String(),
    'createdAt': payment.createdAt.toUtc().toIso8601String(),
    'deletedAt': payment.deletedAt?.toUtc().toIso8601String(),
  };

  Map<String, Object?> _incomePayload(IncomeEntry income) => {
    'id': income.id,
    'businessId': income.businessId,
    'amountPaise': income.amountPaise,
    'description': income.description,
    'incomeDate': income.incomeDate.toUtc().toIso8601String(),
    'createdAt': income.createdAt.toUtc().toIso8601String(),
    'updatedAt': income.updatedAt.toUtc().toIso8601String(),
    'deletedAt': income.deletedAt?.toUtc().toIso8601String(),
  };

  Map<String, Object?> _expensePayload(Expense expense) => {
    'id': expense.id,
    'businessId': expense.businessId,
    'amountPaise': expense.amountPaise,
    'category': expense.category,
    'description': expense.description,
    'expenseDate': expense.expenseDate.toUtc().toIso8601String(),
    'createdAt': expense.createdAt.toUtc().toIso8601String(),
    'updatedAt': expense.updatedAt.toUtc().toIso8601String(),
    'deletedAt': expense.deletedAt?.toUtc().toIso8601String(),
  };

  Future<void> _markSynced(String id) =>
      (_database.update(
        _database.syncOperations,
      )..where((op) => op.id.equals(id))).write(
        SyncOperationsCompanion(
          status: const Value('synced'),
          lastAttemptAt: Value(DateTime.now().toUtc()),
        ),
      );

  Future<void> _markFailed(
    String id,
    String reason, {
    required bool permanent,
  }) async {
    final existing = await (_database.select(
      _database.syncOperations,
    )..where((op) => op.id.equals(id))).getSingleOrNull();
    final nextCount = (existing?.attemptCount ?? 0) + 1;
    await (_database.update(
      _database.syncOperations,
    )..where((op) => op.id.equals(id))).write(
      SyncOperationsCompanion(
        status: Value(
          '${permanent ? 'failed_permanent' : 'failed'}: ${_cleanReason(reason)}',
        ),
        attemptCount: Value(nextCount),
        lastAttemptAt: Value(DateTime.now().toUtc()),
      ),
    );
  }

  String _cleanReason(String reason) {
    final cleaned = reason.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    if (cleaned.length <= 240) return cleaned;
    return '${cleaned.substring(0, 237)}...';
  }
}
