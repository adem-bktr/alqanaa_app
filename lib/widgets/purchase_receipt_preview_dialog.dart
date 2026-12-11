import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../models/models.dart';
import '../services/printer_service.dart';

class PurchaseReceiptPreviewDialog extends StatefulWidget {
  final PurchaseInvoice invoice;
  final String supplierName;
  final String supplierPhone;
  final double? amountPaid;
  final double? supplierDebtBalance;

  const PurchaseReceiptPreviewDialog({
    super.key,
    required this.invoice,
    required this.supplierName,
    required this.supplierPhone,
    this.amountPaid,
    this.supplierDebtBalance,
  });

  static Future<bool?> show(
    BuildContext context, {
    required PurchaseInvoice invoice,
    required String supplierName,
    required String supplierPhone,
    double? amountPaid,
    double? supplierDebtBalance,
  }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PurchaseReceiptPreviewDialog(
        invoice: invoice,
        supplierName: supplierName,
        supplierPhone: supplierPhone,
        amountPaid: amountPaid,
        supplierDebtBalance: supplierDebtBalance,
      ),
    );
  }

  @override
  State<PurchaseReceiptPreviewDialog> createState() => _PurchaseReceiptPreviewDialogState();
}

class _PurchaseReceiptPreviewDialogState extends State<PurchaseReceiptPreviewDialog> {
  bool _isPrinting = false;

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
    return (isNeg ? '-' : '') + buf.toString();
  }

  String _fmtQty(num qty, {bool isWeighed = false}) {
    final d = qty.toDouble();
    String s;
    if (d == d.roundToDouble()) {
      s = d.toInt().toString();
    } else {
      s = d.toStringAsFixed(2).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
    }
    return isWeighed ? '$s KG' : s;
  }

  Future<void> _handlePrint() async {
    setState(() => _isPrinting = true);

    try {
      final success = await PrinterService.printPurchaseReceipt(
        invoice: widget.invoice,
        supplierName: widget.supplierName,
        supplierPhone: widget.supplierPhone,
        amountPaid: widget.amountPaid,
        supplierDebtBalance: widget.supplierDebtBalance,
      );

      if (!mounted) return;
      setState(() => _isPrinting = false);

      if (success) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('✅ تم إرسال وصل الشراء للطابعة بنجاح'),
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
                PrinterService.lastError ?? 'تعذر الاتصال بالطابعة. هل تريد حفظ الوصل وتخطي الطباعة؟'),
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
    final dateStr = widget.invoice.date.isNotEmpty
        ? widget.invoice.date
        : DateFormat('dd/MM/yyyy - HH:mm').format(DateTime.now());

    final total = widget.invoice.total;
    final paid = widget.amountPaid ?? widget.invoice.paidAmount;
    final remaining = total - paid;
    final prevDebt = widget.supplierDebtBalance ?? 0;
    final shortId = widget.invoice.shortId;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 440),
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // رأس النافذة
            Row(
              children: [
                const Icon(Icons.shopping_bag_outlined, color: Colors.blueAccent),
                const SizedBox(width: 8),
                const Text(
                  'معاينة وصل الشراء (Bon d\'achat)',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: _isPrinting ? null : () => Navigator.of(context).pop(false),
                ),
              ],
            ),
            const Divider(),
            const SizedBox(height: 8),

            // محاكاة ورقة وصل الشراء الفرنسية المطبوعة (LTR)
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
                    textDirection: TextDirection.ltr,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // العنوان
                        const Center(
                          child: Text(
                            'AL QANAA GROSSISTE',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              color: Colors.black,
                            ),
                          ),
                        ),
                        const Center(
                          child: Text(
                            'BON D\'ACHAT',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.black),
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Center(
                          child: Text(
                            '--------------------------------------------',
                            style: TextStyle(color: Colors.black, fontSize: 10, fontWeight: FontWeight.bold),
                          ),
                        ),

                        // معلومات الوصل والمورد
                        Text(
                          'Date   : $dateStr',
                          style: const TextStyle(fontSize: 11),
                        ),
                        Text(
                          'Achat  : #$shortId',
                          style: const TextStyle(fontSize: 11),
                        ),
                        Text(
                          'Fournisseur : ${widget.supplierName.isEmpty ? "-" : widget.supplierName}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (widget.supplierPhone.isNotEmpty)
                          Text(
                            'Tel    : ${widget.supplierPhone}',
                            style: const TextStyle(fontSize: 11),
                          ),

                        const SizedBox(height: 6),
                        const Center(
                          child: Text(
                            '--------------------------------------------',
                            style: TextStyle(color: Colors.grey, fontSize: 10),
                          ),
                        ),

                        // قائمة المنتجات
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: widget.invoice.items.asMap().entries.map((entry) {
                            final idx = entry.key + 1;
                            final data = entry.value;
                            final name = data['productName']?.toString() ?? 'Produit';
                            final qty = (data['quantity'] as num? ?? 0).toDouble();
                            final price = (data['purchasePrice'] as num? ?? data['price'] as num? ?? 0).toDouble();
                            final totalItem = (data['total'] as num? ?? (qty * price)).toDouble();
                            final unitsPerCarton = (data['unitsPerCarton'] as num? ?? 1).toInt();
                            final isCarton = data['isCarton'] == true;
                            final isWeighed = data['isWeighed'] == true;

                            final typeLabel = isWeighed ? 'KG' : (isCarton ? 'Crt' : 'Unt');
                            final piecePrice = (isCarton && unitsPerCarton > 1) ? price / unitsPerCarton : 0.0;

                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '$idx. $name ($typeLabel)',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 11.5,
                                      color: Colors.black,
                                    ),
                                  ),
                                  const SizedBox(height: 1),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        '   Qte: ${_fmtQty(qty, isWeighed: isWeighed)}',
                                        style: const TextStyle(
                                          fontSize: 10.5,
                                          color: Colors.black,
                                        ),
                                      ),
                                      Text(
                                        '${_money(totalItem)} DA',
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
                                      padding: const EdgeInsets.only(left: 12, top: 1),
                                      child: Text(
                                        '   Prix Crt: ${_money(price)} DA  •  Prix Pce: ${_money(piecePrice)} DA ($unitsPerCarton pcs)',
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
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text(
                                    'TOTAL A PAYER :',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w900,
                                      fontSize: 11.5,
                                      color: Colors.black,
                                      letterSpacing: 0.3,
                                    ),
                                  ),
                                  Text(
                                    '${_money(total)} DA',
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
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text('Montant Verse :',
                                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Colors.black)),
                                  Text('${_money(paid)} DA',
                                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Colors.black)),
                                ],
                              ),
                              if (remaining > 0) ...[
                                const SizedBox(height: 4),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text(
                                      'Reste A Payer :',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w900,
                                        fontSize: 12,
                                        color: Colors.black,
                                      ),
                                    ),
                                    Text(
                                      '${_money(remaining)} DA',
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

                        if (prevDebt > 0 || (prevDebt + remaining) > 0) ...[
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
                                const Center(
                                  child: Text(
                                    '=== COMPTE FOURNISSEUR ===',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w900,
                                      fontSize: 11,
                                      color: Colors.black,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                ),
                                const Divider(height: 10, thickness: 1.5, color: Colors.black),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text('Ancien Solde :',
                                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Colors.black)),
                                    Text('${_money(prevDebt)} DA',
                                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Colors.black)),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text(
                                      'NOUVEAU SOLDE :',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w900,
                                        fontSize: 13,
                                        color: Colors.black,
                                      ),
                                    ),
                                    Text(
                                      '${_money(prevDebt + remaining)} DA',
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

                        // مساحة فارغة للتوقيع اليدوي
                        const SizedBox(height: 16),
                        const Text(
                          'Signature :',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Colors.black,
                          ),
                        ),
                        const SizedBox(height: 36), // مساحة للتوقيع اليدوي

                        const Center(
                          child: Text(
                            '--------------------------------------------',
                            style: TextStyle(color: Colors.grey, fontSize: 10),
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Center(
                          child: Text(
                            'Merci pour votre confiance !',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Colors.black87,
                            ),
                          ),
                        ),
                        const Center(
                          child: Text(
                            'Tel: 0666629473',
                            style: TextStyle(fontSize: 10, color: Colors.grey),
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
