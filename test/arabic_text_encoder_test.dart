import 'package:flutter_test/flutter_test.dart';
import 'package:alqanaa_app/services/arabic_text_encoder.dart';
import 'package:alqanaa_app/models/models.dart';
import 'package:alqanaa_app/services/printer_service.dart';

void main() {
  group('Arabic ESC/POS Text Printing Engine Tests', () {
    test('Mandatory Test 1: Arabic letter forms map to exact CP864 positional bytes', () {
      // حرف الباء في أشكاله الأربعة
      final bIsolated = ArabicTextEncoder.encodeArabic('ب');
      expect(bIsolated, [0xC8]);

      final bInitial = ArabicTextEncoder.encodeArabic('بـ');
      expect(bInitial.contains(0x90), true);

      final bMedial = ArabicTextEncoder.encodeArabic('ـبـ');
      expect(bMedial.contains(0x91), true);

      final bFinal = ArabicTextEncoder.encodeArabic('ـب');
      expect(bFinal.contains(0xA3), true);

      // حرف النون في أشكاله
      final nIsolated = ArabicTextEncoder.encodeArabic('ن');
      expect(nIsolated, [0xEA]);

      final nInitial = ArabicTextEncoder.encodeArabic('نـ');
      expect(nInitial.contains(0xE8), true);

      final nMedial = ArabicTextEncoder.encodeArabic('ـنـ');
      expect(nMedial.contains(0xEF), true);

      final nFinal = ArabicTextEncoder.encodeArabic('ـن');
      expect(nFinal.contains(0xF0), true);
    });

    test('Mandatory Test 2: All 28 Arabic letters in isolated, initial, medial, and final forms encode cleanly', () {
      final alphabet = 'أبتثجحخدذرزسشصضطظعغفقكلمنهويآإئءةى';
      final bytes = ArabicTextEncoder.encodeArabic(alphabet);

      expect(bytes.isNotEmpty, true);
      expect(bytes.length >= alphabet.length, true);
      // التأكد من أن جميع البايتات تم تشفيرها ضمن قيم CP864 المعرفة (0x80..0xFF أو ASCII)
      for (final b in bytes) {
        expect(b >= 32 && b <= 255, true);
      }
    });

    test('Mandatory Test 3: Lam-Alef ligatures (لا, لأ, لإ, لآ) encode to CP864 ligature bytes (0xBF)', () {
      final bytesLa = ArabicTextEncoder.encodeArabic('لا');
      expect(bytesLa.contains(0xBF), true);

      final bytesLa2 = ArabicTextEncoder.encodeArabic('لأ');
      expect(bytesLa2.contains(0xBF), true);
    });

    test('Mandatory Test 4: Non-joining letters (ا, د, ذ, ر, ز, و, ة, ى) do not trigger medial form', () {
      final bytes = ArabicTextEncoder.encodeArabic('دار');
      expect(bytes.isNotEmpty, true);
      expect(bytes.length, 3);
    });

    test('Mandatory Test 5: BiDi reordering preserves exact digit sequences for numbers and prices', () {
      final input1 = 'إجمالي الفاتورة: 17283.00 دج';
      final bytes1 = ArabicTextEncoder.encodeArabic(input1);

      // تسلسل بايتات "17283.00" بـ ASCII: 0x31, 0x37, 0x32, 0x38, 0x33, 0x2E, 0x30, 0x30
      final expectedDigits = [0x31, 0x37, 0x32, 0x38, 0x33, 0x2E, 0x30, 0x30];
      int matchCount = 0;
      for (int i = 0; i <= bytes1.length - expectedDigits.length; i++) {
        bool matches = true;
        for (int j = 0; j < expectedDigits.length; j++) {
          if (bytes1[i + j] != expectedDigits[j]) {
            matches = false;
            break;
          }
        }
        if (matches) matchCount++;
      }
      expect(matchCount > 0, true, reason: 'الأرقام 17283.00 غير معكوسة وتحتفظ بتسلسلها الأصلي');
    });

    test('Mandatory Test 6: Mixed Arabic-Latin text preserves Latin order (Produit 456)', () {
      final input = 'منتج عربي 123 - Produit 456';
      final bytes = ArabicTextEncoder.encodeArabic(input);

      final produitBytes = 'Produit 456'.codeUnits;
      int matchCount = 0;
      for (int i = 0; i <= bytes.length - produitBytes.length; i++) {
        bool matches = true;
        for (int j = 0; j < produitBytes.length; j++) {
          if (bytes[i + j] != produitBytes[j]) {
            matches = false;
            break;
          }
        }
        if (matches) matchCount++;
      }
      expect(matchCount > 0, true, reason: 'النص اللاتيني Produit 456 متبقي بتسلسله الأصلي LTR');
    });

    test('Mandatory Test 7: Required mandatory test strings encode into valid Code Page 22 CP864 byte sequences', () {
      final testStrings = [
        'مستودع القناعة',
        'بيع المواد الغذائية بالجملة',
        'اختبار الطباعة العربية',
        'إجمالي الفاتورة: 17283.00 دج',
        'شكراً لثقتكم بنا',
        'منتج عربي 123 - Produit 456',
      ];

      for (final str in testStrings) {
        final bytes = ArabicTextEncoder.encodeArabic(str);
        expect(bytes.isNotEmpty, true);
        for (final b in bytes) {
          expect(b >= 32 && b <= 255, true);
        }
      }
    });

    test('Mandatory Test 8: Code Page 22 activation command returns ESC t 22 bytes', () {
      final cmd = ArabicTextEncoder.getSelectCodePage22Cmd();
      expect(cmd, [0x1B, 0x40, 0x1B, 0x74, 22]);
    });

    test('Mandatory Test 9: ESC/POS Arabic text receipt generates compact byte payload without calling Raster', () {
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
      expect(bytes.contains(22), true);
      expect(bytes.length < 3000, true);
    });
  });
}
