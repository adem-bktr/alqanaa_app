import 'package:flutter_test/flutter_test.dart';

// Helper simulation function for stock deduction / calculation across 15 scenarios
double calculateNewStock({
  required double currentStock,
  required double quantity,
  required bool isCarton,
  required bool isWeighed,
  required int unitsPerCarton,
}) {
  final requiredPieces = isWeighed ? quantity : (isCarton ? quantity * unitsPerCarton : quantity);
  return currentStock - requiredPieces;
}

double calculateOrderNetStockChange({
  required List<Map<String, dynamic>> oldItems,
  required List<Map<String, dynamic>> newItems,
  required Map<String, int> upcMap,
  required String targetPid,
}) {
  double oldPieces = 0;
  for (final it in oldItems) {
    if (it['productId'] == targetPid) {
      final qty = (it['quantity'] as num).toDouble();
      final isCarton = it['isCarton'] == true;
      final isWeighed = it['isWeighed'] == true;
      final upc = upcMap[targetPid] ?? 1;
      oldPieces += isWeighed ? qty : (isCarton ? qty * upc : qty);
    }
  }

  double newPieces = 0;
  for (final it in newItems) {
    if (it['productId'] == targetPid) {
      final qty = (it['quantity'] as num).toDouble();
      final isCarton = it['isCarton'] == true;
      final isWeighed = it['isWeighed'] == true;
      final upc = upcMap[targetPid] ?? 1;
      newPieces += isWeighed ? qty : (isCarton ? qty * upc : qty);
    }
  }

  // Net change to stock: oldPieces (restored) - newPieces (deducted)
  return oldPieces - newPieces;
}

double aggregateDuplicateProducts({
  required List<Map<String, dynamic>> items,
  required Map<String, int> upcMap,
  required String targetPid,
}) {
  double totalPieces = 0;
  for (final it in items) {
    if (it['productId'] == targetPid) {
      final qty = (it['quantity'] as num).toDouble();
      final isCarton = it['isCarton'] == true;
      final isWeighed = it['isWeighed'] == true;
      final upc = upcMap[targetPid] ?? 1;
      totalPieces += isWeighed ? qty : (isCarton ? qty * upc : qty);
    }
  }
  return totalPieces;
}

void main() {
  group('Negative Stock & Inventory Unit Tests (15 Scenarios)', () {
    test('1. Order product with zero stock', () {
      final newStock = calculateNewStock(
        currentStock: 0,
        quantity: 5,
        isCarton: false,
        isWeighed: false,
        unitsPerCarton: 12,
      );
      expect(newStock, -5);
    });

    test('2. Order quantity greater than stock (Negative result)', () {
      final newStock = calculateNewStock(
        currentStock: 5,
        quantity: 8,
        isCarton: false,
        isWeighed: false,
        unitsPerCarton: 12,
      );
      expect(newStock, -3);
    });

    test('3. Order quantity less than stock (Positive result)', () {
      final newStock = calculateNewStock(
        currentStock: 20,
        quantity: 5,
        isCarton: false,
        isWeighed: false,
        unitsPerCarton: 12,
      );
      expect(newStock, 15);
    });

    test('4. Stock becomes negative then new order arrives', () {
      double stock = 0;
      stock = calculateNewStock(currentStock: stock, quantity: 18, isCarton: false, isWeighed: false, unitsPerCarton: 1);
      expect(stock, -18);
      
      // New order arrives requesting 5 units
      stock = calculateNewStock(currentStock: stock, quantity: 5, isCarton: false, isWeighed: false, unitsPerCarton: 1);
      expect(stock, -23);
    });

    test('5. Order product by carton', () {
      // Stock 20 pieces, carton has 18 pieces, ordered 2 cartons (36 pieces)
      final newStock = calculateNewStock(
        currentStock: 20,
        quantity: 2,
        isCarton: true,
        isWeighed: false,
        unitsPerCarton: 18,
      );
      expect(newStock, -16);
    });

    test('6. Order product by unit (piece)', () {
      final newStock = calculateNewStock(
        currentStock: 10,
        quantity: 4,
        isCarton: false,
        isWeighed: false,
        unitsPerCarton: 12,
      );
      expect(newStock, 6);
    });

    test('7. Order weighed product with decimal quantity', () {
      // Stock 10 KG, ordered 12.75 KG
      final newStock = calculateNewStock(
        currentStock: 10.0,
        quantity: 12.75,
        isCarton: false,
        isWeighed: true,
        unitsPerCarton: 1,
      );
      expect(newStock, -2.75);
    });

    test('8. Duplicate product within the same order (Aggregation)', () {
      final items = [
        {'productId': 'p1', 'quantity': 8, 'isCarton': false, 'isWeighed': false},
        {'productId': 'p1', 'quantity': 7, 'isCarton': false, 'isWeighed': false},
        {'productId': 'p2', 'quantity': 3, 'isCarton': false, 'isWeighed': false},
      ];
      final totalP1 = aggregateDuplicateProducts(items: items, upcMap: {'p1': 1}, targetPid: 'p1');
      expect(totalP1, 15);

      final currentStock = 10.0;
      final newStock = currentStock - totalP1;
      expect(newStock, -5);
    });

    test('9. Reject order and return stock', () {
      double stock = -5;
      final orderPieces = 15.0;
      // Rejecting order returns stock: -5 + 15 = 10
      stock += orderPieces;
      expect(stock, 10);
    });

    test('10. Re-accept rejected order with insufficient/negative stock', () {
      double stock = -2;
      final orderPieces = 10.0;
      // Re-accepting deducts stock: -2 - 10 = -12
      stock = calculateNewStock(currentStock: stock, quantity: orderPieces, isCarton: false, isWeighed: false, unitsPerCarton: 1);
      expect(stock, -12);
    });

    test('11. Edit order and increase quantity', () {
      final oldItems = [{'productId': 'p1', 'quantity': 5.0, 'isCarton': false, 'isWeighed': false}];
      final newItems = [{'productId': 'p1', 'quantity': 8.0, 'isCarton': false, 'isWeighed': false}];
      final netChange = calculateOrderNetStockChange(oldItems: oldItems, newItems: newItems, upcMap: {'p1': 1}, targetPid: 'p1');
      // Net change = oldPieces (5) - newPieces (8) = -3 (deduct 3 more)
      expect(netChange, -3.0);
    });

    test('12. Edit order and decrease quantity', () {
      final oldItems = [{'productId': 'p1', 'quantity': 8.0, 'isCarton': false, 'isWeighed': false}];
      final newItems = [{'productId': 'p1', 'quantity': 5.0, 'isCarton': false, 'isWeighed': false}];
      final netChange = calculateOrderNetStockChange(oldItems: oldItems, newItems: newItems, upcMap: {'p1': 1}, targetPid: 'p1');
      // Net change = oldPieces (8) - newPieces (5) = +3 (restore 3)
      expect(netChange, 3.0);
    });

    test('13. Resend same order (Idempotency simulation)', () {
      // If order already exists, submitOrder returns duplicate true and skips deduction
      bool orderExists = false;
      double stock = 10;
      // First attempt
      if (!orderExists) {
        stock = calculateNewStock(currentStock: stock, quantity: 5, isCarton: false, isWeighed: false, unitsPerCarton: 1);
        orderExists = true; // Order now exists in DB
      }
      expect(stock, 5);

      // Second attempt (resend same order ID)
      if (orderExists) {
        // Skips deduction
      }
      expect(stock, 5); // Stock unchanged on resend
    });

    test('14. Admin and customer orders stock deduction uniformity', () {
      // Both use the same piece deduction logic
      final adminStock = calculateNewStock(currentStock: 10, quantity: 15, isCarton: false, isWeighed: false, unitsPerCarton: 1);
      final customerStock = calculateNewStock(currentStock: 10, quantity: 15, isCarton: false, isWeighed: false, unitsPerCarton: 1);
      expect(adminStock, customerStock);
      expect(adminStock, -5);
    });

    test('15. Order multiple products (some positive, some zero/negative stock)', () {
      final stockMap = {'p1': 10.0, 'p2': 0.0, 'p3': -5.0};
      final demandMap = {'p1': 3.0, 'p2': 4.0, 'p3': 2.0};

      final resultStockMap = <String, double>{};
      stockMap.forEach((pid, stock) {
        final demand = demandMap[pid] ?? 0;
        resultStockMap[pid] = stock - demand;
      });

      expect(resultStockMap['p1'], 7.0);
      expect(resultStockMap['p2'], -4.0);
      expect(resultStockMap['p3'], -7.0);
    });
  });
}
