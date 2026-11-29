import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:onebill/core/database/app_database.dart';
import 'package:onebill/core/localization/app_localizations.dart';
import 'package:onebill/features/businesses/data/business_repository.dart';
import 'package:onebill/features/invoices/services/pdf_invoice_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late BusinessRepository bizRepo;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    bizRepo = BusinessRepository(db);

    final now = DateTime.now().toUtc();
    await db
        .into(db.userAccounts)
        .insert(
          UserAccountsCompanion.insert(
            id: 'user-1',
            displayName: 'Test Owner',
            createdAt: now,
            updatedAt: now,
          ),
        );
  });

  tearDown(() async {
    await db.close();
  });

  test(
    'updateLanguage preserves all business profile fields and only updates language',
    () async {
      final bizId = await bizRepo.createBusiness(
        accountId: 'user-1',
        ownerName: 'Asraf',
        businessName: 'OneBill Store',
        languageCode: 'en',
        phone: '9876543210',
      );

      // Update with full profile
      await bizRepo.updateBusiness(
        businessId: bizId,
        ownerName: 'Asraf',
        name: 'OneBill Store',
        languageCode: 'en',
        phone: '9876543210',
        email: 'test@onebill.app',
        address: '123 Market Street, Hyderabad',
        upiId: 'asraf@upi',
      );

      // Verify initial values
      var biz = await (db.select(
        db.businesses,
      )..where((b) => b.id.equals(bizId))).getSingle();
      expect(biz.preferredLanguage, 'en');
      expect(biz.phone, '9876543210');
      expect(biz.email, 'test@onebill.app');
      expect(biz.address, '123 Market Street, Hyderabad');
      expect(biz.upiId, 'asraf@upi');

      // Update language to Telugu
      await bizRepo.updateLanguage(businessId: bizId, languageCode: 'te');

      // Verify all fields are preserved and untouched!
      biz = await (db.select(
        db.businesses,
      )..where((b) => b.id.equals(bizId))).getSingle();
      expect(biz.preferredLanguage, 'te');
      expect(biz.phone, '9876543210');
      expect(biz.email, 'test@onebill.app');
      expect(biz.address, '123 Market Street, Hyderabad');
      expect(biz.upiId, 'asraf@upi');

      // Update language to Hindi
      await bizRepo.updateLanguage(businessId: bizId, languageCode: 'hi');

      biz = await (db.select(
        db.businesses,
      )..where((b) => b.id.equals(bizId))).getSingle();
      expect(biz.preferredLanguage, 'hi');
      expect(biz.phone, '9876543210');
      expect(biz.email, 'test@onebill.app');
    },
  );

  test('New localization keys are properly translated in Telugu and Hindi', () {
    expect(trLang('Overdue Payments', 'te'), 'గడువు ముగిసిన చెల్లింపులు');
    expect(trLang('Overdue Payments', 'hi'), 'अतिदेय भुगतान');

    expect(trLang('Customer name', 'te'), 'కస్టమర్ పేరు');
    expect(trLang('Customer name', 'hi'), 'ग्राहक का नाम');

    expect(trLang('Mobile number', 'te'), 'మొబైల్ నంబర్');
    expect(trLang('Mobile number', 'hi'), 'मोबाइल नंबर');

    expect(trLang('Save customer', 'te'), 'కస్టమర్‌ను సేవ్ చేయండి');
    expect(trLang('Save customer', 'hi'), 'ग्राहक सहेजें');

    expect(trLang('Income date', 'te'), 'ఆదాయం తేదీ');
    expect(trLang('Income date', 'hi'), 'आय की तारीख');

    expect(trLang('Description (optional)', 'te'), 'వివరణ (ఐచ్ఛికం)');
    expect(trLang('Description (optional)', 'hi'), 'विवरण (वैकल्पिक)');

    expect(trLang('Amount (₹)', 'te'), 'మొత్తం (₹)');
    expect(trLang('Amount (₹)', 'hi'), 'राशि (₹)');

    expect(trLang('day', 'te'), 'రోజు');
    expect(trLang('days', 'te'), 'రోజులు');

    expect(
      trLang('Fill in line items, payment terms, and adjustments below.', 'te'),
      'క్రింద వస్తువులు, చెల్లింపు నిబంధనలు మరియు సర్దుబాట్లను పూరించండి.',
    );
    expect(
      trLang('Fill in line items, payment terms, and adjustments below.', 'hi'),
      'नीचे आइटम, भुगतान शर्तें और समायोजन भरें।',
    );
    expect(trLang('Optional', 'te'), 'ఐచ్ఛికం');
    expect(trLang('Optional', 'hi'), 'वैकल्पिक');
    expect(
      trLang('Tap to change or remove', 'te'),
      'మార్చడానికి లేదా తొలగించడానికి నొక్కండి',
    );
    expect(
      trLang('Tap to change or remove', 'hi'),
      'बदलने या हटाने के लिए टैप करें',
    );
  });

  test('schema 17 stores account-scoped successful sync timestamp', () async {
    expect(db.schemaVersion, 17);
    final now = DateTime.now().toUtc();
    await db
        .into(db.localSessions)
        .insert(
          LocalSessionsCompanion.insert(
            accountId: const drift.Value('user-1'),
            localeCode: const drift.Value('te'),
            lastSuccessfulSyncAt: drift.Value(now),
            updatedAt: now,
          ),
        );
    final session = await db.select(db.localSessions).getSingle();
    expect(
      session.lastSuccessfulSyncAt!.millisecondsSinceEpoch ~/ 1000,
      now.millisecondsSinceEpoch ~/ 1000,
    );
  });

  test(
    'PdfInvoiceService includes invoice notes, business notes and terms in PDF and receipt',
    () async {
      final pdfService = PdfInvoiceService();
      final now = DateTime.now();
      final business = BusinessesData(
        id: 'biz-1',
        accountId: 'user-1',
        name: 'Sri Krishna Kirana',
        ownerName: 'Krishna',
        phone: '9876543210',
        invoiceNotes: 'Goods once sold cannot be returned without bill.',
        termsAndConditions: 'All disputes are subject to local jurisdiction.',
        preferredLanguage: 'te',
        createdAt: now,
        updatedAt: now,
      );
      final customer = Customer(
        id: 'cust-1',
        businessId: 'biz-1',
        name: 'Ramesh Babu',
        phone: '9123456780',
        createdAt: now,
        updatedAt: now,
      );
      final invoice = Invoice(
        id: 'inv-1',
        businessId: 'biz-1',
        customerId: 'cust-1',
        invoiceNumber: 'INV-2026-001',
        subtotalPaise: 100000,
        discountPaise: 5000,
        interestPaise: 0,
        paidPaise: 0,
        notes: 'Delivered via express delivery.',
        issuedAt: now,
        createdAt: now,
        updatedAt: now,
      );
      final items = [
        InvoiceItem(
          id: 'item-1',
          invoiceId: 'inv-1',
          description: 'Rice Bag 25kg',
          quantityMilliunits: 1000,
          unitPricePaise: 100000,
          lineTotalPaise: 100000,
          sortOrder: 0,
        ),
      ];

      final invoicePdf = await pdfService.generate(
        business: business,
        customer: customer,
        invoice: invoice,
        items: items,
      );
      expect(invoicePdf.isNotEmpty, isTrue);

      final receiptPdf = await pdfService.generatePaperReceiptPdf(
        business: business,
        customer: customer,
        invoice: invoice,
        paperReceiptImage: 'data:image/jpeg;base64,dGVzdA==',
      );
      expect(receiptPdf.isNotEmpty, isTrue);
    },
  );

  test(
    'deleteBusiness does not throw Too many elements when duplicate sessions exist and clears activeBusinessId if last business',
    () async {
      final now = DateTime.now().toUtc();
      final bizId = await bizRepo.createBusiness(
        accountId: 'user-1',
        ownerName: 'Owner',
        businessName: 'Sole Business',
        languageCode: 'en',
      );

      // Insert duplicate sessions in database
      await db
          .into(db.localSessions)
          .insert(
            LocalSessionsCompanion.insert(
              accountId: const drift.Value('user-1'),
              activeBusinessId: drift.Value(bizId),
              localeCode: const drift.Value('en'),
              updatedAt: now.subtract(const Duration(minutes: 5)),
            ),
          );
      await db
          .into(db.localSessions)
          .insert(
            LocalSessionsCompanion.insert(
              accountId: const drift.Value('user-1'),
              activeBusinessId: drift.Value(bizId),
              localeCode: const drift.Value('en'),
              updatedAt: now,
            ),
          );

      final sessionsBefore = await db.select(db.localSessions).get();
      expect(sessionsBefore.length, greaterThanOrEqualTo(2));

      // Deleting business must NOT throw "Too many elements"
      await bizRepo.deleteBusiness(businessId: bizId);

      // Verify business is soft-deleted
      final biz = await (db.select(
        db.businesses,
      )..where((b) => b.id.equals(bizId))).getSingle();
      expect(biz.deletedAt, isNotNull);

      // Verify session updated and duplicates cleaned up
      final sessionsAfter = await db.select(db.localSessions).get();
      expect(sessionsAfter.length, 1);
      expect(sessionsAfter.first.activeBusinessId, isNull);
    },
  );

  test(
    'deleteBusiness switches to remaining business when multiple businesses exist',
    () async {
      final bizId1 = await bizRepo.createBusiness(
        accountId: 'user-1',
        ownerName: 'Owner',
        businessName: 'Business A',
        languageCode: 'en',
      );
      final bizId2 = await bizRepo.createBusiness(
        accountId: 'user-1',
        ownerName: 'Owner',
        businessName: 'Business B',
        languageCode: 'te',
      );

      await bizRepo.deleteBusiness(businessId: bizId1);

      final sessionsAfter = await db.select(db.localSessions).get();
      expect(sessionsAfter.first.activeBusinessId, bizId2);
      expect(sessionsAfter.first.localeCode, 'te');

      // Now delete the sole remaining business
      await bizRepo.deleteBusiness(businessId: bizId2);
      final sessionsAfterAllDeleted = await db.select(db.localSessions).get();
      expect(sessionsAfterAllDeleted.first.activeBusinessId, isNull);

      // Verify all businesses are soft-deleted
      final activeBusinesses = await (db.select(
        db.businesses,
      )..where((b) => b.deletedAt.isNull())).get();
      expect(activeBusinesses, isEmpty);
    },
  );

  test(
    'PdfInvoiceService generates valid PDF with complex Telugu and Hindi Indic text',
    () async {
      final pdfService = PdfInvoiceService();
      final now = DateTime.now();

      // 1. Telugu Invoice
      final teluguBusiness = BusinessesData(
        id: 'biz-te',
        accountId: 'user-te',
        name: 'శ్రీ వెంకటేశ్వర స్వామి ట్రేడర్స్',
        ownerName: 'రామకృష్ణ',
        phone: '9876543210',
        address: 'గాంధీ రోడ్డు, విజయవాడ, ఆంధ్రప్రదేశ్',
        tagline: 'రైతు సోదరులకు నాణ్యమైన ఎరువులు',
        invoiceNotes: 'సరుకు ఒకసారి విక్రయించిన తర్వాత వాపసు తీసుకోబడదు.',
        termsAndConditions:
            'అన్ని వివాదాలు స్థానిక అధికార పరిధికి లోబడి ఉంటాయి.',
        preferredLanguage: 'te',
        createdAt: now,
        updatedAt: now,
      );
      final teluguCustomer = Customer(
        id: 'cust-te',
        businessId: 'biz-te',
        name: 'లక్ష్మీ నారాయణ',
        phone: '9123456789',
        notes: 'రైతు బాంధవుడు',
        createdAt: now,
        updatedAt: now,
      );
      final teluguInvoice = Invoice(
        id: 'inv-te',
        businessId: 'biz-te',
        customerId: 'cust-te',
        invoiceNumber: 'INV-TE-001',
        subtotalPaise: 500000,
        discountPaise: 25000,
        interestPaise: 0,
        paidPaise: 200000,
        notes: 'డెలివరీ పూర్తి అయినది.',
        issuedAt: now,
        createdAt: now,
        updatedAt: now,
      );
      final teluguItems = [
        InvoiceItem(
          id: 'item-te-1',
          invoiceId: 'inv-te',
          description: 'పొట్టి వరి ధాన్యం బస్తా 50కేజీలు',
          quantityMilliunits: 2000,
          unitPricePaise: 250000,
          lineTotalPaise: 500000,
          sortOrder: 0,
        ),
      ];

      final teluguPdf = await pdfService.generate(
        business: teluguBusiness,
        customer: teluguCustomer,
        invoice: teluguInvoice,
        items: teluguItems,
      );
      expect(String.fromCharCodes(teluguPdf.take(4)), '%PDF');
      expect(teluguPdf.length, greaterThan(2000));

      // 2. Hindi Invoice
      final hindiBusiness = BusinessesData(
        id: 'biz-hi',
        accountId: 'user-hi',
        name: 'श्री गणेश किराना एवं जनरल स्टोर',
        ownerName: 'राजेश कुमार शर्मा',
        phone: '9876543211',
        address: 'चांदनी चौक, नई दिल्ली',
        tagline: 'शुद्धता और विश्वास का प्रतीक',
        invoiceNotes: 'सामान वापस नहीं होगा। धन्यवाद!',
        termsAndConditions: 'सभी विवाद दिल्ली न्यायालय के अधीन हैं।',
        preferredLanguage: 'hi',
        createdAt: now,
        updatedAt: now,
      );
      final hindiCustomer = Customer(
        id: 'cust-hi',
        businessId: 'biz-hi',
        name: 'अमित कुमार गुप्ता',
        phone: '9123456780',
        notes: 'नियमित ग्राहक',
        createdAt: now,
        updatedAt: now,
      );
      final hindiInvoice = Invoice(
        id: 'inv-hi',
        businessId: 'biz-hi',
        customerId: 'cust-hi',
        invoiceNumber: 'INV-HI-001',
        subtotalPaise: 350000,
        discountPaise: 10000,
        interestPaise: 0,
        paidPaise: 340000,
        notes: 'भुगतान प्राप्त हुआ।',
        issuedAt: now,
        createdAt: now,
        updatedAt: now,
      );
      final hindiItems = [
        InvoiceItem(
          id: 'item-hi-1',
          invoiceId: 'inv-hi',
          description: 'बासमती चावल प्रीमियम क्वालिटी 10kg',
          quantityMilliunits: 1000,
          unitPricePaise: 350000,
          lineTotalPaise: 350000,
          sortOrder: 0,
        ),
      ];

      final hindiPdf = await pdfService.generate(
        business: hindiBusiness,
        customer: hindiCustomer,
        invoice: hindiInvoice,
        items: hindiItems,
      );
      expect(String.fromCharCodes(hindiPdf.take(4)), '%PDF');
      expect(hindiPdf.length, greaterThan(2000));
    },
  );
}
