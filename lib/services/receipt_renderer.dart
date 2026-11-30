import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../models/models.dart';

/// نتيجة رسم الوصل كصورة PNG (للطباعة على الحاسوب عبر PDF)
class RenderedReceipt {
  final Uint8List png;
  final int width;
  final int height;
  const RenderedReceipt(this.png, this.width, this.height);
}

/// ترجمة وتطابق أسماء المنتجات للغة العربية للمعاينة والطباعة فقط
String toArabicProductName(String rawName) {
  final s = rawName.trim();
  if (s.isEmpty) return '';

  final String upper = s.toUpperCase();

  // 1. قاموس تطابق كامل وعصري للمنتجات الشائعة
  final Map<String, String> exactMap = {
    'HALWA TWAM 200PC': 'حلوى توام 200 قطعة',
    'HALWA TWAM 200 PCS': 'حلوى توام 200 قطعة',
    'HALWA TWAM 200 PC': 'حلوى توام 200 قطعة',
    'NAPOLI 220G': 'نابولي 220 غ',
    'NAPOLI 220 G': 'نابولي 220 غ',
    'MILKA 17PC': 'ميلكا 17 قطعة',
    'MILKA 17 PCS': 'ميلكا 17 قطعة',
    'MILKA 17 PC': 'ميلكا 17 قطعة',
    'MOMENT TABLETTE OREO': 'مومون أوريو',
    'MOMENT OREO': 'مومون أوريو',
    'MAXON WAFER 24PC': 'ماكسون وافر 24 قطعة',
    'MAXON WAFER 24 PCS': 'ماكسون وافر 24 قطعة',
    'MAXON WAFER 24 PC': 'ماكسون وافر 24 قطعة',
  };

  if (exactMap.containsKey(upper)) {
    return exactMap[upper]!;
  }

  // 2. قاموس الكلمات والعلامات التجارية
  final Map<String, String> wordMap = {
    'HALWA': 'حلوى',
    'TWAM': 'توام',
    'NAPOLI': 'نابولي',
    'MILKA': 'ميلكا',
    'MOMENT': 'مومون',
    'OREO': 'أوريو',
    'MAXON': 'ماكسون',
    'WAFER': 'وافر',
    'GAFRETTES': 'قوفريط',
    'GAFRETTE': 'قوفريط',
    'BISCUIT': 'بسكويت',
    'BISCUITS': 'بسكويت',
    'CHOCOLAT': 'شوكولاتة',
    'CHOCO': 'شوكو',
    'BONBON': 'حلوى',
    'BONBONS': 'حلوى',
    'JUS': 'عصير',
    'LAIT': 'حليب',
    'HUILE': 'زيت',
    'SUCRE': 'سكر',
    'CAFE': 'قهوة',
    'THE': 'شاي',
    'EAU': 'ماء',
    'BOISSON': 'مشروب',
    'SODA': 'صودا',
    'CHIPS': 'شيبس',
    'FROMAGE': 'جبن',
    'BEURRE': 'زبدة',
    'FARINE': 'فرينة',
    'SEMOULE': 'سميد',
    'PATES': 'عجائن',
    'RIZ': 'أرز',
    'TOMATE': 'طماطم',
    'SAUCE': 'صلصة',
    'MAYO': 'مايونيز',
    'MAYONNAISE': 'مايونيز',
    'KETCHUP': 'كاتشب',
    'SAVON': 'صابون',
    'LESSIVE': 'غسول',
    'SHAMPOOING': 'شامبو',
    'BOITE': 'علبة',
    'SACHET': 'كيس',
    'BOUTEILLE': 'قارورة',
    'PAQUET': 'باكي',
    'GROS': 'كبير',
    'PETIT': 'صغير',
  };

  // استبدال وحدات القياس (مثل 200PC -> 200 قطعة، 220G -> 220 غ)
  String text = s
      .replaceAllMapped(RegExp(r'(\d+)\s*(?:PC|PCS)\b', caseSensitive: false), (m) => '${m[1]} قطعة')
      .replaceAllMapped(RegExp(r'(\d+)\s*(?:G|GR)\b', caseSensitive: false), (m) => '${m[1]} غ')
      .replaceAllMapped(RegExp(r'(\d+)\s*KG\b', caseSensitive: false), (m) => '${m[1]} كغ')
      .replaceAllMapped(RegExp(r'(\d+)\s*L\b', caseSensitive: false), (m) => '${m[1]} ل')
      .replaceAllMapped(RegExp(r'(\d+)\s*ML\b', caseSensitive: false), (m) => '${m[1]} مل')
      .replaceAllMapped(RegExp(r'(\d+)\s*CL\b', caseSensitive: false), (m) => '${m[1]} سل');

  final tokens = text.split(RegExp(r'\s+'));
  bool hasTransformed = false;
  final resultTokens = <String>[];

  for (int i = 0; i < tokens.length; i++) {
    final token = tokens[i];
    final tokenUpper = token.toUpperCase();

    // التجاهل الذكي لكلمة TABLETTE إذا كانت بين MOMENT و OREO
    if (tokenUpper == 'TABLETTE' && i > 0 && tokens[i - 1].toUpperCase() == 'MOMENT') {
      continue;
    }

    if (wordMap.containsKey(tokenUpper)) {
      resultTokens.add(wordMap[tokenUpper]!);
      hasTransformed = true;
    } else {
      resultTokens.add(token);
    }
  }

  final result = resultTokens.join(' ').trim();
  if (result.isNotEmpty && (hasTransformed || result != s)) {
    return result;
  }
  return s;
}

/// يرسم الوصل **بنفس تصميم نافذة المعاينة** (ReceiptPreviewDialog) كصورة،
/// فتُطبع الأسماء العربية كما هي بدل تحويلها لحروف لاتينية، ويتطابق الشكل المطبوع مع المعاينة.
class ReceiptRenderer {
  /// أداة لعزل الأرقام والنصوص LTR داخل الفقرة العربية لتفادي اختلاط الاتجاهات (BiDi Isolate)
  static String _bidiLtr(Object? val) {
    final str = val?.toString() ?? '';
    if (str.isEmpty) return '';
    return '\u2066$str\u2069';
  }

  static String _money(num value) {
    final isNeg = value < 0;
    final fixed = value.abs().toStringAsFixed(2);
    final parts = fixed.split('.');
    final intDigits = parts[0];
    final decPart = parts[1];

    final buf = StringBuffer();
    for (int i = 0; i < intDigits.length; i++) {
      if (i > 0 && (intDigits.length - i) % 3 == 0) {
        buf.write(' ');
      }
      buf.write(intDigits[i]);
    }
    buf.write('.$decPart');
    final numStr = (isNeg ? '-' : '') + buf.toString();
    return _bidiLtr(numStr);
  }

  static String _fmtQty(num qty, {bool isWeighed = false, bool isArabic = false}) {
    final d = qty.toDouble();
    String s;
    if (d == d.roundToDouble()) {
      s = d.toInt().toString();
    } else {
      s = d.toStringAsFixed(3).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
    }
    if (isWeighed) {
      return isArabic ? '${_bidiLtr(s)} كغ' : '$s KG';
    }
    return _bidiLtr(s);
  }

  // ══════════════════════════════════════════════════════
  //  الرسم
  // ══════════════════════════════════════════════════════
  static Future<ui.Image> _render({
    required Order order,
    required String customerName,
    required String customerPhone,
    required double total,
    required double paid,
    required double prevDebt,
    required int widthPx,
    String language = 'ar',
  }) async {
    final isArabic = language == 'ar';
    final s = widthPx / 384; // مقياس العرض (384 نقطة = ورق 58mm)
    final k = s * 1.5; // مقياس الخط
    final pad = 8.0 * s;
    final contentW = widthPx - 2 * pad;
    double y = pad;
    final ops = <void Function(Canvas)>[];

    TextPainter makePainter(
        String text,
        double size, {
          bool bold = true,
          bool italic = false,
          TextAlign align = TextAlign.left,
          double? maxW,
          bool fixedWidth = true,
        }) {
      final p = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            color: Colors.black,
            fontSize: size * k,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
            fontStyle: italic ? FontStyle.italic : FontStyle.normal,
            height: 1.2,
          ),
        ),
        textDirection: isArabic ? TextDirection.rtl : TextDirection.ltr,
        textAlign: align,
      );
      final w = maxW ?? contentW;
      p.layout(minWidth: fixedWidth ? w : 0, maxWidth: w);
      return p;
    }

    void addText(String text, double size,
        {bool bold = true,
          bool italic = false,
          TextAlign align = TextAlign.left,
          double gap = 2}) {
      final p = makePainter(text, size,
          bold: bold, italic: italic, align: align);
      final y0 = y;
      ops.add((c) => p.paint(c, Offset(pad, y0)));
      y += p.height + gap * s;
    }

    void addRow(String left, String right, double lSize, double rSize,
        {bool lBold = false, bool rBold = true}) {
      final lp = makePainter(left, lSize,
          bold: lBold, fixedWidth: false, maxW: contentW * 0.58);
      final rp = makePainter(right, rSize,
          bold: rBold, fixedWidth: false, maxW: contentW * 0.40);
      final y0 = y;
      ops.add((c) {
        if (isArabic) {
          final labelX = widthPx - pad - lp.width;
          lp.paint(c, Offset(labelX, y0));
          final amountX = math.min(pad, labelX - 4 * s - rp.width);
          rp.paint(c, Offset(amountX, y0));
        } else {
          lp.paint(c, Offset(pad, y0));
          final rightX = math.max(pad + lp.width + 4 * s, widthPx - pad - rp.width);
          rp.paint(c, Offset(rightX, y0));
        }
      });
      y += math.max(lp.height, rp.height) + 3 * s;
    }

    void addDashed() {
      y += 4 * s;
      final y0 = y;
      ops.add((c) {
        final paint = Paint()
          ..color = Colors.black
          ..strokeWidth = 1.5 * s;
        double x = pad;
        while (x < widthPx - pad) {
          c.drawLine(Offset(x, y0),
              Offset(math.min(x + 6 * s, widthPx - pad), y0), paint);
          x += 10 * s;
        }
      });
      y += 6 * s;
    }

    final dateStr = DateFormat('dd/MM/yyyy - HH:mm', 'en_US').format(DateTime.now());
    final shortId = order.id.length > 6
        ? order.id.substring(order.id.length - 6)
        : order.id;
    final remaining = total - paid;

    // ── الترويسة والمعلومات ──
    if (isArabic) {
      addText('مستودع القناعة', 16, align: TextAlign.center);
      addText('بيع المواد الغذائية بالجملة', 10.5, align: TextAlign.center);
      addDashed();

      addText('التاريخ    : ${_bidiLtr(dateStr)}', 11, bold: false);
      addText('رقم الطلب : ${_bidiLtr('#$shortId')}', 11, bold: false);
      addText('اسم الزبون : ${customerName.trim().isEmpty ? "-" : customerName.trim()}', 12);
      if (customerPhone.trim().isNotEmpty) {
        addText('الهاتف    : ${_bidiLtr(customerPhone.trim())}', 11, bold: false);
      }
      addDashed();
    } else {
      addText('AL QANAA GROSSISTE', 15, align: TextAlign.center);
      addText('Vente de produits alimentaires', 10, align: TextAlign.center);
      addDashed();

      addText('Date   : $dateStr', 11, bold: false);
      addText('Order  : #$shortId', 11, bold: false);
      addText('Client : ${customerName.trim().isEmpty ? "-" : customerName.trim()}', 12);
      if (customerPhone.trim().isNotEmpty) {
        addText('Tel    : ${customerPhone.trim()}', 11, bold: false);
      }
      addDashed();
    }

    // ── المنتجات (مجمّعة حسب الاسم والنوع والسعر وسعر الحبة) ──
    final Map<String, Map<String, dynamic>> grouped = {};
    for (final it in order.items) {
      final rawName = it['productName']?.toString() ?? (isArabic ? 'منتج' : 'Produit');
      final customArabic = it['arabicName']?.toString().trim() ?? '';
      final isCarton = it['isCarton'] == true;
      final isWeighed = it['isWeighed'] == true;
      final price = (it['price'] as num? ?? 0).toDouble();
      final unitsPerCarton = (it['unitsPerCarton'] as num? ?? 1).toInt();
      final qty = (it['quantity'] as num? ?? 0).toDouble();
      final flavor = it['flavor']?.toString() ?? '';

      String displayName;
      if (isArabic) {
        if (customArabic.isNotEmpty) {
          displayName = customArabic;
        } else {
          displayName = toArabicProductName(rawName);
        }
      } else {
        displayName = rawName;
      }

      final key = '$displayName-$isCarton-$isWeighed-$price-$unitsPerCarton';

      if (grouped.containsKey(key)) {
        grouped[key]!['quantity'] = (grouped[key]!['quantity'] as double) + qty;
        grouped[key]!['total'] =
            (grouped[key]!['total'] as double) + (qty * price);
        if (flavor.isNotEmpty) {
          (grouped[key]!['flavors'] as List<String>)
              .add('$flavor (${_fmtQty(qty, isWeighed: isWeighed, isArabic: isArabic)})');
        }
      } else {
        grouped[key] = {
          'rawName': rawName,
          'productName': displayName,
          'quantity': qty,
          'total': qty * price,
          'price': price,
          'unitsPerCarton': unitsPerCarton,
          'isCarton': isCarton,
          'isWeighed': isWeighed,
          'flavors': flavor.isNotEmpty
              ? <String>['$flavor (${_fmtQty(qty, isWeighed: isWeighed, isArabic: isArabic)})']
              : <String>[],
        };
      }
    }

    int idx = 1;
    for (final data in grouped.values) {
      final displayName = data['productName'] as String;
      final qty = data['quantity'] as double;
      final totalItem = data['total'] as double;
      final price = data['price'] as double;
      final unitsPerCarton = data['unitsPerCarton'] as int;
      final isCarton = data['isCarton'] == true;
      final isWeighed = data['isWeighed'] == true;
      final flavorsList = data['flavors'] as List<String>;

      final typeLabel = isWeighed
          ? (isArabic ? 'كغ' : 'KG')
          : (isCarton ? (isArabic ? 'كرتون' : 'Crt') : (isArabic ? 'حبة' : 'Unt'));

      if (isArabic) {
        addText('${_bidiLtr('$idx.')} $displayName ($typeLabel)', 11.5, gap: 1);
        addRow('الكمية: ${_fmtQty(qty, isWeighed: isWeighed, isArabic: true)}', '${_money(totalItem)} دج',
            10.5, 11.5, lBold: false, rBold: true);

        if (isCarton && unitsPerCarton > 1) {
          final piecePrice = price / unitsPerCarton;
          addText('   سعر الكرتون: ${_money(price)} دج  •  سعر الحبة: ${_money(piecePrice)} دج (${_bidiLtr(unitsPerCarton)} حبة)', 9.5,
              bold: false, italic: true);
        }

        if (flavorsList.isNotEmpty) {
          addText('   النكهات: ${flavorsList.join(", ")}', 9.5,
              bold: false, italic: true);
        }
      } else {
        addText('$idx. $displayName ($typeLabel)', 11.5, gap: 1);
        addRow('   Qte: ${_fmtQty(qty, isWeighed: isWeighed)}', '${_money(totalItem)} DA',
            10.5, 11.5, lBold: false, rBold: true);

        if (isCarton && unitsPerCarton > 1) {
          final piecePrice = price / unitsPerCarton;
          addText('   Prix Crt: ${_money(price)} DA  •  Prix Pce: ${_money(piecePrice)} DA ($unitsPerCarton pcs)', 9.5,
              bold: false, italic: true);
        }

        if (flavorsList.isNotEmpty) {
          addText('   Aromes: ${flavorsList.join(", ")}', 9.5,
              bold: false, italic: true);
        }
      }
      y += 3 * s;
      idx++;
    }
    addDashed();

    // ── الحسابات ──
    final totalBoxTop = y;
    y += 4 * s;

    if (isArabic) {
      addRow('إجمالي الفاتورة :', '${_money(total)} دج', 12, 12, lBold: true, rBold: true);
      y += 3 * s;
      addRow('المبلغ المدفوع :', '${_money(paid)} دج', 12, 12, lBold: true, rBold: true);
      if (remaining > 0) {
        y += 2 * s;
        addRow('المتبقي من الفاتورة :', '${_money(remaining)} دج', 13, 13.5,
            lBold: true, rBold: true);
      } else if (remaining < 0) {
        y += 2 * s;
        addRow(prevDebt > 0 ? 'مخصوم من الرصيد :' : 'المسترجع (الباقي) :', '${_money(-remaining)} دج', 13, 13.5,
            lBold: true, rBold: true);
      }
    } else {
      addRow('TOTAL A PAYER :', '${_money(total)} DA', 12, 12, lBold: true, rBold: true);
      y += 3 * s;
      addRow('Montant Verse :', '${_money(paid)} DA', 12, 12, lBold: true, rBold: true);
      if (remaining > 0) {
        y += 2 * s;
        addRow('Reste Facture :', '${_money(remaining)} DA', 13, 13.5,
            lBold: true, rBold: true);
      } else if (remaining < 0) {
        y += 2 * s;
        addRow(prevDebt > 0 ? 'Déduit du solde :' : 'Rendu (Monnaie) :', '${_money(-remaining)} DA', 13, 13.5,
            lBold: true, rBold: true);
      }
    }
    y += 4 * s;
    final totalBoxBottom = y;
    ops.add((c) {
      c.drawRRect(
        RRect.fromLTRBR(2 * s, totalBoxTop, widthPx - 2 * s, totalBoxBottom, Radius.circular(4 * s)),
        Paint()
          ..color = Colors.black
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0 * s,
      );
    });

    final newSolde = prevDebt + remaining;
    if (prevDebt > 0 || newSolde > 0 || newSolde < 0) {
      y += 8 * s;
      final boxTop = y;
      y += 4 * s;
      addText(isArabic ? '=== حساب الزبون ===' : '=== COMPTE CLIENT ===', 10.5, align: TextAlign.center, bold: true);
      y += 2 * s;
      addRow(isArabic ? 'الرصيد السابق :' : 'Ancien Solde :', isArabic ? '${_money(prevDebt)} دج' : '${_money(prevDebt)} DA', 12, 12,
          lBold: true, rBold: true);
      y += 3 * s;
      addRow(isArabic ? 'الرصيد الجديد :' : 'NOUVEAU SOLDE :',
          isArabic ? '${_money(newSolde)} دج' : '${_money(newSolde)} DA', 13.5, 15,
          lBold: true, rBold: true);
      y += 4 * s;
      final boxBottom = y;
      ops.add((c) {
        c.drawRRect(
          RRect.fromLTRBR(2 * s, boxTop, widthPx - 2 * s, boxBottom, Radius.circular(4 * s)),
          Paint()
            ..color = Colors.black
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4 * s,
        );
      });
      y += 4 * s;
    }
    addDashed();

    // ── التذييل ──
    addText(isArabic ? 'شكراً لثقتكم بنا' : 'Merci pour votre confiance !', 11, align: TextAlign.center);
    addText(isArabic ? 'الهاتف: ${_bidiLtr("0666629473")}' : 'Tel: 0666629473', 10, bold: false, align: TextAlign.center);
    y += pad;

    // ── التسجيل في صورة ──
    final height = y.ceil();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder,
        Rect.fromLTWH(0, 0, widthPx.toDouble(), height.toDouble()));
    canvas.drawRect(
      Rect.fromLTWH(0, 0, widthPx.toDouble(), height.toDouble()),
      Paint()..color = Colors.white,
    );
    for (final op in ops) {
      op(canvas);
    }
    final picture = recorder.endRecording();
    return picture.toImage(widthPx, height);
  }

  // ══════════════════════════════════════════════════════
  //  ESC/POS Raster (للطباعة عبر البلوتوث)
  // ══════════════════════════════════════════════════════
  /// يرجع أوامر GS v 0 (صورة نقطية) جاهزة للإرسال للطابعة الحرارية.
  static Future<List<int>> buildRaster({
    required Order order,
    required String customerName,
    required String customerPhone,
    required double total,
    required double paid,
    required double prevDebt,
    int widthPx = 384,
    String language = 'ar',
  }) async {
    final img = await _render(
      order: order,
      customerName: customerName,
      customerPhone: customerPhone,
      total: total,
      paid: paid,
      prevDebt: prevDebt,
      widthPx: widthPx,
      language: language,
    );

    final w = img.width;
    final h = img.height;
    final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) throw Exception('تعذر تحويل صورة الوصل');
    final px = data.buffer.asUint8List();

    final bytesPerRow = (w + 7) ~/ 8;
    const band = 24; // عدد الأسطر في كل أمر طباعة
    final out = <int>[];

    for (int y0 = 0; y0 < h; y0 += band) {
      final rows = math.min(band, h - y0);
      out.addAll([
        0x1D, 0x76, 0x30, 0x00, // GS v 0 m=0
        bytesPerRow & 0xFF, (bytesPerRow >> 8) & 0xFF,
        rows & 0xFF, (rows >> 8) & 0xFF,
      ]);
      for (int r = 0; r < rows; r++) {
        for (int bx = 0; bx < bytesPerRow; bx++) {
          int b = 0;
          for (int bit = 0; bit < 8; bit++) {
            final x = bx * 8 + bit;
            int v = 0; // 1 = نقطة سوداء
            if (x < w) {
              final i = ((y0 + r) * w + x) * 4;
              final lum =
                  0.299 * px[i] + 0.587 * px[i + 1] + 0.114 * px[i + 2];
              if (lum < 160) v = 1;
            }
            b = (b << 1) | v;
          }
          out.add(b);
        }
      }
    }
    return out;
  }

  // ══════════════════════════════════════════════════════
  //  PNG (للطباعة على الحاسوب عبر PDF)
  // ══════════════════════════════════════════════════════
  static Future<RenderedReceipt> buildPng({
    required Order order,
    required String customerName,
    required String customerPhone,
    required double total,
    required double paid,
    required double prevDebt,
    int widthPx = 576,
    String language = 'ar',
  }) async {
    final img = await _render(
      order: order,
      customerName: customerName,
      customerPhone: customerPhone,
      total: total,
      paid: paid,
      prevDebt: prevDebt,
      widthPx: widthPx,
      language: language,
    );
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw Exception('تعذر تحويل صورة الوصل');
    return RenderedReceipt(
        data.buffer.asUint8List(), img.width, img.height);
  }
}
