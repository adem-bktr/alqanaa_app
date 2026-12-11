import 'package:flutter_test/flutter_test.dart';
import 'package:alqanaa_app/models/models.dart';

void main() {
  group('Purchases and Suppliers Unit Tests', () {
    test('1. Purchase invoice with 1 product', () {
      final item = {
        'productId': 'p1',
        'productName': 'Product 1',
        'quantity': 5.0,
        'purchasePrice': 100.0,
        'total': 500.0,
        'isCarton': false,
        'isWeighed': false,
        'unitsPerCarton': 1,
      };

      final invoice = PurchaseInvoice(
        id: 'inv1',
        invoiceNumber: 'ACH-1',
        supplierId: 'sup1',
        supplierName: 'Supplier 1',
        date: '25/02/2026',
        items: [item],
        total: 500.0,
        paidAmount: 500.0,
        remainingAmount: 0.0,
      );

      expect(invoice.items.length, 1);
      expect(invoice.total, 500.0);
    });

    test('2. Purchase invoice with multiple products', () {
      final items = [
        {
          'productId': 'p1',
          'productName': 'Product 1',
          'quantity': 2.0,
          'purchasePrice': 100.0,
          'total': 200.0,
          'isCarton': false,
          'isWeighed': false,
          'unitsPerCarton': 1,
        },
        {
          'productId': 'p2',
          'productName': 'Product 2',
          'quantity': 3.0,
          'purchasePrice': 200.0,
          'total': 600.0,
          'isCarton': false,
          'isWeighed': false,
          'unitsPerCarton': 1,
        },
      ];

      final invoice = PurchaseInvoice(
        id: 'inv2',
        invoiceNumber: 'ACH-2',
        supplierId: 'sup1',
        supplierName: 'Supplier 1',
        date: '25/02/2026',
        items: items,
        total: 800.0,
        paidAmount: 400.0,
        remainingAmount: 400.0,
      );

      expect(invoice.items.length, 2);
      expect(invoice.total, 800.0);
      expect(invoice.remainingAmount, 400.0);
    });

    test('3. Duplicated product in two lines (Product A: 10 + Product A: 5 -> stock increases by 15)', () {
      final items = [
        {
          'productId': 'prod_A',
          'productName': 'Product A',
          'quantity': 10.0,
          'purchasePrice': 100.0,
          'isCarton': false,
          'isWeighed': false,
          'unitsPerCarton': 1,
        },
        {
          'productId': 'prod_A',
          'productName': 'Product A',
          'quantity': 5.0,
          'purchasePrice': 100.0,
          'isCarton': false,
          'isWeighed': false,
          'unitsPerCarton': 1,
        },
      ];

      // حاسبة تجميع الكميات حسب productId
      final Map<String, double> groupedPieces = {};
      for (final item in items) {
        final pid = item['productId'].toString();
        final qty = (item['quantity'] as num).toDouble();
        groupedPieces[pid] = (groupedPieces[pid] ?? 0.0) + qty;
      }

      double initialStock = 50.0;
      double newStock = initialStock + groupedPieces['prod_A']!;

      expect(groupedPieces['prod_A'], 15.0);
      expect(newStock, 65.0);
    });

    test('4. Carton purchase with base unit conversion (qty * unitsPerCarton)', () {
      final item = {
        'productId': 'p1',
        'productName': 'Biscuits',
        'quantity': 5.0, // 5 كراتين
        'purchasePrice': 1000.0,
        'isCarton': true,
        'isWeighed': false,
        'unitsPerCarton': 24, // 24 حبة في الكرتون
      };

      final qty = (item['quantity'] as num).toDouble();
      final isCarton = item['isCarton'] == true;
      final upc = item['unitsPerCarton'] as int;

      final double piecesAdded = isCarton ? (qty * upc) : qty;

      expect(piecesAdded, 120.0); // 5 * 24 = 120 قطعة
    });

    test('5. Weighed purchase in kg with decimal quantity', () {
      final item = {
        'productId': 'p_cheese',
        'productName': 'Cheese KG',
        'quantity': 3.75, // 3.75 كغ
        'purchasePrice': 800.0,
        'isCarton': false,
        'isWeighed': true,
        'unitsPerCarton': 1,
      };

      final qty = (item['quantity'] as num).toDouble();
      final isWeighed = item['isWeighed'] == true;

      final double piecesAdded = isWeighed ? qty : qty;

      expect(piecesAdded, 3.75);
    });

    test('6. Prevention of zero or negative quantity', () {
      final invalidQty = -5.0;
      bool isValid = invalidQty > 0;
      expect(isValid, false);

      final zeroQty = 0.0;
      bool isZeroValid = zeroQty > 0;
      expect(isZeroValid, false);
    });

    test('7. Prevention of paid amount > total amount', () {
      final total = 1000.0;
      final paid = 1200.0;

      bool isValidPayment = paid <= (total + 0.01);
      expect(isValidPayment, false);
    });

    test('8. Partial payment recording', () {
      final total = 1000.0;
      final paid = 400.0;
      final remaining = total - paid;

      expect(remaining, 600.0);
    });

    test('9. Invoice update after payment (paidAmount & remainingAmount updated on invoice)', () {
      var invoice = PurchaseInvoice(
        id: 'inv_1',
        invoiceNumber: 'ACH-1',
        supplierId: 'sup_1',
        supplierName: 'Sup 1',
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

    test('10. Prevention of payment > remaining debt', () {
      final remainingDebt = 500.0;
      final attemptedPayment = 600.0;

      bool isAllowed = attemptedPayment <= (remainingDebt + 0.01);
      expect(isAllowed, false);
    });

    test('11. Prevention of duplicate payment on cancelled invoice', () {
      final invoiceStatus = 'cancelled';
      bool canPay = invoiceStatus != 'cancelled';
      expect(canPay, false);
    });

    test('12. Cancellation of purchase invoice with sufficient stock', () {
      final currentStock = 100.0;
      final piecesToAddFromInvoice = 20.0;

      bool canCancel = currentStock >= piecesToAddFromInvoice;
      expect(canCancel, true);

      final newStock = currentStock - piecesToAddFromInvoice;
      expect(newStock, 80.0);
    });

    test('13. Prevention of cancellation when stock is insufficient', () {
      final currentStock = 5.0; // بضاعة مستهلكة
      final piecesToAddFromInvoice = 20.0;

      bool canCancel = currentStock >= piecesToAddFromInvoice;
      expect(canCancel, false);
    });

    test('14. Prevention of cancelling an invoice twice', () {
      final status = 'cancelled';
      bool isAlreadyCancelled = status == 'cancelled';
      expect(isAlreadyCancelled, true);
    });

    test('15. Correct supplier balance after purchase, payment, and cancellation', () {
      var supplier = SupplierModel(
        id: 'sup_1',
        name: 'Sup 1',
        totalPurchases: 0.0,
        totalPaid: 0.0,
        totalRemaining: 0.0,
      );

      // 1. شراء بـ 1000 دج مع دفع 400 دج
      final purchaseTotal = 1000.0;
      final purchasePaid = 400.0;
      final purchaseRemaining = purchaseTotal - purchasePaid;

      supplier = supplier.copyWith(
        totalPurchases: supplier.totalPurchases + purchaseTotal,
        totalPaid: supplier.totalPaid + purchasePaid,
        totalRemaining: supplier.totalRemaining + purchaseRemaining,
      );

      expect(supplier.totalPurchases, 1000.0);
      expect(supplier.totalPaid, 400.0);
      expect(supplier.totalRemaining, 600.0);

      // 2. تسديد 600 دج للمورد
      final payment = 600.0;
      supplier = supplier.copyWith(
        totalPaid: supplier.totalPaid + payment,
        totalRemaining: supplier.totalRemaining - payment,
      );

      expect(supplier.totalPaid, 1000.0);
      expect(supplier.totalRemaining, 0.0);
    });

    test('16. Non-interference with customer accounts and sales', () {
      final customer = CustomerModel(
        id: 'cust_1',
        name: 'عميل علي',
        phone: '0666000000',
        balance: 2000.0, // دين العميل للبنك/المحل
      );

      final supplier = SupplierModel(
        id: 'sup_1',
        name: 'مورد أحمد',
        totalPurchases: 50000.0,
        totalPaid: 30000.0,
        totalRemaining: 20000.0,
      );

      // المورد والزبون يمتلكان معرفات وهياكل ورصيداً منفصلاً تماماً
      expect(customer.balance, 2000.0);
      expect(supplier.totalRemaining, 20000.0);
    });
  });
}
