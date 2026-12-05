/// نوع الجدول العربي المستخدم في الطابعة الحرارية (كود بيج 22)
enum ArabicCodePage { cp864, cp1256 }

/// محرك ترميز وإعادة تشكيل النص العربي لطابعات ESC/POS الحرارية (Code Page 22)
class ArabicTextEncoder {
  // ══════════════════════════════════════════════════════════
  //  1. جدول بايتات CP864 المعتمد رسمياً حسب شكل الحرف
  //  [مستقل (0), بداية (1), وسط (2), نهاية (3)]
  // ══════════════════════════════════════════════════════════
  static const Map<int, List<int>> _cp864Positional = {
    0x0621: [0xC1, 0xC1, 0xC1, 0xC1], // ء
    0x0622: [0xC2, 0xC2, 0xA2, 0xA2], // آ
    0x0623: [0xC3, 0xC3, 0xA2, 0xA2], // أ
    0x0624: [0xC4, 0xC4, 0xC4, 0xC4], // ؤ
    0x0625: [0xC5, 0xC5, 0xA2, 0xA2], // إ
    0x0626: [0xC6, 0xC6, 0xC6, 0xC6], // ئ
    0x0627: [0xC7, 0xC7, 0xA2, 0xA2], // ا
    0x0628: [0xC8, 0x90, 0x91, 0xA3], // ب
    0x0629: [0xC0, 0xC0, 0xC0, 0xC0], // ة
    0x062A: [0xCA, 0x92, 0x93, 0xA4], // ت
    0x062B: [0xCB, 0x94, 0x95, 0xA5], // ث
    0x062C: [0xCC, 0x96, 0x97, 0xA6], // ج
    0x062D: [0xCD, 0x98, 0x99, 0xA7], // ح
    0x062E: [0xCE, 0x9A, 0x9B, 0xA8], // خ
    0x062F: [0xCF, 0xCF, 0xA9, 0xA9], // د
    0x0630: [0xD0, 0xD0, 0xAA, 0xAA], // ذ
    0x0631: [0xD1, 0xD1, 0xAB, 0xAB], // ر
    0x0632: [0xD2, 0xD2, 0xAC, 0xAC], // ز
    0x0633: [0xD3, 0x9C, 0x9D, 0xAD], // س
    0x0634: [0xD4, 0x9E, 0x9F, 0xAE], // ش
    0x0635: [0xD5, 0xA0, 0xA1, 0xAF], // ص
    0x0636: [0xD6, 0xDC, 0xDD, 0xB0], // ض
    0x0637: [0xD7, 0xD7, 0xD7, 0xD7], // ط
    0x0638: [0xD8, 0xD8, 0xD8, 0xD8], // ظ
    0x0639: [0xD9, 0xDE, 0xDF, 0xB1], // ع
    0x063A: [0xDA, 0xE0, 0xE1, 0xB2], // غ
    0x0641: [0xE2, 0xB3, 0xB4, 0xB5], // ف
    0x0642: [0xE3, 0xB6, 0xB7, 0xB8], // ق
    0x0643: [0xE4, 0xB9, 0xBA, 0xBB], // ك
    0x0644: [0xE5, 0xBC, 0xBD, 0xBE], // ل
    0x0645: [0xE9, 0xE6, 0xE7, 0xEB], // م
    0x0646: [0xEA, 0xC1, 0xC2, 0xC3], // ن
    0x0647: [0xEB, 0xC4, 0xC5, 0xC6], // ه
    0x0648: [0xEC, 0xEC, 0xC8, 0xC8], // و
    0x0649: [0xED, 0xED, 0xED, 0xED], // ى
    0x064A: [0xEE, 0xD9, 0xDA, 0xDB], // ي
  };

  /// الحروف التي تتصل بما قبلها فقط ولا تتصل بما بعدها (الحروف الرافسة)
  static const Set<int> _nonPostConnecting = {
    0x0621, 0x0622, 0x0623, 0x0624, 0x0625, 0x0627, 0x0629,
    0x062F, 0x0630, 0x0631, 0x0632, 0x0648, 0x0649,
  };

  static bool _isArabicChar(int code) {
    return (code >= 0x0600 && code <= 0x06FF) ||
        (code >= 0xFE70 && code <= 0xFEFC);
  }

  static bool _canConnectNext(int code) {
    if (!_isArabicChar(code)) return false;
    return !_nonPostConnecting.contains(code);
  }

  static bool _canConnectPrev(int code) {
    return _isArabicChar(code) && code != 0x0621; // ء لا يتصل
  }

  // ══════════════════════════════════════════════════════════
  //  2. تحديد البايت المناسب لحالة الحرف العربي
  // ══════════════════════════════════════════════════════════
  static List<int> _encodeRunesCp864(List<int> runes) {
    final len = runes.length;
    final bytes = <int>[];

    for (int i = 0; i < len; i++) {
      final cur = runes[i];

      // معالجة اللام-ألف (Lam-Alef Ligatures)
      if (cur == 0x0644 && i + 1 < len) {
        final next = runes[i + 1];
        if (next == 0x0627 || next == 0x0622 || next == 0x0623 || next == 0x0625) {
          bytes.add(0xBF); // CP864 Lam-Alef
          i++; // تخطي الألف
          continue;
        }
      }

      if (_cp864Positional.containsKey(cur)) {
        final positionalBytes = _cp864Positional[cur]!;
        final prevConnected = (i > 0) &&
            _canConnectPrev(runes[i - 1]) &&
            _canConnectNext(runes[i - 1]);
        final nextConnected = (i + 1 < len) &&
            _canConnectPrev(runes[i + 1]) &&
            _canConnectNext(cur);

        int formIndex = 0; // 0=isolated, 1=initial, 2=medial, 3=final
        if (prevConnected && nextConnected) {
          formIndex = 2; // وسط الكلمة
        } else if (prevConnected && !nextConnected) {
          formIndex = 3; // نهاية الكلمة
        } else if (!prevConnected && nextConnected) {
          formIndex = 1; // بداية الكلمة
        } else {
          formIndex = 0; // منفصل
        }

        bytes.add(positionalBytes[formIndex]);
      } else if (cur >= 32 && cur <= 126) {
        bytes.add(cur);
      } else {
        bytes.add(0x20); // مسافة بديلة للرموز غير المعرفة
      }
    }

    return bytes;
  }

  // ══════════════════════════════════════════════════════════
  //  3. معالجة اتجاه النص وإعادة ترتيب الكلمات للطباعة RTL
  //  مع الحفاظ الكامل على ترتيب الأرقام والكلمات اللاتينية LTR
  // ══════════════════════════════════════════════════════════
  static List<int> encodeArabic(String text, {ArabicCodePage codePage = ArabicCodePage.cp864}) {
    if (text.isEmpty) return [];

    final runes = text.runes.toList();
    final runs = <_BiDiRun>[];

    int i = 0;
    while (i < runes.length) {
      final code = runes[i];
      final isRtl = _isRtlRune(code);

      int start = i;
      while (i < runes.length && _isRtlRune(runes[i]) == isRtl) {
        i++;
      }

      final subRunes = runes.sublist(start, i);
      runs.add(_BiDiRun(subRunes, isRtl));
    }

    final outputBytes = <int>[];

    for (int r = runs.length - 1; r >= 0; r--) {
      final run = runs[r];
      if (run.isRtl) {
        final reversedRunes = run.runes.reversed.toList();
        outputBytes.addAll(_encodeRunesCp864(reversedRunes));
      } else {
        for (final code in run.runes) {
          if (code >= 32 && code <= 126) {
            outputBytes.add(code);
          } else {
            outputBytes.add(0x20);
          }
        }
      }
    }

    return outputBytes;
  }

  static bool _isRtlRune(int code) {
    if ((code >= 0x0600 && code <= 0x06FF) ||
        (code >= 0xFE70 && code <= 0xFEFC) ||
        (code >= 0x0750 && code <= 0x077F)) {
      return true;
    }
    return false;
  }

  /// أوامر ESC/POS المباشرة لتهيئة كود بيج 22 طابعة البلوتوث
  static List<int> getSelectCodePage22Cmd() {
    return [
      0x1B, 0x40,       // ESC @ (Reset printer)
      0x1B, 0x74, 22,   // ESC t 22 (Select Code Page 22 - Arabic)
    ];
  }
}

class _BiDiRun {
  final List<int> runes;
  final bool isRtl;
  _BiDiRun(this.runes, this.isRtl);
}
