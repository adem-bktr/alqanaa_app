import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alqanaa_app/models/models.dart';
import 'package:alqanaa_app/screens/cart_screen.dart';

void main() {
  testWidgets('CartScreen displays empty state when cart is empty',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: CartScreen(
          cart: [],
          isAdmin: false,
        ),
      ),
    );

    expect(find.text('السلة فارغة'), findsOneWidget);
    expect(find.text('أضف منتجات للبدء'), findsOneWidget);
  });

  testWidgets('CartScreen displays items when cart is not empty',
      (WidgetTester tester) async {
    final product = Product(
      id: 'p1',
      brandId: 'b1',
      name: 'حليب 1 لتر',
      priceCartonNormal: 1200.0,
      priceCartonSpecial: 1000.0,
      priceUnitNormal: 100.0,
      priceUnitSpecial: 90.0,
      purchasePrice: 80.0,
      unitsPerCarton: 12,
    );

    final cartItem = CartItem(
      product: product,
      quantity: 2,
      isCarton: true,
      isSpecialPrice: false,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: CartScreen(
          cart: [cartItem],
          isAdmin: false,
        ),
      ),
    );

    expect(find.text('حليب 1 لتر'), findsOneWidget);
    expect(find.text('1 صنف'), findsWidgets);
  });
}
