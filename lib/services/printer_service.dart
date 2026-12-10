import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:printing/printing.dart'; // للطباعة على الويندوز والحاسوب
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:permission_handler/permission_handler.dart';
import '../models/models.dart';
import 'receipt_renderer.dart';
import 'arabic_text_encoder.dart';

class PrinterService {
  static String? _connectedAddress;
  static String? _connectedName;
  static bool _isConnected = false;

  // ✅ هل توجد طابعة محفوظة/مستخدمة سابقاً (لإعادة الاتصال بها تلقائياً عند الطباعة)
  static bool _hasSavedPrinter = false;

  // ✅ سبب آخر فشل في الطباعة/الاتصال (لعرضه للمستخدم)
  static String? lastError;

  // ⚠️ طباعة وصل البلوتوث كصورة (لدعم العربية بنفس شكل المعاينة).
  static bool useImageReceipt = false;

  static bool get isConnected =>
      _isConnected ||
          (!kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux));

  /// ✅ يمكن محاولة الطباعة: إما متصلة الآن، أو توجد طابعة محفوظة سنعيد الاتصال بها تلقائياً
  static bool get canPrint => isConnected || _hasSavedPrinter;

  static String? get connectedDeviceName =>
      _connectedName ??
          (!kIsWeb && Platform.isWindows ? 'Imprimante système' : null);

  static String? get connectedDeviceAddress => _connectedAddress;

  // التحقق هل نحن على الحاسوب
  static bool get isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  static String _bidiLtr(Object? val) {
    final str = val?.toString() ?? '';
    if (str.isEmpty) return '';
    return '\u2066$str\u2069';
  }

  // ══════════════════════════════════════════════════════
  //  ✅ Auto-connect
  // ══════════════════════════════════════════════════════
  static Future<void> autoConnect() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastAddr = prefs.getString('last_printer_address');
      final lastName = prefs.getString('last_printer_name');
      if (lastAddr != null && lastAddr.isNotEmpty) {
        _hasSavedPrinter = true;
        debugPrint('⏳ Attempting auto-connect to $lastName...');
        final ok = await PrintBluetoothThermal.connect(macPrinterAddress: lastAddr);
        if (ok) {
          _connectedAddress = lastAddr;
          _connectedName = lastName ?? 'Saved printer';
          _isConnected = true;
          debugPrint('✅ Auto-connect successful');
        }
      }
    } catch (e) {
      debugPrint('⚠️ Auto-connect failed: $e');
    }
  }

  static Future<void> _saveLastPrinter(String address, String name) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('last_printer_address', address);
      await prefs.setString('last_printer_name', name);
    } catch (_) {}
  }

  // ══════════════════════════════════════════════════════
  //  ✅ 1. Manual amount formatting
  // ══════════════════════════════════════════════════════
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
  //  ✅ 2. Sanitize any text → safe ASCII
  // ══════════════════════════════════════════════════════
  static const Map<int, String> _map = {
    // ── Dangerous invisible spaces ──
    0x00A0: ' ', 0x202F: ' ', 0x2007: ' ', 0x2009: ' ',
    0x2002: ' ', 0x2003: ' ', 0x2004: ' ', 0x2005: ' ',
    0x2006: ' ', 0x2008: ' ', 0x205F: ' ', 0x3000: ' ',
    // ── Invisible direction characters (remove) ──
    0x200B: '', 0x200C: '', 0x200D: '', 0x200E: '', 0x200F: '',
    0x061C: '', 0xFEFF: '', 0x202A: '', 0x202B: '', 0x202C: '',
    // ── Arabic-Indic digits ──
    0x0660: '0', 0x0661: '1', 0x0662: '2', 0x0663: '3', 0x0664: '4',
    0x0665: '5', 0x0666: '6', 0x0667: '7', 0x0668: '8', 0x0669: '9',
    0x06F0: '0', 0x06F1: '1', 0x06F2: '2', 0x06F3: '3', 0x06F4: '4',
    0x06F5: '5', 0x06F6: '6', 0x06F7: '7', 0x06F8: '8', 0x06F9: '9',
    // ── Arabic letters (Transliteration) ──
    0x0627: 'a', 0x0623: 'a', 0x0625: 'i', 0x0622: 'a', 0x0671: 'a',
    0x0628: 'b', 0x062A: 't', 0x062B: 'th', 0x062C: 'j', 0x062D: 'h',
    0x062E: 'kh', 0x062F: 'd', 0x0630: 'dh', 0x0631: 'r', 0x0632: 'z',
    0x0633: 's', 0x0634: 'ch', 0x0635: 's', 0x0636: 'd', 0x0637: 't',
    0x0638: 'dh', 0x0639: 'a', 0x063A: 'gh', 0x0641: 'f', 0x0642: 'q',
    0x0643: 'k', 0x0644: 'l', 0x0645: 'm', 0x0646: 'n', 0x0647: 'h',
    0x0629: 'a', 0x0648: 'w', 0x0624: 'o', 0x064A: 'y', 0x0649: 'a',
    0x0626: 'i', 0x0621: '',
    // ── Diacritics (remove) ──
    0x064B: '', 0x064C: '', 0x064D: '', 0x064E: '', 0x064F: '',
    0x0650: '', 0x0651: '', 0x0652: '', 0x0640: '',
    // ── French ──
    0x00E9: 'e', 0x00E8: 'e', 0x00EA: 'e', 0x00EB: 'e',
    0x00C9: 'E', 0x00C8: 'E', 0x00CA: 'E', 0x00CB: 'E',
    0x00E0: 'a', 0x00E2: 'a', 0x00E4: 'a', 0x00C0: 'A', 0x00C2: 'A',
    0x00F9: 'u', 0x00FB: 'u', 0x00FC: 'u', 0x00D9: 'U',
    0x00EE: 'i', 0x00EF: 'i', 0x00CE: 'I', 0x00CF: 'I',
    0x00F4: 'o', 0x00F6: 'o', 0x00D4: 'O', 0x00D6: 'O',
    0x00E7: 'c', 0x00C7: 'C', 0x00F1: 'n', 0x00D1: 'N',
    // ── Symbols ──
    0x2019: "'", 0x2018: "'", 0x00B4: "'", 0x2032: "'",
    0x201C: '"', 0x201D: '"', 0x00AB: '"', 0x00BB: '"',
    0x2013: '-', 0x2014: '-', 0x2212: '-',
    0x2026: '...', 0x00B0: 'deg', 0x20AC: 'EUR', 0x00A3: 'GBP',
  };

  /// ✅ تحويل الأحرف إلى ASCII آمن مع الحفاظ على المسافات
  static String _ascii(Object? input) {
    final s = input?.toString() ?? '';
    if (s.isEmpty) return '';
    final buf = StringBuffer();
    for (final r in s.runes) {
      if (_map.containsKey(r)) {
        buf.write(_map[r]);
      } else if (r >= 32 && r <= 126) {
        buf.write(String.fromCharCode(r));
      } else {
        buf.write(' ');
      }
    }
    return buf.toString();
  }

  static String _clean(Object? input) {
    return _ascii(input).replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  // ══════════════════════════════════════════════════════
  //  ✅ 3. Safe wrappers
  // ══════════════════════════════════════════════════════
  static List<int> _t(Generator g, Object? text, {PosStyles? styles}) {
    return g.text(_ascii(text), styles: styles ?? const PosStyles());
  }

  // ══════════════════════════════════════════════════════
  //  Bluetooth
  // ══════════════════════════════════════════════════════
  static String getDeviceName(dynamic d) {
    try {
      if (d is BluetoothInfo && d.name.trim().isNotEmpty) return d.name;
    } catch (_) {}
    return 'Unknown device';
  }

  static String getDeviceAddress(dynamic d) {
    try {
      if (d is BluetoothInfo && d.macAdress.trim().isNotEmpty) {
        return d.macAdress;
      }
    } catch (_) {}
    return '';
  }

  static Future<bool> requestPermissions() async {
    if (kIsWeb || Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
      return true;
    }
    try {
      final statuses = await [
        Permission.bluetoothConnect,
        Permission.bluetoothScan,
        Permission.location,
      ].request();

      return statuses[Permission.bluetoothConnect]?.isGranted == true ||
          statuses[Permission.bluetoothScan]?.isGranted == true ||
          statuses[Permission.location]?.isGranted == true;
    } catch (e) {
      debugPrint('❌ Permission request error: $e');
      return true;
    }
  }

  static Future<List<BluetoothInfo>> getAvailableDevices() async {
    try {
      if (!await requestPermissions()) return [];
      if (!await PrintBluetoothThermal.bluetoothEnabled) return [];
      return await PrintBluetoothThermal.pairedBluetooths;
    } catch (e) {
      debugPrint('❌ Devices: $e');
      return [];
    }
  }

  static void _reset() {
    _isConnected = false;
    _connectedAddress = null;
    _connectedName = null;
  }

  static Future<bool> connect(dynamic device) async {
    try {
      final addr = getDeviceAddress(device);
      if (addr.isEmpty) return false;
      try {
        await PrintBluetoothThermal.disconnect;
        await Future.delayed(const Duration(milliseconds: 300));
      } catch (_) {}
      final ok = await PrintBluetoothThermal.connect(macPrinterAddress: addr);
      if (ok) {
        _connectedAddress = addr;
        _connectedName = getDeviceName(device);
        _isConnected = true;
        _hasSavedPrinter = true;
        await _saveLastPrinter(_connectedAddress!, _connectedName!);
        await Future.delayed(const Duration(milliseconds: 500));
        debugPrint('✅ Connected to $_connectedName');
      } else {
        _reset();
      }
      return ok;
    } catch (e) {
      debugPrint('❌ Connection: $e');
      _reset();
      return false;
    }
  }

  static Future<void> disconnect() async {
    try {
      await PrintBluetoothThermal.disconnect;
    } catch (_) {} finally {
      _reset();
      _hasSavedPrinter = false;
    }
  }

  static Future<bool> checkConnection() async {
    try {
      final c = await PrintBluetoothThermal.connectionStatus;
      _isConnected = c;
      return c;
    } catch (_) {
      _isConnected = false;
      return false;
    }
  }

  static Future<String?> _savedAddress() async {
    if (_connectedAddress != null && _connectedAddress!.isNotEmpty) {
      return _connectedAddress;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final a = prefs.getString('last_printer_address');
      if (a != null && a.isNotEmpty) return a;
    } catch (_) {}
    return null;
  }

  static Future<bool> _reconnect() async {
    final addr = await _savedAddress();
    if (addr == null) {
      lastError = 'لم يتم اختيار طابعة بعد. اربط الطابعة من إعدادات الطابعة.';
      return false;
    }

    try {
      if (!await PrintBluetoothThermal.bluetoothEnabled) {
        lastError = 'البلوتوث مغلق في الهاتف.';
        return false;
      }
    } catch (_) {}

    for (int attempt = 1; attempt <= 2; attempt++) {
      try {
        debugPrint('🔄 Reconnect attempt $attempt → $addr');
        try {
          await PrintBluetoothThermal.disconnect;
        } catch (_) {}
        await Future.delayed(const Duration(milliseconds: 400));
        final ok = await PrintBluetoothThermal.connect(macPrinterAddress: addr);
        if (ok) {
          _connectedAddress = addr;
          _connectedName ??= await _savedName();
          _isConnected = true;
          _hasSavedPrinter = true;
          await Future.delayed(const Duration(milliseconds: 500));
          debugPrint('✅ Reconnected');
          return true;
        }
      } catch (e) {
        debugPrint('⚠️ Reconnect error: $e');
      }
      await Future.delayed(const Duration(milliseconds: 600));
    }

    _isConnected = false;
    lastError = 'تعذر الاتصال بالطابعة. تأكد أنها مشغّلة وقريبة من الهاتف.';
    return false;
  }

  static Future<String?> _savedName() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('last_printer_name');
    } catch (_) {
      return null;
    }
  }

  static Future<bool> ensureConnected() async {
    if (await checkConnection()) return true;
    return _reconnect();
  }

  // ══════════════════════════════════════════════════════
  //  Sending
  // ══════════════════════════════════════════════════════
  static Future<bool> _send(List<int> bytes) async {
    debugPrint('📤 Sending ${bytes.length} bytes...');
    try {
      if (await PrintBluetoothThermal.writeBytes(bytes)) {
        debugPrint('✅ Sent successfully in one shot');
        return true;
      }
    } catch (e) {
      debugPrint('⚠️ Full send failed: $e');
    }

    try {
      const size = 256;
      for (int i = 0; i < bytes.length; i += size) {
        final end = (i + size > bytes.length) ? bytes.length : i + size;
        if (!await PrintBluetoothThermal.writeBytes(bytes.sublist(i, end))) {
          debugPrint('❌ Failed at $i');
          return false;
        }
        await Future.delayed(const Duration(milliseconds: 60));
      }
      debugPrint('✅ Chunked send succeeded');
      return true;
    } catch (e) {
      debugPrint('❌ Chunked send failed: $e');
      return false;
    }
  }

  static Future<bool> _sendChunked(List<int> bytes,
      {int size = 512, int delayMs = 130}) async {
    debugPrint('📤 Sending ${bytes.length} bytes in chunks...');
    try {
      for (int i = 0; i < bytes.length; i += size) {
        final end = (i + size > bytes.length) ? bytes.length : i + size;
        if (!await PrintBluetoothThermal.writeBytes(bytes.sublist(i, end))) {
          debugPrint('❌ Chunk failed at $i');
          return false;
        }
        await Future.delayed(Duration(milliseconds: delayMs));
      }
      return true;
    } catch (e) {
      debugPrint('❌ Chunked send failed: $e');
      return false;
    }
  }

  static Future<bool> _sendWithRetry(List<int> bytes,
      {bool chunked = false}) async {
    Future<bool> doSend() => chunked ? _sendChunked(bytes) : _send(bytes);
    var ok = await doSend();
    if (!ok) {
      debugPrint('⚠️ Send failed → reconnect + resend');
      if (await _reconnect()) {
        ok = await doSend();
      }
    }
    if (!ok) {
      lastError ??= 'تعذر إرسال البيانات للطابعة.';
    }
    return ok;
  }

  // ══════════════════════════════════════════════════════
  //  Building the receipt (Bluetooth ESC/POS Text Fallback)
  // ══════════════════════════════════════════════════════
  static const _line1 = '================================';
  static const _dash = '--------------------------------';

  static List<int> _lr(Generator g, String left, String right,
      {bool bold = false, bool big = false}) {
    final h = big ? PosTextSize.size2 : PosTextSize.size1;
    return g.row([
      PosColumn(
        text: _ascii(left),
        width: 7,
        styles: PosStyles(bold: bold, height: h, align: PosAlign.left, fontType: PosFontType.fontA),
      ),
      PosColumn(
        text: _ascii(right),
        width: 5,
        styles: PosStyles(bold: bold, height: h, align: PosAlign.right, fontType: PosFontType.fontA),
      ),
    ]);
  }

  static List<int> _buildPreviewStyleReceipt({
    required Generator g,
    required Order order,
    required String customerName,
    required String customerPhone,
    required double total,
    required double paid,
    required double prevDebt,
    String language = 'ar',
  }) {
    List<int> b = [];
    final isArabic = language == 'ar';
    final date = DateFormat('dd/MM/yyyy - HH:mm', 'en_US').format(DateTime.now());
    final id = _clean(order.id);
    final shortId = id.length > 6 ? id.substring(id.length - 6) : id;
    final name = _clean(customerName);
    final phone = _clean(customerPhone);
    final remaining = total - paid;
    const centerBold = PosStyles(align: PosAlign.center, bold: true);

    b += g.reset();

    if (isArabic) {
      b += _t(g, 'مستودع القناعة', styles: const PosStyles(align: PosAlign.center, bold: true, height: PosTextSize.size2));
      b += _t(g, 'بيع المواد الغذائية بالجملة', styles: centerBold);
      b += _t(g, _dash);

      b += _t(g, 'التاريخ    : $date');
      b += _t(g, 'رقم الطلب : #$shortId');
      b += _t(g, 'اسم الزبون : ${name.isEmpty ? "-" : name}', styles: const PosStyles(bold: true));
      if (phone.isNotEmpty) b += _t(g, 'الهاتف    : $phone');
      b += _t(g, _dash);
    } else {
      b += _t(g, 'AL QANAA GROSSISTE', styles: const PosStyles(align: PosAlign.center, bold: true, height: PosTextSize.size2));
      b += _t(g, 'Vente de produits alimentaires', styles: centerBold);
      b += _t(g, _dash);

      b += _t(g, 'Date   : $date');
      b += _t(g, 'Order  : #$shortId');
      b += _t(g, 'Client : ${name.isEmpty ? "-" : name}', styles: const PosStyles(bold: true));
      if (phone.isNotEmpty) b += _t(g, 'Tel    : $phone');
      b += _t(g, _dash);
    }

    final Map<String, Map<String, dynamic>> grouped = {};
    for (final it in order.items) {
      final rawName = it['productName']?.toString() ?? (isArabic ? 'منتج' : 'Produit');
      final customArabic = it['arabicName']?.toString().trim() ?? '';
      final isCarton = it['isCarton'] == true;
      final isWeighed = it['isWeighed'] == true;
      final price = (it['price'] as num? ?? 0).toDouble();
      final unitsPerCarton = (it['unitsPerCarton'] as num? ?? 1).toInt();
      final qty = (it['quantity'] as num? ?? 0).toDouble();
      final flavor = _clean(it['flavor']);

      String displayName;
      if (isArabic) {
        if (customArabic.isNotEmpty) {
          displayName = customArabic;
        } else {
          displayName = toArabicProductName(rawName);
        }
      } else {
        displayName = _clean(rawName);
      }

      final key = '$displayName-$isCarton-$isWeighed-$price-$unitsPerCarton';

      if (grouped.containsKey(key)) {
        grouped[key]!['quantity'] = (grouped[key]!['quantity'] as double) + qty;
        grouped[key]!['total'] = (grouped[key]!['total'] as double) + (qty * price);
        if (flavor.isNotEmpty) {
          (grouped[key]!['flavors'] as List<String>).add('$flavor (${_fmtQty(qty, isWeighed: isWeighed, isArabic: isArabic)})');
        }
      } else {
        grouped[key] = {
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
      final nm = data['productName'] as String;
      final qty = (data['quantity'] as num).toDouble();
      final totalItem = (data['total'] as num).toDouble();
      final price = (data['price'] as num).toDouble();
      final unitsPerCarton = (data['unitsPerCarton'] as num).toInt();
      final isCarton = data['isCarton'] == true;
      final isWeighed = data['isWeighed'] == true;
      final type = isWeighed
          ? (isArabic ? 'كغ' : 'KG')
          : (isCarton ? (isArabic ? 'كرتون' : 'Crt') : (isArabic ? 'حبة' : 'Unt'));
      final flavorsList = data['flavors'] as List<String>;

      b += _t(g, '$idx. $nm ($type)', styles: const PosStyles(bold: true, fontType: PosFontType.fontA));
      if (isArabic) {
        b += g.row([
          PosColumn(
            text: _ascii('   الكمية: ${_fmtQty(qty, isWeighed: isWeighed, isArabic: true)}'),
            width: 6,
            styles: const PosStyles(align: PosAlign.left, fontType: PosFontType.fontA),
          ),
          PosColumn(
            text: _ascii('${_money(totalItem)} دج'),
            width: 6,
            styles: const PosStyles(align: PosAlign.right, bold: true, fontType: PosFontType.fontA),
          ),
        ]);
        if (isCarton && unitsPerCarton > 1) {
          final piecePrice = price / unitsPerCarton;
          b += _t(g, '   سعر الكرتون: ${_money(price)} دج | سعر الحبة: ${_money(piecePrice)} دج ($unitsPerCarton حبة)',
              styles: const PosStyles(fontType: PosFontType.fontB));
        }
        if (flavorsList.isNotEmpty) {
          b += _t(g, '   النكهات: ${flavorsList.join(", ")}', styles: const PosStyles(fontType: PosFontType.fontB));
        }
      } else {
        b += g.row([
          PosColumn(
            text: _ascii('   Qte: ${_fmtQty(qty, isWeighed: isWeighed)}'),
            width: 6,
            styles: const PosStyles(align: PosAlign.left, fontType: PosFontType.fontA),
          ),
          PosColumn(
            text: _ascii('${_money(totalItem)} DA'),
            width: 6,
            styles: const PosStyles(align: PosAlign.right, bold: true, fontType: PosFontType.fontA),
          ),
        ]);
        if (isCarton && unitsPerCarton > 1) {
          final piecePrice = price / unitsPerCarton;
          b += _t(g, '   Prix Crt: ${_money(price)} DA | Prix Pce: ${_money(piecePrice)} DA ($unitsPerCarton pcs)',
              styles: const PosStyles(fontType: PosFontType.fontB));
        }
        if (flavorsList.isNotEmpty) {
          b += _t(g, '   Aromes: ${flavorsList.join(", ")}', styles: const PosStyles(fontType: PosFontType.fontB));
        }
      }
      b += _t(g, '', styles: const PosStyles(fontType: PosFontType.fontA));
      idx++;
    }
    b += _t(g, _dash);

    // ── الحسابات ──
    if (isArabic) {
      b += _lr(g, 'إجمالي الفاتورة :', '${_money(total)} دج', bold: true, big: false);
      b += _lr(g, 'المبلغ المدفوع :', '${_money(paid)} دج');
      if (remaining > 0) {
        b += _lr(g, 'المتبقي من الفاتورة :', '${_money(remaining)} دج', bold: true);
      } else if (remaining < 0) {
        final excess = -remaining;
        if (prevDebt > 0) {
          b += _lr(g, 'مخصوم من الرصيد :', '${_money(excess > prevDebt ? prevDebt : excess)} دج', bold: true);
        } else {
          b += _lr(g, 'المسترجع (الباقي) :', '${_money(excess)} دج', bold: true);
        }
      }
      final newSolde = prevDebt + remaining;
      if (prevDebt > 0 || newSolde > 0 || (newSolde < 0 && customerName.isNotEmpty)) {
        b += _t(g, '================================');
        b += _t(g, '  حساب الزبون  ', styles: centerBold);
        b += _lr(g, 'الرصيد السابق :', '${_money(prevDebt)} دج');
        b += _lr(g, 'الرصيد الجديد :', '${_money(newSolde)} دج', bold: true);
        b += _t(g, '================================');
      } else {
        b += _t(g, _dash);
      }

      b += _t(g, 'شكراً لثقتكم بنا', styles: centerBold);
      b += _t(g, 'الهاتف: 0666629473', styles: const PosStyles(align: PosAlign.center));
    } else {
      b += _lr(g, 'TOTAL A PAYER :', '${_money(total)} DA', bold: true, big: false);
      b += _lr(g, 'Montant Verse :', '${_money(paid)} DA');
      if (remaining > 0) {
        b += _lr(g, 'Reste Facture :', '${_money(remaining)} DA', bold: true);
      } else if (remaining < 0) {
        final excess = -remaining;
        if (prevDebt > 0) {
          b += _lr(g, 'Deduite du Solde :', '${_money(excess > prevDebt ? prevDebt : excess)} DA', bold: true);
        } else {
          b += _lr(g, 'Rendu (Monnaie) :', '${_money(excess)} DA', bold: true);
        }
      }
      final newSolde = prevDebt + remaining;
      if (prevDebt > 0 || newSolde > 0 || (newSolde < 0 && customerName.isNotEmpty)) {
        b += _t(g, '================================');
        b += _t(g, '  COMPTE CLIENT  ', styles: centerBold);
        b += _lr(g, 'Ancien Solde :', '${_money(prevDebt)} DA');
        b += _lr(g, 'NOUVEAU SOLDE :', '${_money(newSolde)} DA', bold: true);
        b += _t(g, '================================');
      } else {
        b += _t(g, _dash);
      }

      b += _t(g, 'Merci pour votre confiance !', styles: centerBold);
      b += _t(g, 'Tel: 0666629473', styles: const PosStyles(align: PosAlign.center));
    }

    b += g.feed(3);
    b += g.cut();
    return b;
  }

  // ── Total calculation ──
  static double _calcTotal(Order order) {
    if (order.total > 0) return order.total;
    double t = 0;
    for (final it in order.items) {
      final q = (it['quantity'] as num?)?.toDouble() ?? 0;
      final p = (it['price'] as num?)?.toDouble() ?? 0;
      t += q * p;
    }
    return t;
  }

  /// ✅ بناء أوامر النص العربي المباشرة ESC/POS لـ Code Page 22
  static List<int> _buildArabicEscPosReceipt({
    required Order order,
    required String customerName,
    required String customerPhone,
    required double total,
    required double paid,
    required double prevDebt,
  }) {
    final List<int> bytes = [];

    // 1. تهيئة الطابعة وااختيار Code Page 22 (Arabic)
    bytes.addAll(ArabicTextEncoder.getSelectCodePage22Cmd());

    final dateStr = DateFormat('dd/MM/yyyy - HH:mm', 'en_US').format(DateTime.now());
    final shortId = order.id.length > 6 ? order.id.substring(order.id.length - 6) : order.id;
    final remaining = total - paid;
    const dashLine = '--------------------------------';

    void addLine(String text, {bool alignCenter = false, bool bold = false}) {
      if (bold) {
        bytes.addAll([0x1B, 0x45, 0x01]);
      } else {
        bytes.addAll([0x1B, 0x45, 0x00]);
      }

      if (alignCenter) {
        bytes.addAll([0x1B, 0x61, 0x01]); // Align Center
      } else {
        bytes.addAll([0x1B, 0x61, 0x00]); // Align Left
      }

      bytes.addAll(ArabicTextEncoder.encodeArabic(text));
      bytes.add(0x0A); // Line feed
    }

    void addRowTwoCols(String rightLabel, String leftAmount) {
      bytes.addAll([0x1B, 0x45, 0x00]);
      bytes.addAll([0x1B, 0x61, 0x00]);

      final encodedLeft = ArabicTextEncoder.encodeArabic(leftAmount);
      final encodedRight = ArabicTextEncoder.encodeArabic(rightLabel);

      final totalLen = encodedLeft.length + encodedRight.length;
      final spaces = totalLen < 32 ? 32 - totalLen : 1;

      final lineBytes = <int>[];
      lineBytes.addAll(encodedLeft);
      lineBytes.addAll(List.filled(spaces, 0x20));
      lineBytes.addAll(encodedRight);

      bytes.addAll(lineBytes);
      bytes.add(0x0A);
    }

    // ── الترويسة ──
    addLine('مستودع القناعة', alignCenter: true, bold: true);
    addLine('بيع المواد الغذائية بالجملة', alignCenter: true);
    addLine(dashLine, alignCenter: true);

    // ── المعلومات ──
    addLine('التاريخ    : $dateStr');
    addLine('رقم الطلب : #$shortId');
    addLine('اسم الزبون : ${customerName.trim().isEmpty ? "-" : customerName.trim()}');
    if (customerPhone.trim().isNotEmpty) {
      addLine('الهاتف    : ${customerPhone.trim()}');
    }
    addLine(dashLine, alignCenter: true);

    // ── الأصناف ──
    final Map<String, Map<String, dynamic>> grouped = {};
    for (final it in order.items) {
      final rawName = it['productName']?.toString() ?? 'منتج';
      final customArabic = it['arabicName']?.toString().trim() ?? '';
      final isCarton = it['isCarton'] == true;
      final isWeighed = it['isWeighed'] == true;
      final price = (it['price'] as num? ?? 0).toDouble();
      final unitsPerCarton = (it['unitsPerCarton'] as num? ?? 1).toInt();
      final qty = (it['quantity'] as num? ?? 0).toDouble();
      final flavor = _clean(it['flavor']);

      final displayName = customArabic.isNotEmpty ? customArabic : toArabicProductName(rawName);
      final key = '$displayName-$isCarton-$isWeighed-$price-$unitsPerCarton';

      if (grouped.containsKey(key)) {
        grouped[key]!['quantity'] = (grouped[key]!['quantity'] as double) + qty;
        grouped[key]!['total'] = (grouped[key]!['total'] as double) + (qty * price);
        if (flavor.isNotEmpty) {
          (grouped[key]!['flavors'] as List<String>).add('$flavor (${_fmtQty(qty, isWeighed: isWeighed, isArabic: true)})');
        }
      } else {
        grouped[key] = {
          'productName': displayName,
          'quantity': qty,
          'total': qty * price,
          'price': price,
          'unitsPerCarton': unitsPerCarton,
          'isCarton': isCarton,
          'isWeighed': isWeighed,
          'flavors': flavor.isNotEmpty
              ? <String>['$flavor (${_fmtQty(qty, isWeighed: isWeighed, isArabic: true)})']
              : <String>[],
        };
      }
    }

    int idx = 1;
    for (final data in grouped.values) {
      final name = data['productName'] as String;
      final qty = (data['quantity'] as num).toDouble();
      final totalItem = (data['total'] as num).toDouble();
      final price = (data['price'] as num).toDouble();
      final unitsPerCarton = (data['unitsPerCarton'] as num).toInt();
      final isCarton = data['isCarton'] == true;
      final isWeighed = data['isWeighed'] == true;
      final flavorsList = data['flavors'] as List<String>;

      final typeLabel = isWeighed ? 'كغ' : (isCarton ? 'كرتون' : 'حبة');

      addLine('$idx. $name ($typeLabel)', bold: true);
      addRowTwoCols('الكمية: ${_fmtQty(qty, isWeighed: isWeighed, isArabic: true)}', '${_money(totalItem)} دج');

      if (isCarton && unitsPerCarton > 1) {
        final piecePrice = price / unitsPerCarton;
        addLine('   سعر الكرتون: ${_money(price)} دج  •  سعر الحبة: ${_money(piecePrice)} دج ($unitsPerCarton حبة)');
      }

      if (flavorsList.isNotEmpty) {
        addLine('   النكهات: ${flavorsList.join(", ")}');
      }

      idx++;
    }
    addLine(dashLine, alignCenter: true);

    // ── الحسابات ──
    addRowTwoCols('إجمالي الفاتورة :', '${_money(total)} دج');
    addRowTwoCols('المبلغ المدفوع :', '${_money(paid)} دج');
    if (remaining > 0) {
      addRowTwoCols('المتبقي من الفاتورة :', '${_money(remaining)} دج');
    } else if (remaining < 0) {
      final excess = -remaining;
      addRowTwoCols(prevDebt > 0 ? 'مخصوم من الرصيد :' : 'المسترجع (الباقي) :', '${_money(excess)} دج');
    }

    final newSolde = prevDebt + remaining;
    if (prevDebt > 0 || newSolde > 0 || newSolde < 0) {
      addLine('================================', alignCenter: true);
      addLine('حساب الزبون', alignCenter: true, bold: true);
      addRowTwoCols('الرصيد السابق :', '${_money(prevDebt)} دج');
      addRowTwoCols('الرصيد الجديد :', '${_money(newSolde)} دج');
      addLine('================================', alignCenter: true);
    } else {
      addLine(dashLine, alignCenter: true);
    }

    // ── التذييل ──
    addLine('شكراً لثقتكم بنا', alignCenter: true, bold: true);
    addLine('الهاتف: 0666629473', alignCenter: true);

    bytes.addAll([0x1B, 0x64, 0x03]); // Feed 3 lines
    bytes.addAll([0x1D, 0x56, 0x42, 0x00]); // Full Cut

    return bytes;
  }

  /// مساعد لاختبار بناء الوصل العربي المباشر بدون طابعة
  static List<int> buildArabicEscPosReceiptForTest({
    required Order order,
    required String customerName,
    required String customerPhone,
    required double total,
    required double paid,
    required double prevDebt,
  }) {
    return _buildArabicEscPosReceipt(
      order: order,
      customerName: customerName,
      customerPhone: customerPhone,
      total: total,
      paid: paid,
      prevDebt: prevDebt,
    );
  }

  // ══════════════════════════════════════════════════════
  //  ✅ Main print function
  // ══════════════════════════════════════════════════════
  static Future<bool> printReceipt({
    required Order order,
    required String customerName,
    required String customerPhone,
    double? amountPaid,
    double? customerDebtBalance,
    String language = 'ar',
  }) async {
    lastError = null;

    // 1. إذا كان التطبيق يعمل على نظام الحاسوب (Windows/macOS/Linux)
    if (isDesktop) {
      RenderedReceipt? rendered;
      try {
        rendered = await ReceiptRenderer.buildPng(
          order: order,
          customerName: customerName,
          customerPhone: customerPhone,
          total: _calcTotal(order),
          paid: amountPaid ?? order.paidAmount,
          prevDebt: customerDebtBalance ?? 0,
          widthPx: 576,
          language: language,
        );
      } catch (e) {
        debugPrint('⚠️ Receipt render failed (desktop): $e');
      }
      if (rendered != null) {
        return await _printDesktopFromImage(rendered, order);
      }
      return await _printDesktop(
        order,
        customerName,
        customerPhone,
        amountPaid,
        customerDebtBalance,
        language: language,
      );
    }

    // 2. إذا كان على الهاتف المحمول (Android/iOS) عبر طابعة البلوتوث
    try {
      if (!await ensureConnected()) {
        debugPrint('⚠️ No connection (reconnect failed)');
        lastError ??= 'الطابعة غير متصلة.';
        return false;
      }
      final profile = await CapabilityProfile.load();
      final g = Generator(PaperSize.mm58, profile);
      debugPrint('🖨️ Starting print ($language) — ${order.items.length} products');
      final orderTotal = _calcTotal(order);

      List<int> bytes = [];
      bool asImage = false;

      // إذا تم تفعيل useImageReceipt صراحة للطباعة كصورة، نستخدم Raster
      if (useImageReceipt) {
        try {
          final raster = await ReceiptRenderer.buildRaster(
            order: order,
            customerName: customerName,
            customerPhone: customerPhone,
            total: orderTotal,
            paid: amountPaid ?? order.paidAmount,
            prevDebt: customerDebtBalance ?? 0,
            widthPx: 384,
            language: language,
          );
          bytes = [...g.reset(), ...raster, ...g.feed(3), ...g.cut()];
          asImage = true;
        } catch (e) {
          debugPrint('ℹ️ Raster receipt build fallback: $e');
        }
      }

      if (!asImage) {
        if (language == 'ar') {
          // ✅ النص العربي المباشر عبر ESC/POS وكود بيج 22 (عالي السرعة)
          bytes = _buildArabicEscPosReceipt(
            order: order,
            customerName: customerName,
            customerPhone: customerPhone,
            total: orderTotal,
            paid: amountPaid ?? order.paidAmount,
            prevDebt: customerDebtBalance ?? 0,
          );
        } else {
          // ✅ الوصل الفرنسي النصي دون أي تغيير
          bytes = _buildPreviewStyleReceipt(
            g: g,
            order: order,
            customerName: customerName,
            customerPhone: customerPhone,
            total: orderTotal,
            paid: amountPaid ?? order.paidAmount,
            prevDebt: customerDebtBalance ?? 0,
            language: language,
          );
        }
      }

      debugPrint('📦 Receipt size: ${bytes.length} bytes (image: $asImage)');
      final ok = await _sendWithRetry(bytes, chunked: asImage);
      debugPrint(ok ? '✅ Print successful' : '❌ Print failed');
      return ok;
    } catch (e) {
      debugPrint('❌ PrintReceipt error: $e');
      lastError ??= 'خطأ أثناء الطباعة.';
      return false;
    }
  }

  // ══════════════════════════════════════════════════════
  //  🖥️ الطباعة على الحاسوب من صورة الوصل (نفس تصميم المعاينة)
  // ══════════════════════════════════════════════════════
  static Future<bool> _printDesktopFromImage(
      RenderedReceipt r, Order order) async {
    try {
      final pdf = pw.Document();
      const margin = 1.5 * PdfPageFormat.mm;
      const pageW = 80 * PdfPageFormat.mm;
      final imgW = pageW - 2 * margin;
      final imgH = imgW * r.height / r.width;
      final image = pw.MemoryImage(r.png);

      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat(pageW, imgH + 2 * margin, marginAll: margin),
          build: (pw.Context context) =>
              pw.Image(image, width: imgW, height: imgH, fit: pw.BoxFit.contain),
        ),
      );

      final printed = await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => pdf.save(),
        name:
        'Facture_${order.id.length > 4 ? order.id.substring(order.id.length - 4) : order.id}',
      );
      if (!printed) lastError = 'تم إلغاء الطباعة.';
      return printed;
    } catch (e) {
      debugPrint('❌ Desktop image printing error: $e');
      lastError = 'خطأ أثناء الطباعة على الحاسوب.';
      return false;
    }
  }

  // ══════════════════════════════════════════════════════
  //  🖥️ دالة الطباعة للحاسوب
  // ══════════════════════════════════════════════════════
  static Future<bool> _printDesktop(
      Order order,
      String name,
      String phone,
      double? amountPaid,
      double? customerDebtBalance, {
      String language = 'ar',
      }) async {
    try {
      final pdf = pw.Document();
      final isArabic = language == 'ar';
      final dateStr = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());
      final total = _calcTotal(order);
      final paid = amountPaid ?? order.paidAmount;
      final remaining = total - paid;
      final prevDebt = customerDebtBalance ?? 0;

      pdf.addPage(
        pw.Page(
          pageFormat: const PdfPageFormat(
            80 * PdfPageFormat.mm,
            double.infinity,
            marginAll: 1.5 * PdfPageFormat.mm,
          ),
          build: (pw.Context context) {
            return pw.Directionality(
              textDirection: isArabic ? pw.TextDirection.rtl : pw.TextDirection.ltr,
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  // ── Header ──
                  pw.Center(
                    child: pw.Text(
                      isArabic ? 'مستودع القناعة' : 'AL QANAA GROSSISTE',
                      style: pw.TextStyle(
                        fontWeight: pw.FontWeight.bold,
                        fontSize: 14,
                        color: PdfColors.black,
                      ),
                    ),
                  ),
                  pw.Center(
                    child: pw.Text(
                      isArabic ? 'بيع المواد الغذائية بالجملة' : 'Vente de produits alimentaires',
                      style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: PdfColors.black),
                    ),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Divider(borderStyle: pw.BorderStyle.dashed),

                  // ── Infos ──
                  pw.Text(
                    isArabic ? 'التاريخ    : ${_bidiLtr(dateStr)}' : 'Date   : $dateStr',
                    style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: PdfColors.black),
                  ),
                  pw.Text(
                    isArabic
                        ? 'رقم الطلب : ${_bidiLtr('#${order.id.length > 6 ? order.id.substring(order.id.length - 6) : order.id}')}'
                        : 'Order  : #${order.id.length > 6 ? order.id.substring(order.id.length - 6) : order.id}',
                    style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: PdfColors.black),
                  ),
                  pw.Text(
                    isArabic
                        ? 'اسم الزبون : ${name.isEmpty ? "-" : name}'
                        : 'Client : ${name.isEmpty ? "-" : _clean(name)}',
                    style: pw.TextStyle(
                      fontWeight: pw.FontWeight.bold,
                      fontSize: 9,
                    ),
                  ),
                  if (phone.isNotEmpty)
                    pw.Text(
                      isArabic ? 'الهاتف    : ${_bidiLtr(phone)}' : 'Tel    : $phone',
                      style: const pw.TextStyle(fontSize: 8),
                    ),

                  pw.Divider(borderStyle: pw.BorderStyle.dashed),

                  // ── Products Table (Grouped) ──
                  ...(() {
                    final Map<String, Map<String, dynamic>> grouped = {};
                    for (final it in order.items) {
                      final rawName = it['productName']?.toString() ?? (isArabic ? 'منتج' : 'Produit');
                      final customArabic = it['arabicName']?.toString().trim() ?? '';
                      final isCarton = it['isCarton'] == true;
                      final isWeighed = it['isWeighed'] == true;
                      final price = (it['price'] as num? ?? 0).toDouble();
                      final unitsPerCarton = (it['unitsPerCarton'] as num? ?? 1).toInt();
                      final qty = (it['quantity'] as num? ?? 0).toDouble();

                      String displayName;
                      if (isArabic) {
                        if (customArabic.isNotEmpty) {
                          displayName = customArabic;
                        } else {
                          displayName = toArabicProductName(rawName);
                        }
                      } else {
                        displayName = _clean(rawName);
                      }

                      final key = '$displayName-$isCarton-$isWeighed-$price-$unitsPerCarton';

                      if (grouped.containsKey(key)) {
                        grouped[key]!['quantity'] = (grouped[key]!['quantity'] as double) + qty;
                        grouped[key]!['total'] = (grouped[key]!['total'] as double) + (qty * price);
                        final flavor = it['flavor']?.toString() ?? '';
                        if (flavor.isNotEmpty) {
                          final flavors = grouped[key]!['flavors'] as List<String>;
                          flavors.add('$flavor (${_fmtQty(qty, isWeighed: isWeighed, isArabic: isArabic)})');
                        }
                      } else {
                        final flavor = it['flavor']?.toString() ?? '';
                        grouped[key] = {
                          'productName': displayName,
                          'quantity': qty,
                          'total': qty * price,
                          'price': price,
                          'unitsPerCarton': unitsPerCarton,
                          'isCarton': isCarton,
                          'isWeighed': isWeighed,
                          'flavors': flavor.isNotEmpty
                              ? ['$flavor (${_fmtQty(qty, isWeighed: isWeighed, isArabic: isArabic)})']
                              : <String>[],
                        };
                      }
                    }

                    int idx = 1;
                    return grouped.values.map((data) {
                      final pName = data['productName'] as String;
                      final qty = data['quantity'] as double;
                      final totalItem = data['total'] as double;
                      final price = data['price'] as double;
                      final unitsPerCarton = data['unitsPerCarton'] as int;
                      final isCarton = data['isCarton'] == true;
                      final isWeighed = data['isWeighed'] == true;
                      final type = isWeighed
                          ? (isArabic ? 'كغ' : 'KG')
                          : (isCarton ? (isArabic ? 'كرتون' : 'Crt') : (isArabic ? 'حبة' : 'Unt'));
                      final flavorsList = data['flavors'] as List<String>;
                      final currentIdx = idx++;

                      final piecePrice = (isCarton && unitsPerCarton > 1) ? price / unitsPerCarton : 0.0;

                      return pw.Padding(
                        padding: const pw.EdgeInsets.symmetric(vertical: 2),
                        child: pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            pw.Text(
                              isArabic ? '${_bidiLtr("$currentIdx.")} $pName ($type)' : '$currentIdx. $pName ($type)',
                              style: pw.TextStyle(
                                fontWeight: pw.FontWeight.bold,
                                fontSize: 9.5,
                              ),
                            ),
                            pw.Row(
                              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                              children: [
                                pw.Text(
                                  isArabic
                                      ? '   الكمية: ${_fmtQty(qty, isWeighed: isWeighed, isArabic: true)}'
                                      : '   Qte: ${_fmtQty(qty, isWeighed: isWeighed)}',
                                  style: pw.TextStyle(
                                    fontWeight: pw.FontWeight.bold,
                                    fontSize: 9.5,
                                  ),
                                ),
                                pw.Text(
                                  isArabic ? '${_money(totalItem)} دج' : '${_money(totalItem)} DA',
                                  style: pw.TextStyle(
                                    fontWeight: pw.FontWeight.bold,
                                    fontSize: 9.5,
                                  ),
                                ),
                              ],
                            ),
                            if (isCarton && unitsPerCarton > 1)
                              pw.Text(
                                isArabic
                                    ? '   سعر الكرتون: ${_money(price)} دج  •  سعر الحبة: ${_money(piecePrice)} دج (${_bidiLtr(unitsPerCarton)} حبة)'
                                    : '   Prix Crt: ${_money(price)} DA  •  Prix Pce: ${_money(piecePrice)} DA ($unitsPerCarton pcs)',
                                style: const pw.TextStyle(fontSize: 8.5),
                              ),
                            if (flavorsList.isNotEmpty)
                              pw.Text(
                                isArabic
                                    ? '   النكهات: ${flavorsList.join(", ")}'
                                    : '   Aromes: ${flavorsList.join(", ")}',
                                style: const pw.TextStyle(fontSize: 8.5),
                              ),
                          ],
                        ),
                      );
                    }).toList();
                  }()),

                  pw.Divider(borderStyle: pw.BorderStyle.dashed),

                  // ── Totals ──
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(
                        isArabic ? 'إجمالي الفاتورة :' : 'TOTAL A PAYER :',
                        style: pw.TextStyle(
                          fontWeight: pw.FontWeight.bold,
                          fontSize: 10,
                        ),
                      ),
                      pw.Text(
                        isArabic ? '${_money(total)} دج' : '${_money(total)} DA',
                        style: pw.TextStyle(
                          fontWeight: pw.FontWeight.bold,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                  pw.SizedBox(height: 2),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(isArabic ? 'المبلغ المدفوع :' : 'Montant Verse :',
                          style: const pw.TextStyle(fontSize: 8)),
                      pw.Text(isArabic ? '${_money(paid)} دج' : '${_money(paid)} DA',
                          style: const pw.TextStyle(fontSize: 8)),
                    ],
                  ),
                  if (remaining > 0)
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(
                          isArabic ? 'المتبقي من الفاتورة :' : 'Reste Facture :',
                          style: pw.TextStyle(
                            fontWeight: pw.FontWeight.bold,
                            fontSize: 9,
                          ),
                        ),
                        pw.Text(
                          isArabic ? '${_money(remaining)} دج' : '${_money(remaining)} DA',
                          style: pw.TextStyle(
                            fontWeight: pw.FontWeight.bold,
                            fontSize: 9,
                          ),
                        ),
                      ],
                    )
                  else if (remaining < 0)
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(
                          isArabic
                              ? (prevDebt > 0 ? 'مخصوم من الرصيد :' : 'المسترجع (الباقي) :')
                              : (prevDebt > 0 ? 'Deduite du Solde :' : 'Rendu (Monnaie) :'),
                          style: pw.TextStyle(
                            fontWeight: pw.FontWeight.bold,
                            fontSize: 9,
                          ),
                        ),
                        pw.Text(
                          isArabic ? '${_money(-remaining)} دج' : '${_money(-remaining)} DA',
                          style: pw.TextStyle(
                            fontWeight: pw.FontWeight.bold,
                            fontSize: 9,
                          ),
                        ),
                      ],
                    ),
                  if (prevDebt > 0 || (prevDebt + remaining) != 0) ...[
                    pw.SizedBox(height: 2),
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(isArabic ? 'الرصيد السابق :' : 'Ancien Solde  :',
                            style: const pw.TextStyle(fontSize: 8)),
                        pw.Text(isArabic ? '${_money(prevDebt)} دج' : '${_money(prevDebt)} DA',
                            style: const pw.TextStyle(fontSize: 8)),
                      ],
                    ),
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(
                          isArabic ? 'الرصيد الجديد :' : 'NOUVEAU SOLDE :',
                          style: pw.TextStyle(
                            fontWeight: pw.FontWeight.bold,
                            fontSize: 9,
                          ),
                        ),
                        pw.Text(
                          isArabic ? '${_money(prevDebt + remaining)} دج' : '${_money(prevDebt + remaining)} DA',
                          style: pw.TextStyle(
                            fontWeight: pw.FontWeight.bold,
                            fontSize: 9,
                          ),
                        ),
                      ],
                    ),
                  ],

                  pw.Divider(borderStyle: pw.BorderStyle.dashed),

                  // ── Footer ──
                  pw.Center(
                    child: pw.Text(
                      isArabic ? 'شكراً لثقتكم بنا' : 'Merci pour votre confiance !',
                      style: const pw.TextStyle(fontSize: 8),
                    ),
                  ),
                  pw.Center(
                    child: pw.Text(
                      isArabic ? 'الهاتف: ${_bidiLtr("0666629473")}' : 'Tel: 0666629473',
                      style: const pw.TextStyle(fontSize: 8),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      );

      final printed = await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => pdf.save(),
        name:
        'Facture_${order.id.length > 4 ? order.id.substring(order.id.length - 4) : order.id}',
      );
      if (!printed) lastError = 'تم إلغاء الطباعة.';
      return printed;
    } catch (e) {
      debugPrint('❌ Desktop USB Printing Error: $e');
      lastError = 'خطأ أثناء الطباعة على الحاسوب.';
      return false;
    }
  }

  // ══════════════════════════════════════════════════════
  //  📦 طباعة وصل الشراء (مطابق لوصل المبيعات الفرنسي LTR)
  // ══════════════════════════════════════════════════════
  static List<int> _buildPurchaseEscPosReceipt({
    required Generator g,
    required PurchaseInvoice invoice,
    required String supplierName,
    required String supplierPhone,
    required double total,
    required double paid,
    required double prevDebt,
  }) {
    List<int> b = [];
    final date = invoice.date.isNotEmpty ? invoice.date : DateFormat('dd/MM/yyyy - HH:mm', 'en_US').format(DateTime.now());
    final id = _clean(invoice.id);
    final shortId = id.length > 6 ? id.substring(id.length - 6) : id;
    final name = _clean(supplierName);
    final phone = _clean(supplierPhone);
    final remaining = total - paid;
    const centerBold = PosStyles(align: PosAlign.center, bold: true);

    b += g.reset();

    b += _t(g, 'AL QANAA GROSSISTE', styles: const PosStyles(align: PosAlign.center, bold: true, height: PosTextSize.size2));
    b += _t(g, 'BON D\'ACHAT', styles: const PosStyles(align: PosAlign.center, bold: true, height: PosTextSize.size2));
    b += _t(g, _dash);

    b += _t(g, 'Date   : $date');
    b += _t(g, 'Achat  : #$shortId');
    b += _t(g, 'Fournisseur : ${name.isEmpty ? "-" : name}', styles: const PosStyles(bold: true));
    if (phone.isNotEmpty) b += _t(g, 'Tel         : $phone');
    b += _t(g, _dash);

    int idx = 1;
    for (final it in invoice.items) {
      final rawName = _clean(it['productName'] ?? 'Produit');
      final isCarton = it['isCarton'] == true;
      final isWeighed = it['isWeighed'] == true;
      final price = (it['purchasePrice'] as num? ?? it['price'] as num? ?? 0).toDouble();
      final unitsPerCarton = (it['unitsPerCarton'] as num? ?? 1).toInt();
      final qty = (it['quantity'] as num? ?? 0).toDouble();
      final totalItem = (it['total'] as num? ?? (qty * price)).toDouble();
      final type = isWeighed ? 'KG' : (isCarton ? 'Crt' : 'Unt');

      b += _t(g, '$idx. $rawName ($type)', styles: const PosStyles(bold: true, fontType: PosFontType.fontA));
      b += g.row([
        PosColumn(
          text: _ascii('   Qte: ${_fmtQty(qty, isWeighed: isWeighed)}'),
          width: 6,
          styles: const PosStyles(align: PosAlign.left, fontType: PosFontType.fontA),
        ),
        PosColumn(
          text: _ascii('${_money(totalItem)} DA'),
          width: 6,
          styles: const PosStyles(align: PosAlign.right, bold: true, fontType: PosFontType.fontA),
        ),
      ]);
      if (isCarton && unitsPerCarton > 1) {
        final piecePrice = price / unitsPerCarton;
        b += _t(g, '   Prix Crt: ${_money(price)} DA | Prix Pce: ${_money(piecePrice)} DA ($unitsPerCarton pcs)',
            styles: const PosStyles(fontType: PosFontType.fontB));
      }
      b += _t(g, '', styles: const PosStyles(fontType: PosFontType.fontA));
      idx++;
    }
    b += _t(g, _dash);

    b += _lr(g, 'TOTAL A PAYER :', '${_money(total)} DA', bold: true, big: false);
    b += _lr(g, 'Montant Verse :', '${_money(paid)} DA');
    if (remaining > 0) {
      b += _lr(g, 'Reste A Payer :', '${_money(remaining)} DA', bold: true);
    }

    final newSolde = prevDebt + remaining;
    if (prevDebt > 0 || newSolde > 0) {
      b += _t(g, '================================');
      b += _t(g, '  COMPTE FOURNISSEUR  ', styles: centerBold);
      b += _lr(g, 'Ancien Solde :', '${_money(prevDebt)} DA');
      b += _lr(g, 'NOUVEAU SOLDE :', '${_money(newSolde)} DA', bold: true);
      b += _t(g, '================================');
    } else {
      b += _t(g, _dash);
    }

    b += _t(g, '', styles: const PosStyles(fontType: PosFontType.fontA));
    b += _t(g, 'Signature :', styles: const PosStyles(align: PosAlign.left, bold: true));
    b += g.feed(3);
    b += _t(g, _dash);

    b += _t(g, 'Merci pour votre confiance !', styles: centerBold);
    b += _t(g, 'Tel: 0666629473', styles: const PosStyles(align: PosAlign.center));

    b += g.feed(3);
    b += g.cut();
    return b;
  }

  static Future<bool> printPurchaseReceipt({
    required PurchaseInvoice invoice,
    required String supplierName,
    required String supplierPhone,
    double? amountPaid,
    double? supplierDebtBalance,
  }) async {
    lastError = null;
    try {
      if (!await ensureConnected()) {
        lastError ??= 'الطابعة غير متصلة.';
        return false;
      }
      final profile = await CapabilityProfile.load();
      final g = Generator(PaperSize.mm58, profile);
      final bytes = _buildPurchaseEscPosReceipt(
        g: g,
        invoice: invoice,
        supplierName: supplierName,
        supplierPhone: supplierPhone,
        total: invoice.total,
        paid: amountPaid ?? invoice.paidAmount,
        prevDebt: supplierDebtBalance ?? 0,
      );
      final ok = await _sendWithRetry(bytes);
      return ok;
    } catch (e) {
      debugPrint('❌ printPurchaseReceipt error: $e');
      lastError ??= 'خطأ أثناء طباعة وصل الشراء.';
      return false;
    }
  }

  // ══════════════════════════════════════════════════════
  //  Printer test
  // ══════════════════════════════════════════════════════
  static Future<bool> printTest() async {
    lastError = null;
    if (isDesktop) {
      try {
        final pdf = pw.Document();
        pdf.addPage(
          pw.Page(
            pageFormat: const PdfPageFormat(
              80 * PdfPageFormat.mm,
              double.infinity,
              marginAll: 5 * PdfPageFormat.mm,
            ),
            build: (pw.Context context) {
              return pw.Directionality(
                textDirection: pw.TextDirection.ltr,
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    pw.Text(
                      'AL QANAA - TEST D\'IMPRESSION',
                      style: pw.TextStyle(
                        fontWeight: pw.FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                    pw.Divider(borderStyle: pw.BorderStyle.dashed),
                    pw.Text(
                      'Imprimante USB connectee avec succes !',
                      style: const pw.TextStyle(fontSize: 9),
                    ),
                    pw.SizedBox(height: 5),
                    pw.Text(
                      DateFormat('dd/MM/yyyy - HH:mm').format(DateTime.now()),
                      style: const pw.TextStyle(fontSize: 8),
                    ),
                    pw.Divider(borderStyle: pw.BorderStyle.dashed),
                  ],
                ),
              );
            },
          ),
        );
        await Printing.layoutPdf(
          onLayout: (format) async => pdf.save(),
          name: 'Test_Imprimante_AlQanaa',
        );
        return true;
      } catch (e) {
        debugPrint('❌ Desktop Test error: $e');
        return false;
      }
    }

    try {
      if (!await ensureConnected()) return false;
      final profile = await CapabilityProfile.load();
      final g = Generator(PaperSize.mm58, profile);
      List<int> b = [];
      b += g.reset();
      b += _t(g, _line1, styles: const PosStyles(align: PosAlign.center));
      b += _t(
        g,
        'AL QANAA TEST',
        styles: const PosStyles(
          align: PosAlign.center,
          bold: true,
          height: PosTextSize.size2,
          width: PosTextSize.size2,
        ),
      );
      b += _t(
        g,
        'Printer OK !',
        styles: const PosStyles(align: PosAlign.center, bold: true),
      );
      b += _t(
        g,
        '12 600 DA / 1 250 000 DA',
        styles: const PosStyles(align: PosAlign.center),
      );
      b += _t(
        g,
        DateFormat('dd/MM/yyyy - HH:mm', 'en_US').format(DateTime.now()),
        styles: const PosStyles(align: PosAlign.center),
      );
      b += _t(g, _line1, styles: const PosStyles(align: PosAlign.center));
      b += g.feed(3);
      b += g.cut();
      return await _sendWithRetry(b);
    } catch (e) {
      debugPrint('❌ Test error: $e');
      return false;
    }
  }
}
