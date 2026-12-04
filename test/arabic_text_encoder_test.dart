import 'package:flutter_test/flutter_test.dart';
import 'package:alqanaa_app/services/arabic_text_encoder.dart';
import 'package:alqanaa_app/models/models.dart';
import 'package:alqanaa_app/services/printer_service.dart';

void main() {
  group('Arabic ESC/POS Text Printing Engine Tests', () {
    test('Arabic shaping reshapes letters correctly without character loss', () {
      final input = 'مستودع القناعة';
      final reshaped = ArabicTextEncoder.reshape(input);

      expect(reshaped.isNotEmpty, true);
      expect(reshaped.length, input.length);
      // التأكد من عدم تحويل العربية إلى حروف لاتينية
      expect(RegExp(r'[a-zA-Z]').hasMatch(reshaped), false);
    });

    test('BiDi reordering preserves numbers and LTR text sequences', () {
      final input1 = 'إجمالي الفاتورة: 17283.00 دج';
      final reordered1 = ArabicTextEncoder.reorderBiDi(input1);

      expect(reordered1.contains('17283.00'), true);

      final input2 = 'منتج عربي 123 - Produit 456';
      final reordered2 = ArabicTextEncoder.reorderBiDi(input2);

      expect(reordered2.contains('123'), true);
      expect(reordered2.contains('Produit 456'), true);
    });

    test('Required test strings encode into valid Code Page 22 bytes', () {
      final testStrings = [
        'مستودع القناعة',
        'اختبار الطباعة العربية',
        'إجمالي الفاتورة: 17283.00 دج',
        'شكراً لثقتكم بنا',
        'منتج عربي 123 - Produit 456',
      ];

      for (final str in testStrings) {
        final bytes = ArabicTextEncoder.encodeArabic(str);
        expect(bytes.isNotEmpty, true);
        // التأكد من أن جميع البايتات قيم صحيحة بين 0 و 255
        for (final b in bytes) {
          expect(b >= 0 && b <= 255, true);
        }
      }
    });

    test('Code Page 22 activation command returns correct ESC/POS bytes', () {
      final cmd = ArabicTextEncoder.getSelectCodePage22Cmd();
      expect(cmd, [0x1B, 0x40, 0x1B, 0x74, 22]);
    });

    test('ESC/POS Arabic text receipt generates compact byte payload without calling Raster', () {
      final now = DateTime.now();
      final sampleOrder = Order(
        id: '12345678',
        customerName: 'أحمد علي',
        customerPhone: '0666629473',
        items: [
          {
            'productId': 'p1',
            'productName': 'HALWA TWAM 200PC',
            'arabicName': 'حلوى توام 200 قطعة',
            'quantity': 1.0,
            'price': 3000.0,
            'unitPrice': 3000.0,
            'isCarton': true,
            'unitsPerCarton': 24,
            'typeLabel': 'كرتون',
          }
        ],
        total: 3000.0,
        isSpecialPrice: false,
        date: '25/02/2025 - 14:30',
        userId: 'admin1',
        paidAmount: 3000.0,
        remainingBalance: 0.0,
        createdAt: now,
      );

      final bytes = PrinterService.buildArabicEscPosReceiptForTest(
        order: sampleOrder,
        customerName: 'أحمد علي',
        customerPhone: '0666629473',
        total: 3000.0,
        paid: 3000.0,
        prevDebt: 0.0,
      );

      expect(bytes.isNotEmpty, true);
      // التأكد من اختيار كود بيج 22
      expect(bytes.contains(22), true);
      // التأكد من حجم البايتات الخفيف جداً مقارنة بالصور (أقل من 3 كيلوبايت)
      expect(bytes.length < 3000, true);
    });
  });
}
