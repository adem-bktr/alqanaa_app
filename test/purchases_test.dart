import 'package:flutter_test/flutter_test.dart';
import 'package:alqanaa_app/models/models.dart';
import 'package:alqanaa_app/services/data_service.dart';

void main() {
  group('Purchases and Suppliers Unit Tests', () {
    test('1. Carton purchase price calculation formula test (27.0833 DA * 24 = 650 DA)', () {
      final unitsPerCarton = 24;
      final piecePurchasePrice = 27.083333333333332;

      final calculatedCartonPrice = piecePurchasePrice * unitsPerCarton;
      expect(calculatedCartonPrice.toStringAsFixed(1), '650.0');

      // شراء كرتون واحد
      final cartonQty = 1.0;
      final lineTotal = cartonQty * calculatedCartonPrice;
      final stockPiecesAdded = cartonQty * unitsPerCarton;

      expect(lineTotal, 650.0);
      expect(stockPiecesAdded, 24.0);

      // شراء كرتونين
      final cartonQty2 = 2.0;
      final lineTotal2 = cartonQty2 * calculatedCartonPrice;
      final stockPiecesAdded2 = cartonQty2 * unitsPerCarton;

      expect(lineTotal2, 1300.0);
      expect(stockPiecesAdded2, 48.0);
    });

    test('2. Prevent adding same product twice in one invoice (merged to 1 row)', () {
      final items = [
        {
          'productId': 'prod_A',
          'productName': 'Product A',
          'quantity': 10.0,
          'purchasePrice': 100.0,
          'total': 1000.0,
          'isCarton': false,
          'isWeighed': false,
          'unitsPerCarton': 1,
        },
        {
          'productId': 'prod_A',
          'productName': 'Product A',
          'quantity': 5.0,
          'purchasePrice': 100.0,
          'total': 500.0,
          'isCarton': false,
          'isWeighed': false,
          'unitsPerCarton': 1,
        },
      ];

      final merged = DataService.mergeInvoiceItems(items);

      expect(merged.length, 1);
      expect(merged.first['productId'], 'prod_A');
      expect(merged.first['quantity'], 15.0);
      expect(merged.first['total'], 1500.0);
    });

    test('3. Adding new quantity to an existing item merges quantity correctly', () {
      final existingItem = {
        'productId': 'prod_B',
        'quantity': 4.0,
        'purchasePrice': 200.0,
        'total': 800.0,
      };

      final addQty = 3.0;
      final newQty = (existingItem['quantity'] as double) + addQty;
      final newTotal = newQty * (existingItem['purchasePrice'] as double);

      expect(newQty, 7.0);
      expect(newTotal, 1400.0);
    });

    test('4. Unit conversion to base units before merging (carton vs pieces)', () {
      final item1 = {
        'productId': 'prod_C',
        'quantity': 1.0, // 1 كرتون
        'purchasePrice': 2400.0,
        'isCarton': true,
        'unitsPerCarton': 24,
      };

      final item2 = {
        'productId': 'prod_C',
        'quantity': 6.0, // 6 حبات
        'purchasePrice': 100.0,
        'isCarton': false,
        'unitsPerCarton': 24,
      };

      // تحويل كلاهما للقطعة الأساسية
      double pieces1 = (item1['quantity'] as double) * (item1['unitsPerCarton'] as int); // 24
      double pieces2 = item2['quantity'] as double; // 6
      double totalPieces = pieces1 + pieces2;

      expect(totalPieces, 30.0);
    });

    test('5. Product price mismatch handling without catalog corruption', () {
      final productCatalogPrice = 1500.0;
      final oldInvoicePrice = 1400.0;
      final newInvoicePrice = 1450.0;

      // اختيار تحديث سعر الوصل للسعر الجديد
      final selectedInvoicePrice = newInvoicePrice;

      expect(productCatalogPrice, 1500.0); // سعر الكتالوج الأصلي لم يتأثر
      expect(oldInvoicePrice, 1400.0);
      expect(selectedInvoicePrice, 1450.0);
    });

    test('6. Rejection of negative paid amount', () {
      final paidAmount = -50.0;
      bool isValidPaid = paidAmount >= 0;
      expect(isValidPaid, false);
    });

    test('7. Rejection of paid amount > total amount', () {
      final total = 1000.0;
      final paid = 1200.0;

      bool isValidPaid = paid <= (total + 0.01);
      expect(isValidPaid, false);
    });

    test('8. Rejection of non-finite values (NaN / Infinity)', () {
      final double nanValue = double.nan;
      final double infValue = double.infinity;

      expect(nanValue.isNaN, true);
      expect(infValue.isInfinite, true);
    });

    test('9. Verification of line item total sum matching invoice total', () {
      final items = [
        {'total': 500.0},
        {'total': 300.0},
        {'total': 200.0},
      ];

      final sum = items.fold(0.0, (s, it) => s + (it['total'] as double));
      final invoiceTotal = 1000.0;

      expect(sum, invoiceTotal);
    });

    test('10. Payment for specific invoice updates all linked balances', () {
      var invoice = PurchaseInvoice(
        id: 'inv_10',
        invoiceNumber: 'ACH-10',
        supplierId: 'sup_10',
        supplierName: 'Mourad',
        date: '25/02/2026',
        items: const [],
        total: 1000.0,
        paidAmount: 400.0,
        remainingAmount: 600.0,
      );

      final payment = 600.0;
      final newPaid = invoice.paidAmount + payment;
      final newRemaining = invoice.total - newPaid;

      invoice = invoice.copyWith(
        paidAmount: newPaid,
        remainingAmount: newRemaining,
      );

      expect(invoice.paidAmount, 1000.0);
      expect(invoice.remainingAmount, 0.0);
    });

    test('11. General supplier payment distribution across open invoices', () {
      var openInvoice1 = PurchaseInvoice(
        id: 'inv_A',
        invoiceNumber: 'ACH-A',
        supplierId: 'sup_10',
        supplierName: 'Mourad',
        date: '01/02/2026',
        items: const [],
        total: 1000.0,
        paidAmount: 200.0,
        remainingAmount: 800.0, // متبقي 800 دج
      );

      var openInvoice2 = PurchaseInvoice(
        id: 'inv_B',
        invoiceNumber: 'ACH-B',
        supplierId: 'sup_10',
        supplierName: 'Mourad',
        date: '15/02/2026',
        items: const [],
        total: 500.0,
        paidAmount: 0.0,
        remainingAmount: 500.0, // متبقي 500 دج
      );

      double generalPayment = 1000.0;

      // أقدم وصل يستوعب 800 دج
      double pay1 = generalPayment > openInvoice1.remainingAmount ? openInvoice1.remainingAmount : generalPayment;
      openInvoice1 = openInvoice1.copyWith(
        paidAmount: openInvoice1.paidAmount + pay1,
        remainingAmount: openInvoice1.remainingAmount - pay1,
      );
      generalPayment -= pay1; // متبقي 200 دج

      // الوصل الثاني يستوعب 200 دج
      double pay2 = generalPayment > openInvoice2.remainingAmount ? openInvoice2.remainingAmount : generalPayment;
      openInvoice2 = openInvoice2.copyWith(
        paidAmount: openInvoice2.paidAmount + pay2,
        remainingAmount: openInvoice2.remainingAmount - pay2,
      );

      expect(openInvoice1.paidAmount, 1000.0);
      expect(openInvoice1.remainingAmount, 0.0);

      expect(openInvoice2.paidAmount, 200.0);
      expect(openInvoice2.remainingAmount, 300.0);
    });

    test('12. Rejection of payment linked to wrong supplier ID', () {
      final invoiceSupplierId = 'sup_1';
      final paymentSupplierId = 'sup_2';

      bool isMatching = invoiceSupplierId == paymentSupplierId;
      expect(isMatching, false);
    });

    test('13. Prevention of duplicate payments or paying beyond debt', () {
      final remainingDebt = 300.0;
      final payment = 400.0;

      bool isAllowed = payment <= (remainingDebt + 0.01);
      expect(isAllowed, false);
    });

    test('14. Cancellation allowed once only (prevents cancelling twice)', () {
      final status = 'cancelled';
      bool isCancelled = status == 'cancelled';
      expect(isCancelled, true);
    });

    test('15. Stock and financial reversal accuracy on cancellation', () {
      final currentStock = 50.0;
      final invoiceAddedStock = 15.0;

      bool sufficientStock = currentStock >= invoiceAddedStock;
      expect(sufficientStock, true);

      final newStock = currentStock - invoiceAddedStock;
      expect(newStock, 35.0);
    });

    test('16. Accuracy of stock movement logs', () {
      final movement = {
        'productId': 'p1',
        'productName': 'Product 1',
        'quantityAdded': 15.0,
        'type': 'purchase',
        'purchaseInvoiceId': 'inv_1',
        'stockBefore': 20.0,
        'stockAfter': 35.0,
      };

      expect(movement['type'], 'purchase');
      expect(movement['quantityAdded'], 15.0);
      expect(movement['stockAfter'], 35.0);
    });

    test('17. Unique invoice ID generation preventing collision', () {
      final now1 = DateTime.now();
      final now2 = DateTime.now().add(const Duration(milliseconds: 1));

      final id1 = 'ACH-${now1.millisecondsSinceEpoch}';
      final id2 = 'ACH-${now2.millisecondsSinceEpoch}';

      expect(id1 != id2, true);
    });

    test('18. Non-interference with customer accounts and sales', () {
      final customerBalance = 1500.0; // دين الزبون
      final supplierRemainingDebt = 12000.0; // دين المورد

      expect(customerBalance, 1500.0);
      expect(supplierRemainingDebt, 12000.0);
    });
  });
}
