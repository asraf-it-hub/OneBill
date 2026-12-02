import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';

class BusinessRepository {
  BusinessRepository(this._database);
  final AppDatabase _database;
  static const _uuid = Uuid();

  Stream<LocalSession?> watchSession() {
    final query = _database.select(_database.localSessions);
    final activeUser = _currentUser;
    if (activeUser != null) {
      query.where((session) => session.accountId.equals(activeUser.id));
    }
    return (query
          ..orderBy([(session) => OrderingTerm.desc(session.updatedAt)])
          ..limit(1))
        .watchSingleOrNull();
  }

  User? get _currentUser {
    try {
      return Supabase.instance.client.auth.currentUser;
    } catch (_) {
      return null;
    }
  }

  Stream<List<BusinessesData>> watchBusinesses(String accountId) {
    final activeUser = _currentUser;
    final effectiveId = activeUser?.id ?? accountId;
    return (_database.select(_database.businesses)
          // Never broaden this query to include both the requested account and
          // the current auth account. During account switching that can expose
          // the previous account's businesses for one frame.
          ..where((b) => b.accountId.equals(effectiveId) & b.deletedAt.isNull())
          ..orderBy([(b) => OrderingTerm.asc(b.name)]))
        .watch();
  }

  Future<void> createLocalWorkspace({
    String? accountId,
    required String ownerName,
    required String businessName,
    required String languageCode,
    String? phone,
  }) async {
    final now = DateTime.now().toUtc();
    final activeUser = _currentUser;
    final effectiveAccountId = activeUser?.id ?? accountId ?? _uuid.v4();
    final businessId = _uuid.v4();
    await _database.transaction(() async {
      await _database
          .into(_database.userAccounts)
          .insertOnConflictUpdate(
            UserAccountsCompanion.insert(
              id: effectiveAccountId,
              displayName: ownerName.trim(),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await _database
          .into(_database.businesses)
          .insert(
            BusinessesCompanion.insert(
              id: businessId,
              accountId: effectiveAccountId,
              ownerName: ownerName.trim(),
              name: businessName.trim(),
              phone: Value(
                phone?.trim().isEmpty ?? true ? null : phone!.trim(),
              ),
              preferredLanguage: Value(languageCode),
              createdAt: now,
              updatedAt: now,
            ),
          );
      final existingSessions =
          await (_database.select(_database.localSessions)
                ..where((s) => s.accountId.equals(effectiveAccountId))
                ..orderBy([(s) => OrderingTerm.desc(s.updatedAt)]))
              .get();

      if (existingSessions.isNotEmpty) {
        final mainSession = existingSessions.first;
        await (_database.update(
          _database.localSessions,
        )..where((s) => s.id.equals(mainSession.id))).write(
          LocalSessionsCompanion(
            accountId: Value(effectiveAccountId),
            activeBusinessId: Value(businessId),
            localeCode: Value(languageCode),
            updatedAt: Value(now),
          ),
        );
        if (existingSessions.length > 1) {
          final duplicateIds = existingSessions
              .skip(1)
              .map((s) => s.id)
              .toList();
          await (_database.delete(
            _database.localSessions,
          )..where((s) => s.id.isIn(duplicateIds))).go();
        }
      } else {
        await _database
            .into(_database.localSessions)
            .insert(
              LocalSessionsCompanion.insert(
                accountId: Value(effectiveAccountId),
                activeBusinessId: Value(businessId),
                localeCode: Value(languageCode),
                updatedAt: now,
              ),
            );
      }
      await _enqueue(
        businessId: businessId,
        entityType: 'business',
        entityId: businessId,
        operationType: 'BusinessCreated',
        payload: {
          'id': businessId,
          'name': businessName.trim(),
          'ownerName': ownerName.trim(),
          'phone': _blankToNull(phone),
          'preferredLanguage': languageCode,
          'createdAt': now.toIso8601String(),
          'updatedAt': now.toIso8601String(),
        },
        now: now,
      );
    });
  }

  Future<void> switchBusiness({
    required int sessionId,
    required String businessId,
  }) async {
    final business =
        await (_database.select(_database.businesses)
              ..where((b) => b.id.equals(businessId) & b.deletedAt.isNull()))
            .getSingle();
    final session = await (_database.select(
      _database.localSessions,
    )..where((s) => s.id.equals(sessionId))).getSingleOrNull();
    if (session == null || session.accountId != business.accountId) {
      throw StateError('Business does not belong to the active account.');
    }
    final activeUser = _currentUser;
    if (activeUser != null && activeUser.id != business.accountId) {
      throw StateError('Business does not belong to the signed-in account.');
    }
    await (_database.update(
      _database.localSessions,
    )..where((s) => s.id.equals(sessionId))).write(
      LocalSessionsCompanion(
        accountId: Value(business.accountId),
        activeBusinessId: Value(businessId),
        localeCode: Value(business.preferredLanguage),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
  }

  Future<String> createBusiness({
    required String accountId,
    required String ownerName,
    required String businessName,
    required String languageCode,
    String? phone,
  }) async {
    final now = DateTime.now().toUtc();
    final businessId = _uuid.v4();
    final activeUser = _currentUser;
    final effectiveAccountId = activeUser?.id ?? accountId;
    await _database.transaction(() async {
      var account =
          await (_database.select(_database.userAccounts)
                ..where((entry) => entry.id.equals(effectiveAccountId)))
              .getSingleOrNull();
      if (account == null) {
        await _database
            .into(_database.userAccounts)
            .insertOnConflictUpdate(
              UserAccountsCompanion.insert(
                id: effectiveAccountId,
                displayName: ownerName.trim(),
                createdAt: now,
                updatedAt: now,
              ),
            );
      }
      await _database
          .into(_database.businesses)
          .insert(
            BusinessesCompanion.insert(
              id: businessId,
              accountId: effectiveAccountId,
              ownerName: ownerName.trim(),
              name: businessName.trim(),
              phone: Value(
                phone?.trim().isEmpty ?? true ? null : phone!.trim(),
              ),
              preferredLanguage: Value(languageCode),
              createdAt: now,
              updatedAt: now,
            ),
          );
      final sessions = await (_database.select(
        _database.localSessions,
      )..where((s) => s.accountId.equals(effectiveAccountId))).get();
      for (final s in sessions) {
        if (s.accountId != effectiveAccountId) {
          await (_database.update(
            _database.localSessions,
          )..where((row) => row.id.equals(s.id))).write(
            LocalSessionsCompanion(accountId: Value(effectiveAccountId)),
          );
        }
      }
      await _enqueue(
        businessId: businessId,
        entityType: 'business',
        entityId: businessId,
        operationType: 'BusinessCreated',
        payload: {
          'id': businessId,
          'name': businessName.trim(),
          'ownerName': ownerName.trim(),
          'phone': _blankToNull(phone),
          'preferredLanguage': languageCode,
          'createdAt': now.toIso8601String(),
          'updatedAt': now.toIso8601String(),
        },
        now: now,
      );
    });
    return businessId;
  }

  Future<void> updateBusiness({
    required String businessId,
    required String ownerName,
    required String name,
    required String languageCode,
    String? phone,
    String? email,
    String? address,
    String? website,
    String? tagline,
    String? gstin,
    String? upiId,
    String? upiName,
    String? invoiceNotes,
    String? termsAndConditions,
    String? logoImage,
    String? paymentQrImage,
  }) async {
    if (ownerName.trim().isEmpty || name.trim().isEmpty) {
      throw ArgumentError('Owner name and business name are required.');
    }
    final now = DateTime.now().toUtc();
    await _database.transaction(() async {
      final business =
          await (_database.select(_database.businesses)..where(
                (entry) =>
                    entry.id.equals(businessId) & entry.deletedAt.isNull(),
              ))
              .getSingle();
      final activeUser = _currentUser;
      if (activeUser != null && activeUser.id != business.accountId) {
        throw StateError('Business does not belong to the signed-in account.');
      }
      await (_database.update(
        _database.businesses,
      )..where((entry) => entry.id.equals(businessId))).write(
        BusinessesCompanion(
          ownerName: Value(ownerName.trim()),
          name: Value(name.trim()),
          phone: Value(_blankToNull(phone)),
          email: Value(_blankToNull(email)),
          address: Value(_blankToNull(address)),
          website: Value(_blankToNull(website)),
          tagline: Value(_blankToNull(tagline)),
          gstin: Value(_blankToNull(gstin)),
          upiId: Value(_blankToNull(upiId)),
          upiName: Value(_blankToNull(upiName)),
          invoiceNotes: Value(_blankToNull(invoiceNotes)),
          termsAndConditions: Value(_blankToNull(termsAndConditions)),
          logoImage: Value(_blankToNull(logoImage)),
          paymentQrImage: Value(_blankToNull(paymentQrImage)),
          preferredLanguage: Value(languageCode),
          updatedAt: Value(now),
        ),
      );
      await (_database.update(
        _database.localSessions,
      )..where((session) => session.activeBusinessId.equals(businessId))).write(
        LocalSessionsCompanion(
          localeCode: Value(languageCode),
          updatedAt: Value(now),
        ),
      );
      await _enqueue(
        businessId: businessId,
        entityType: 'business',
        entityId: businessId,
        operationType: 'BusinessProfileUpdated',
        payload: {
          'id': businessId,
          'name': name.trim(),
          'ownerName': ownerName.trim(),
          'phone': _blankToNull(phone),
          'email': _blankToNull(email),
          'address': _blankToNull(address),
          'website': _blankToNull(website),
          'tagline': _blankToNull(tagline),
          'gstin': _blankToNull(gstin),
          'upiId': _blankToNull(upiId),
          'upiName': _blankToNull(upiName),
          'invoiceNotes': _blankToNull(invoiceNotes),
          'termsAndConditions': _blankToNull(termsAndConditions),
          'logoImage': _blankToNull(logoImage),
          'paymentQrImage': _blankToNull(paymentQrImage),
          'preferredLanguage': languageCode,
          'createdAt': business.createdAt.toUtc().toIso8601String(),
          'updatedAt': now.toIso8601String(),
        },
        now: now,
      );
    });
  }

  Future<void> updateLanguage({
    required String businessId,
    required String languageCode,
  }) async {
    final now = DateTime.now().toUtc();
    await _database.transaction(() async {
      final business =
          await (_database.select(_database.businesses)..where(
                (entry) =>
                    entry.id.equals(businessId) & entry.deletedAt.isNull(),
              ))
              .getSingleOrNull();
      if (business == null) return;
      final activeUser = _currentUser;
      if (activeUser != null && activeUser.id != business.accountId) {
        throw StateError('Business does not belong to the signed-in account.');
      }

      await (_database.update(
        _database.businesses,
      )..where((entry) => entry.id.equals(businessId))).write(
        BusinessesCompanion(
          preferredLanguage: Value(languageCode),
          updatedAt: Value(now),
        ),
      );
      await (_database.update(
        _database.localSessions,
      )..where((session) => session.activeBusinessId.equals(businessId))).write(
        LocalSessionsCompanion(
          localeCode: Value(languageCode),
          updatedAt: Value(now),
        ),
      );
      await _enqueue(
        businessId: businessId,
        entityType: 'business',
        entityId: businessId,
        operationType: 'BusinessProfileUpdated',
        payload: {
          'id': businessId,
          'name': business.name,
          'ownerName': business.ownerName,
          'phone': business.phone,
          'email': business.email,
          'address': business.address,
          'website': business.website,
          'tagline': business.tagline,
          'gstin': business.gstin,
          'upiId': business.upiId,
          'upiName': business.upiName,
          'invoiceNotes': business.invoiceNotes,
          'termsAndConditions': business.termsAndConditions,
          'logoImage': business.logoImage,
          'paymentQrImage': business.paymentQrImage,
          'preferredLanguage': languageCode,
          'createdAt': business.createdAt.toUtc().toIso8601String(),
          'updatedAt': now.toIso8601String(),
        },
        now: now,
      );
    });
  }

  Future<void> deleteBusiness({required String businessId}) async {
    final now = DateTime.now().toUtc();
    await _database.transaction(() async {
      final business = await (_database.select(
        _database.businesses,
      )..where((entry) => entry.id.equals(businessId))).getSingleOrNull();
      if (business == null) return;

      await (_database.update(
        _database.businesses,
      )..where((entry) => entry.id.equals(businessId))).write(
        BusinessesCompanion(deletedAt: Value(now), updatedAt: Value(now)),
      );

      await _enqueue(
        businessId: businessId,
        entityType: 'business',
        entityId: businessId,
        operationType: 'BusinessDeleted',
        payload: {
          'id': businessId,
          'deletedAt': now.toIso8601String(),
          'updatedAt': now.toIso8601String(),
        },
        now: now,
      );

      // Only select another business from the same account. Falling back to a
      // different account would leak private data after a deletion.
      final remainingBusinesses =
          await (_database.select(_database.businesses)
                ..where(
                  (b) =>
                      b.accountId.equals(business.accountId) &
                      b.id.equals(businessId).not() &
                      b.deletedAt.isNull(),
                )
                ..orderBy([(b) => OrderingTerm.asc(b.name)]))
              .get();

      final allSessions =
          await (_database.select(_database.localSessions)
                ..where((s) => s.accountId.equals(business.accountId))
                ..orderBy([(s) => OrderingTerm.desc(s.updatedAt)]))
              .get();

      final String? nextId = remainingBusinesses.isNotEmpty
          ? remainingBusinesses.first.id
          : null;
      final String? nextLang = remainingBusinesses.isNotEmpty
          ? remainingBusinesses.first.preferredLanguage
          : null;

      if (allSessions.isNotEmpty) {
        final mainSession = allSessions.first;
        await (_database.update(
          _database.localSessions,
        )..where((s) => s.id.equals(mainSession.id))).write(
          LocalSessionsCompanion(
            accountId: Value(business.accountId),
            activeBusinessId: Value(nextId),
            localeCode: nextLang != null
                ? Value(nextLang)
                : const Value.absent(),
            updatedAt: Value(now),
          ),
        );

        if (allSessions.length > 1) {
          final duplicateIds = allSessions.skip(1).map((s) => s.id).toList();
          await (_database.delete(
            _database.localSessions,
          )..where((s) => s.id.isIn(duplicateIds))).go();
        }
      } else {
        await _database
            .into(_database.localSessions)
            .insert(
              LocalSessionsCompanion.insert(
                accountId: Value(business.accountId),
                activeBusinessId: Value(nextId),
                localeCode: Value(nextLang ?? 'en'),
                updatedAt: now,
              ),
            );
      }
    });
  }

  /// Permanently removes a business and all of its local/cloud records.
  /// Cloud deletion is confirmed first so a temporary network failure never
  /// leaves the local and cloud workspaces in different states.
  Future<void> deleteBusinessPermanently({required String businessId}) async {
    final user = _currentUser;
    if (user != null) {
      try {
        await Supabase.instance.client.rpc(
          'delete_business_permanently',
          params: {'p_business_id': businessId},
        );
      } on PostgrestException catch (e) {
        // If the business was created offline or already removed on the server,
        // proceed with local deletion.
        if (e.code != 'P0001') rethrow;
      }
      // Storage is private and namespaced by user/business. Recursively collect
      // nested objects (e.g. profile/, invoices/, receipt subfolders) before
      // removing them.
      try {
        Future<List<String>> collectStoragePaths(String prefix) async {
          final collected = <String>[];
          var offset = 0;
          const pageSize = 1000;
          while (true) {
            final entries = await Supabase.instance.client.storage
                .from('paper-receipts')
                .list(
                  path: prefix,
                  searchOptions: SearchOptions(limit: pageSize, offset: offset),
                );
            for (final entry in entries) {
              if (entry.name.isEmpty) continue;
              final childPath = '$prefix/${entry.name}';
              if (entry.id != null) {
                collected.add(childPath);
              } else {
                collected.addAll(await collectStoragePaths(childPath));
              }
            }
            if (entries.length < pageSize) break;
            offset += entries.length;
          }
          return collected;
        }

        final paths = await collectStoragePaths('${user.id}/$businessId');
        for (var i = 0; i < paths.length; i += 1000) {
          final batch = paths.sublist(
            i,
            i + 1000 > paths.length ? paths.length : i + 1000,
          );
          await Supabase.instance.client.storage
              .from('paper-receipts')
              .remove(batch);
        }
      } catch (_) {
        // Database deletion is authoritative; orphaned storage is harmless
        // and can be cleaned by account deletion support tooling.
      }
    }

    final paths = <String>{};
    await (_database.transaction(() async {
      final business = await (_database.select(
        _database.businesses,
      )..where((row) => row.id.equals(businessId))).getSingleOrNull();
      if (business == null) return;
      paths.addAll([
        if (business.logoImage?.trim().isNotEmpty == true)
          business.logoImage!.trim(),
        if (business.paymentQrImage?.trim().isNotEmpty == true)
          business.paymentQrImage!.trim(),
      ]);
      final invoices = await (_database.select(
        _database.invoices,
      )..where((row) => row.businessId.equals(businessId))).get();
      paths.addAll(
        invoices
            .map((row) => row.paperReceiptImage)
            .whereType<String>()
            .where((path) => path.trim().isNotEmpty),
      );
      final receipts = await (_database.select(
        _database.paperReceipts,
      )..where((row) => row.businessId.equals(businessId))).get();
      paths.addAll(
        receipts
            .map((row) => row.imagePath)
            .where((path) => path.trim().isNotEmpty),
      );
      final invoiceIds = invoices.map((row) => row.id).toList();
      if (invoiceIds.isNotEmpty) {
        await (_database.delete(
          _database.invoiceItems,
        )..where((row) => row.invoiceId.isIn(invoiceIds))).go();
      }
      await (_database.delete(
        _database.payments,
      )..where((row) => row.businessId.equals(businessId))).go();
      await (_database.delete(
        _database.invoices,
      )..where((row) => row.businessId.equals(businessId))).go();
      await (_database.delete(
        _database.paperReceipts,
      )..where((row) => row.businessId.equals(businessId))).go();
      await (_database.delete(
        _database.customers,
      )..where((row) => row.businessId.equals(businessId))).go();
      await (_database.delete(
        _database.incomeEntries,
      )..where((row) => row.businessId.equals(businessId))).go();
      await (_database.delete(
        _database.expenses,
      )..where((row) => row.businessId.equals(businessId))).go();
      await (_database.delete(
        _database.syncOperations,
      )..where((row) => row.businessId.equals(businessId))).go();
      await (_database.delete(
        _database.appNotifications,
      )..where((row) => row.businessId.equals(businessId))).go();
      await (_database.delete(
        _database.invoiceSequences,
      )..where((row) => row.businessId.equals(businessId))).go();
      // Reassign localSessions to another remaining business for this account
      // (or clear activeBusinessId) BEFORE deleting the business row to satisfy
      // the active_business_id foreign key constraint.
      final now = DateTime.now().toUtc();
      final remaining =
          await (_database.select(_database.businesses)
                ..where(
                  (b) =>
                      b.accountId.equals(business.accountId) &
                      b.deletedAt.isNull() &
                      b.id.equals(businessId).not(),
                )
                ..orderBy([(b) => OrderingTerm.asc(b.name)]))
              .get();
      final nextId = remaining.isNotEmpty ? remaining.first.id : null;
      final nextLang = remaining.isNotEmpty
          ? remaining.first.preferredLanguage
          : null;
      await (_database.update(
        _database.localSessions,
      )..where((row) => row.activeBusinessId.equals(businessId))).write(
        LocalSessionsCompanion(
          activeBusinessId: Value(nextId),
          localeCode: nextLang != null ? Value(nextLang) : const Value.absent(),
          updatedAt: Value(now),
        ),
      );
      await (_database.delete(
        _database.businesses,
      )..where((row) => row.id.equals(businessId))).go();
    }));

    final appDir = await getApplicationDocumentsDirectory();
    final roots = [
      Directory('${appDir.path}${Platform.pathSeparator}receipts'),
      Directory('${appDir.path}${Platform.pathSeparator}business_assets'),
    ];
    for (final path in paths) {
      final file = File(path);
      if (await file.exists() &&
          roots.any(
            (root) => file.absolute.path.startsWith(root.absolute.path),
          )) {
        try {
          await file.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> updateSessionLanguage({
    required int sessionId,
    required String languageCode,
  }) async {
    final now = DateTime.now().toUtc();
    await (_database.update(
      _database.localSessions,
    )..where((s) => s.id.equals(sessionId))).write(
      LocalSessionsCompanion(
        localeCode: Value(languageCode),
        updatedAt: Value(now),
      ),
    );
  }

  String? _blankToNull(String? value) =>
      value == null || value.trim().isEmpty ? null : value.trim();

  Future<void> _enqueue({
    required String businessId,
    required String entityType,
    required String entityId,
    required String operationType,
    required Map<String, Object?> payload,
    required DateTime now,
  }) {
    return _database
        .into(_database.syncOperations)
        .insert(
          SyncOperationsCompanion.insert(
            id: _uuid.v4(),
            businessId: Value(businessId),
            entityType: entityType,
            entityId: entityId,
            operationType: operationType,
            payloadJson: jsonEncode(payload),
            createdAt: now,
          ),
        );
  }
}
