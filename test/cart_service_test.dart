import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alqanaa_app/models/models.dart';
import 'package:alqanaa_app/services/cart_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    CartService.cartNotifier.value = [];
  });

  group('CartService Tests', () {
    final sampleProduct = Product(
      id: 'p100',
      brandId: 'b1',
      name: 'شوكولاتة',
      priceCartonNormal: 2400.0,
      priceUnitNormal: 200.0,
      priceCartonSpecial: 2000.0,
      priceUnitSpecial: 180.0,
      purchasePrice: 150.0,
      unitsPerCarton: 12,
    );

    test('addItem adds item and updates cartNotifier', () async {
      final item = CartItem(
        product: sampleProduct,
        quantity: 2,
        isCarton: true,
        isSpecialPrice: false,
      );

      await CartService.addItem(item, save: false);

      expect(CartService.cart.length, 1);
      expect(CartService.cart.first.quantity, 2);
      expect(CartService.cart.first.totalPrice, 4800.0);
    });

    test('addItem increments quantity for duplicate item', () async {
      final item1 = CartItem(
        product: sampleProduct,
        quantity: 1,
        isCarton: true,
        isSpecialPrice: false,
      );
      final item2 = CartItem(
        product: sampleProduct,
        quantity: 3,
        isCarton: true,
        isSpecialPrice: false,
      );

      await CartService.addItem(item1, save: false);
      await CartService.addItem(item2, save: false);

      expect(CartService.cart.length, 1);
      expect(CartService.cart.first.quantity, 4);
    });

    test('updateQuantity modifies item quantity or removes if zero', () async {
      final item = CartItem(
        product: sampleProduct,
        quantity: 5,
        isCarton: true,
        isSpecialPrice: false,
      );

      await CartService.addItem(item, save: false);
      expect(CartService.cart.first.quantity, 5);

      await CartService.updateQuantity(item, 3, save: false);
      expect(CartService.cart.first.quantity, 3);

      await CartService.updateQuantity(item, 0, save: false);
      expect(CartService.cart.isEmpty, true);
    });

    test('removeItem removes matching item', () async {
      final item1 = CartItem(
        product: sampleProduct,
        quantity: 1,
        isCarton: true,
        isSpecialPrice: false,
      );
      final item2 = CartItem(
        product: sampleProduct,
        quantity: 2,
        isCarton: false,
        isSpecialPrice: false,
      );

      await CartService.addItem(item1, save: false);
      await CartService.addItem(item2, save: false);
      expect(CartService.cart.length, 2);

      await CartService.removeItem(item1, save: false);
      expect(CartService.cart.length, 1);
      expect(CartService.cart.first.isCarton, false);
    });

    test('clearCart empties cart', () async {
      final item = CartItem(
        product: sampleProduct,
        quantity: 2,
        isCarton: true,
        isSpecialPrice: false,
      );

      await CartService.addItem(item, save: false);
      expect(CartService.cart.isNotEmpty, true);

      await CartService.clearCart();
      expect(CartService.cart.isEmpty, true);
    });
  });
}
