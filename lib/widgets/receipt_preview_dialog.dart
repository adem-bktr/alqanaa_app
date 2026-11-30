import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/models.dart';
import '../services/printer_service.dart';
import '../services/receipt_renderer.dart';

class ReceiptPreviewDialog extends StatefulWidget {
  final Order order;
  final String customerName;
  final String customerPhone;
  final double? amountPaid;
  final double? customerDebtBalance;

  const ReceiptPreviewDialog({
    super.key,
    required this.order,
    required this.customerName,
    required this.customerPhone,
    this.amountPaid,
    this.customerDebtBalance,
  });

  static Future<bool?> show(
      BuildContext context, {
        required Order order,
        required String customerName,
        required String customerPhone,
        double? amountPaid,
        double? customerDebtBalance,
      }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => ReceiptPreviewDialog(
        order: order,
        customerName: customerName,
        customerPhone: customerPhone,
        amountPaid: amountPaid,
        customerDebtBalance: customerDebtBalance,
      ),
    );
  }

  @override
  State<ReceiptPreviewDialog> createState() => _ReceiptPreviewDialogState();
}

class _ReceiptPreviewDialogState extends State<ReceiptPreviewDialog> {
  bool _isPrinting = false;
  String _selectedLanguage = 'ar';

  @override
  void initState() {
    super.initState();
    _loadLanguagePreference();
  }

  Future<void> _loadLanguagePreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lang = prefs.getString('receipt_language') ?? 'ar';
      if (mounted) setState(() => _selectedLanguage = lang);
    } catch (_) {}
  }

  Future<void> _setLanguage(String lang) async {
    setState(() => _selectedLanguage = lang);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('receipt_language', lang);
    } catch (_) {}
  }

  String _bidiLtr(Object? val) {
    final str = val?.toString() ?? '';
    if (str.isEmpty) return '';
    return '\u2066$str\u2069';
  }

  String _money(num value) {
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

  String _fmtQty(num qty, {bool isWeighed = false, bool isArabic = false}) {
    final d = qty.toDouble();
    String s;
    if (d == d.roundToDouble()) {
      s = d.toInt().toString();
    } else {
      s = d.toStringAsFixed(2).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
    }
    if (isWeighed) {
      return isArabic ? '${_bidiLtr(s)} كغ' : '$s KG';
    }
    return _bidiLtr(s);
  }

  Future<void> _handlePrint() async {
    setState(() => _isPrinting = true);

    try {
      final success = await PrinterService.printReceipt(
        order: widget.order,
        customerName: widget.customerName,
        customerPhone: widget.customerPhone,
        amountPaid: widget.amountPaid,
        customerDebtBalance: widget.customerDebtBalance,
        language: _selectedLanguage,
      );

      if (!mounted) return;
      setState(() => _isPrinting = false);

      if (success) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('✅ تم إرسال الوصل للطابعة بنجاح'),
            backgroundColor: Colors.green,
            behavior: SnackBarBehavior.floating,
          ),
        );
        Navigator.of(context).pop(true);
      } else {
        final saveAnyway = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: const Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: Colors.orange),
                SizedBox(width: 8),
                Text('الطابعة غير متصلة'),
              ],
            ),
            content: Text(
                PrinterService.lastError ?? 'تعذر الاتصال بالطابعة. هل تريد حفظ الطلب وتخطي الطباعة؟'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('إلغاء'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2E7D32),
                  foregroundColor: Colors.white,
                ),
                child: const Text('حفظ بدون طباعة'),
              ),
            ],
          ),
        );

        if (saveAnyway == true && mounted) {
          Navigator.of(context).pop(true);
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isPrinting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('❌ خطأ في الطباعة: $e'),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isArabic = _selectedLanguage == 'ar';
    final dateStr = DateFormat('dd/MM/yyyy - HH:mm').format(DateTime.now());
    final total = widget.order.total > 0
        ? widget.order.total
        : widget.order.items.fold<double>(
        0,
            (sum, item) =>
        sum +
            ((item['price'] as num? ?? 0) * (item['quantity'] as num? ?? 0)));

    final paid = widget.amountPaid ?? widget.order.paidAmount;
    final remaining = total - paid;
    final prevDebt = widget.customerDebtBalance ?? 0;
    final shortId = widget.order.id.length > 6
        ? widget.order.id.substring(widget.order.id.length - 6)
        : widget.order.id;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 440),
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // رأس النافذة + تبديل اللغة
            Row(
              children: [
                const Icon(Icons.receipt_long_rounded, color: Colors.blueAccent),
                const SizedBox(width: 8),
                const Text(
                  'معاينة الوصل',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                // تبديل لغة الوصل (العربية / الفرنسية)
                Container(
                  height: 32,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade200,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      InkWell(
                        onTap: _isPrinting ? null : () => _setLanguage('ar'),
                        borderRadius: BorderRadius.circular(6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: isArabic ? const Color(0xFF2E7D32) : Colors.transparent,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'العربية',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: isArabic ? Colors.white : Colors.black87,
                            ),
                          ),
                        ),
                      ),
                      InkWell(
                        onTap: _isPrinting ? null : () => _setLanguage('fr'),
                        borderRadius: BorderRadius.circular(6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: !isArabic ? const Color(0xFF2E7D32) : Colors.transparent,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'Français',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: !isArabic ? Colors.white : Colors.black87,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: _isPrinting
                      ? null
                      : () => Navigator.of(context).pop(false),
                ),
              ],
            ),
            const Divider(),
            const SizedBox(height: 8),

            // محاكاة الورقة الحرارية المطبوعة
            Flexible(
              child: SingleChildScrollView(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.grey.shade300),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.05),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Directionality(
                    textDirection: isArabic ? TextDirection.rtl : TextDirection.ltr,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // العنوان
                        Center(
                          child: Text(
                            isArabic ? 'مستودع القناعة' : 'AL QANAA GROSSISTE',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              color: Colors.black,
                            ),
                          ),
                        ),
                        Center(
                          child: Text(
                            isArabic ? 'بيع المواد الغذائية بالجملة' : 'Vente de produits alimentaires',
                            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.black),
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Center(
                          child: Text(
                            '--------------------------------------------',
                            style: TextStyle(color: Colors.black, fontSize: 10, fontWeight: FontWeight.bold),
                          ),
                        ),

                        // معلومات الوصل والزبون
                        Text(
                          isArabic ? 'التاريخ    : ${_bidiLtr(dateStr)}' : 'Date   : $dateStr',
                          style: const TextStyle(fontSize: 11),
                        ),
                        Text(
                          isArabic ? 'رقم الطلب : ${_bidiLtr('#$shortId')}' : 'Order  : #$shortId',
                          style: const TextStyle(fontSize: 11),
                        ),
                        Text(
                          isArabic
                              ? 'اسم الزبون : ${widget.customerName.isEmpty ? "-" : widget.customerName}'
                              : 'Client : ${widget.customerName.isEmpty ? "-" : widget.customerName}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (widget.customerPhone.isNotEmpty)
                          Text(
                            isArabic ? 'الهاتف    : ${_bidiLtr(widget.customerPhone)}' : 'Tel    : ${widget.customerPhone}',
                            style: const TextStyle(fontSize: 11),
                          ),

                        const SizedBox(height: 6),
                        const Center(
                          child: Text(
                            '--------------------------------------------',
                            style: TextStyle(color: Colors.grey, fontSize: 10),
                          ),
                        ),

                        // قائمة المنتجات (مجمعة)
                        Builder(
                          builder: (context) {
                            final Map<String, Map<String, dynamic>> grouped = {};
                            for (final it in widget.order.items) {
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
                                grouped[key]!['total'] = (grouped[key]!['total'] as double) + (qty * price);
                                if (flavor.isNotEmpty) {
                                  final flavors = grouped[key]!['flavors'] as List<String>;
                                  flavors.add('$flavor (${_fmtQty(qty, isWeighed: isWeighed, isArabic: isArabic)})');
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
                                      ? ['$flavor (${_fmtQty(qty, isWeighed: isWeighed, isArabic: isArabic)})']
                                      : <String>[],
                                };
                              }
                            }

                            final groupedList = grouped.values.toList();

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: groupedList.asMap().entries.map((entry) {
                                final idx = entry.key + 1;
                                final data = entry.value;
                                final name = data['productName'] as String;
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

                                final piecePrice = (isCarton && unitsPerCarton > 1) ? price / unitsPerCarton : 0.0;

                                return Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 2),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        isArabic ? '${_bidiLtr("$idx.")} $name ($typeLabel)' : '$idx. $name ($typeLabel)',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 11.5,
                                          color: Colors.black,
                                        ),
                                      ),
                                      const SizedBox(height: 1),
                                      Row(
                                        mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                            isArabic
                                                ? '   الكمية: ${_fmtQty(qty, isWeighed: isWeighed, isArabic: true)}'
                                                : '   Qte: ${_fmtQty(qty, isWeighed: isWeighed)}',
                                            style: const TextStyle(
                                              fontSize: 10.5,
                                              color: Colors.black,
                                            ),
                                          ),
                                          Text(
                                            isArabic
                                                ? '${_money(totalItem)} دج'
                                                : '${_money(totalItem)} DA',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 11.5,
                                              color: Colors.black,
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (isCarton && unitsPerCarton > 1)
                                        Padding(
                                          padding: EdgeInsets.only(
                                            right: isArabic ? 12 : 0,
                                            left: isArabic ? 0 : 12,
                                            top: 1,
                                          ),
                                          child: Text(
                                            isArabic
                                                ? '   سعر الكرتون: ${_money(price)} دج  •  سعر الحبة: ${_money(piecePrice)} دج (${_bidiLtr(unitsPerCarton)} حبة)'
                                                : '   Prix Crt: ${_money(price)} DA  •  Prix Pce: ${_money(piecePrice)} DA ($unitsPerCarton pcs)',
                                            style: const TextStyle(
                                              fontSize: 9.5,
                                              color: Colors.black,
                                              fontStyle: FontStyle.italic,
                                            ),
                                          ),
                                        ),
                                      if (flavorsList.isNotEmpty)
                                        Padding(
                                          padding: EdgeInsets.only(
                                            right: isArabic ? 12 : 0,
                                            left: isArabic ? 0 : 12,
                                            top: 1,
                                          ),
                                          child: Text(
                                            isArabic
                                                ? '   النكهات: ${flavorsList.join(", ")}'
                                                : '   Aromes: ${flavorsList.join(", ")}',
                                            style: const TextStyle(
                                              fontSize: 9.5,
                                              color: Colors.black,
                                              fontStyle: FontStyle.italic,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                );
                              }).toList(),
                            );
                          },
                        ),

                        const SizedBox(height: 4),
                        const Center(
                          child: Text(
                            '--------------------------------------------',
                            style: TextStyle(color: Colors.black, fontSize: 10, fontWeight: FontWeight.bold),
                          ),
                        ),

                        // الحسابات والإجماليات
                        Container(
                          padding: const EdgeInsets.all(9),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: Colors.black, width: 2.0),
                          ),
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment:
                                MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    isArabic ? 'إجمالي الفاتورة :' : 'TOTAL A PAYER :',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w900,
                                      fontSize: 11.5,
                                      color: Colors.black,
                                      letterSpacing: 0.3,
                                    ),
                                  ),
                                  Text(
                                    isArabic ? '${_money(total)} دج' : '${_money(total)} DA',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w900,
                                      fontSize: 11.5,
                                      color: Colors.black,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 5),
                              Row(
                                mainAxisAlignment:
                                MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(isArabic ? 'المبلغ المدفوع :' : 'Montant Verse :',
                                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Colors.black)),
                                  Text(isArabic ? '${_money(paid)} دج' : '${_money(paid)} DA',
                                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Colors.black)),
                                ],
                              ),
                              if (remaining > 0) ...[
                                const SizedBox(height: 4),
                                Row(
                                  mainAxisAlignment:
                                  MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      isArabic ? 'المتبقي من الفاتورة :' : 'Reste Facture :',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w900,
                                        fontSize: 12,
                                        color: Colors.black,
                                      ),
                                    ),
                                    Text(
                                      isArabic ? '${_money(remaining)} دج' : '${_money(remaining)} DA',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w900,
                                        fontSize: 13,
                                        color: Colors.black,
                                      ),
                                    ),
                                  ],
                                ),
                              ] else if (remaining < 0) ...[
                                const SizedBox(height: 4),
                                Row(
                                  mainAxisAlignment:
                                  MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      isArabic
                                          ? (prevDebt > 0 ? 'مخصوم من الرصيد :' : 'المسترجع (الباقي) :')
                                          : (prevDebt > 0 ? 'Déduit du solde :' : 'Rendu (Monnaie) :'),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w900,
                                        fontSize: 12,
                                        color: Colors.black,
                                      ),
                                    ),
                                    Text(
                                      isArabic ? '${_money(-remaining)} دج' : '${_money(-remaining)} DA',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w900,
                                        fontSize: 13,
                                        color: Colors.black,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),

                        if (prevDebt > 0 || (prevDebt + remaining) > 0 || ((prevDebt + remaining) < 0 && widget.customerDebtBalance != null)) ...[
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: Colors.black, width: 2.2),
                            ),
                            child: Column(
                              children: [
                                Center(
                                  child: Text(
                                    isArabic ? '=== حساب الزبون ===' : '=== COMPTE CLIENT ===',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w900,
                                      fontSize: 11,
                                      color: Colors.black,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                ),
                                const Divider(height: 10, thickness: 1.5, color: Colors.black),
                                Row(
                                  mainAxisAlignment:
                                  MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(isArabic ? 'الرصيد السابق :' : 'Ancien Solde :',
                                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Colors.black)),
                                    Text(isArabic ? '${_money(prevDebt)} دج' : '${_money(prevDebt)} DA',
                                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Colors.black)),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  mainAxisAlignment:
                                  MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      isArabic ? 'الرصيد الجديد :' : 'NOUVEAU SOLDE :',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w900,
                                        fontSize: 13,
                                        color: Colors.black,
                                      ),
                                    ),
                                    Text(
                                      isArabic ? '${_money(prevDebt + remaining)} دج' : '${_money(prevDebt + remaining)} DA',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w900,
                                        fontSize: 14,
                                        color: Colors.black,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],

                        const SizedBox(height: 6),
                        const Center(
                          child: Text(
                            '--------------------------------------------',
                            style: TextStyle(color: Colors.grey, fontSize: 10),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Center(
                          child: Text(
                            isArabic ? 'شكراً لثقتكم بنا' : 'Merci pour votre confiance !',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Colors.black87,
                            ),
                          ),
                        ),
                        Center(
                          child: Text(
                            isArabic ? 'الهاتف: ${_bidiLtr("0666629473")}' : 'Tel: 0666629473',
                            style: const TextStyle(fontSize: 10, color: Colors.grey),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            const SizedBox(height: 16),

            // أزرار التحكم
            Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _isPrinting
                            ? null
                            : () => Navigator.of(context).pop(false),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text('إلغاء'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _isPrinting
                            ? null
                            : () => Navigator.of(context).pop(true),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          foregroundColor: const Color(0xFF2E7D32),
                          side: const BorderSide(color: Color(0xFF2E7D32)),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        icon: const Icon(Icons.save_outlined, size: 18),
                        label: const Text('حفظ بدون طباعة'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: _isPrinting ? null : _handlePrint,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.blueAccent,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: _isPrinting
                        ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                        : const Icon(Icons.print_rounded),
                    label: Text(
                      _isPrinting ? 'جاري الطباعة...' : 'طباعة وتأكيد',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
