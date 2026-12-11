import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../models/models.dart';
import '../services/data_service.dart';
import '../widgets/purchase_receipt_preview_dialog.dart';

class CreatePurchaseInvoiceScreen extends StatefulWidget {
  final SupplierModel? initialSupplier;

  const CreatePurchaseInvoiceScreen({super.key, this.initialSupplier});

  @override
  State<CreatePurchaseInvoiceScreen> createState() => _CreatePurchaseInvoiceScreenState();
}

class _CreatePurchaseInvoiceScreenState extends State<CreatePurchaseInvoiceScreen> {
  final _formKey = GlobalKey<FormState>();

  List<SupplierModel> _suppliers = [];
  SupplierModel? _selectedSupplier;
  bool _isLoadingSuppliers = true;

  final List<Map<String, dynamic>> _invoiceItems = [];
  final TextEditingController _paidController = TextEditingController(text: '0');
  final TextEditingController _notesController = TextEditingController();

  List<Product> _allProducts = [];
  List<Brand> _allBrands = [];
  bool _isLoadingProducts = true;

  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _paidController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _isLoadingSuppliers = true);
    try {
      final sups = await DataService.getSuppliers();
      final prods = await DataService.getAllProducts();
      final brands = await DataService.getBrands();

      if (mounted) {
        setState(() {
          _suppliers = sups;
          _allProducts = prods;
          _allBrands = brands;
          _isLoadingSuppliers = false;
          _isLoadingProducts = false;

          if (widget.initialSupplier != null) {
            final match = sups.where((s) => s.id == widget.initialSupplier!.id).firstOrNull;
            _selectedSupplier = match ?? widget.initialSupplier;
          } else if (sups.isNotEmpty) {
            _selectedSupplier = sups.first;
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoadingSuppliers = false;
          _isLoadingProducts = false;
        });
      }
    }
  }

  double get _totalInvoice {
    return _invoiceItems.fold(0.0, (sum, item) {
      final qty = (item['quantity'] as num? ?? 0).toDouble();
      final price = (item['purchasePrice'] as num? ?? 0).toDouble();
      return sum + (qty * price);
    });
  }

  double get _paidAmount {
    return double.tryParse(_paidController.text.trim()) ?? 0.0;
  }

  double get _remainingAmount {
    final rem = _totalInvoice - _paidAmount;
    return rem > 0 ? rem : 0.0;
  }

  Brand? _getBrandById(String brandId) {
    if (brandId.isEmpty) return null;
    return _allBrands.where((b) => b.id == brandId).firstOrNull;
  }

  void _showAddSupplierDialog() {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    final key = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إضافة مورد جديد', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Form(
          key: key,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'اسم المورد *', icon: Icon(Icons.person)),
                validator: (v) => (v == null || v.trim().isEmpty) ? 'يرجى إدخال اسم المورد' : null,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: phoneCtrl,
                decoration: const InputDecoration(labelText: 'رقم الهاتف', icon: Icon(Icons.phone)),
                keyboardType: TextInputType.phone,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: notesCtrl,
                decoration: const InputDecoration(labelText: 'ملاحظات', icon: Icon(Icons.note)),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2E7D32), foregroundColor: Colors.white),
            onPressed: () async {
              if (!key.currentState!.validate()) return;
              final newSup = SupplierModel(
                id: DateTime.now().millisecondsSinceEpoch.toString(),
                name: nameCtrl.text.trim(),
                phone: phoneCtrl.text.trim(),
                notes: notesCtrl.text.trim(),
                createdAt: DateTime.now(),
              );
              await DataService.saveSupplier(newSup);
              if (ctx.mounted) Navigator.pop(ctx);
              await _loadData();
              setState(() {
                _selectedSupplier = _suppliers.where((s) => s.id == newSup.id).firstOrNull ?? newSup;
              });
            },
            child: const Text('إضافة'),
          ),
        ],
      ),
    );
  }

  void _openProductPickerModal() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        return _ProductPickerSheet(
          products: _allProducts,
          brands: _allBrands,
          onProductSelected: (Product product) {
            Navigator.pop(ctx);
            // البحث إذا كان المنتج موجود مسبقاً بحسب productId
            final existingIdx = _invoiceItems.indexWhere((it) => it['productId'] == product.id);
            if (existingIdx != -1) {
              _showExistingProductOptionDialog(product, existingIdx);
            } else {
              _showConfigureProductItemDialog(product);
            }
          },
        );
      },
    );
  }

  void _showExistingProductOptionDialog(Product product, int existingIndex) {
    final existingItem = _invoiceItems[existingIndex];
    final currentQty = (existingItem['quantity'] as num).toDouble();
    final currentPrice = (existingItem['purchasePrice'] as num).toDouble();
    final isCarton = existingItem['isCarton'] == true;
    final isWeighed = existingItem['isWeighed'] == true;
    final unitStr = isWeighed ? 'كغ' : (isCarton ? 'كرتون' : 'حبة');

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('المنتج موجود مسبقاً بالوصل', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('المنتج «${product.arabicName.isNotEmpty ? product.arabicName : product.name}» مضاف مسبقاً بالوصل.'),
            const SizedBox(height: 8),
            Text('الكمية الحالية: $currentQty $unitStr | بسعر: ${currentPrice.toStringAsFixed(2)} دج',
                style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF2E7D32))),
            const SizedBox(height: 12),
            const Text('يرجى اختيار الإجراء المطلوب:'),
          ],
        ),
        actions: [
          OutlinedButton(
            onPressed: () {
              Navigator.pop(ctx);
              _showConfigureProductItemDialog(product, editIndex: existingIndex);
            },
            child: const Text('تعديل السطر الحالي'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2E7D32), foregroundColor: Colors.white),
            onPressed: () {
              Navigator.pop(ctx);
              _showAddQuantityToExistingDialog(product, existingIndex);
            },
            child: const Text('إضافة كمية إلى السطر'),
          ),
        ],
      ),
    );
  }

  void _showAddQuantityToExistingDialog(Product product, int existingIndex) {
    final existingItem = _invoiceItems[existingIndex];
    final currentQty = (existingItem['quantity'] as num).toDouble();
    final currentPrice = (existingItem['purchasePrice'] as num).toDouble();
    final isCarton = existingItem['isCarton'] == true;
    final isWeighed = existingItem['isWeighed'] == true;
    final unitStr = isWeighed ? 'كغ' : (isCarton ? 'كرتون' : 'حبة');

    final addQtyCtrl = TextEditingController(text: '1');
    final addPriceCtrl = TextEditingController(text: currentPrice.toString());
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('إضافة كمية إلى «${product.arabicName.isNotEmpty ? product.arabicName : product.name}»'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('الكمية الحالية المسجلة بالوصل: $currentQty $unitStr',
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              TextFormField(
                controller: addQtyCtrl,
                decoration: InputDecoration(
                  labelText: 'الكمية الإضافية المراد إضافتها ($unitStr)',
                  border: const OutlineInputBorder(),
                  suffixText: unitStr,
                ),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                validator: (v) {
                  final numVal = double.tryParse(v ?? '');
                  if (numVal == null || numVal <= 0) return 'يرجى إدخال كمية صحيحة أكبر من الصفر';
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: addPriceCtrl,
                decoration: const InputDecoration(
                  labelText: 'سعر الشراء المعتمد لهذه الإضافة (دج)',
                  border: OutlineInputBorder(),
                  suffixText: 'دج',
                ),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                validator: (v) {
                  final numVal = double.tryParse(v ?? '');
                  if (numVal == null || numVal < 0) return 'ادخل سعر شراء صحيح';
                  return null;
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2E7D32), foregroundColor: Colors.white),
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              final addQty = double.parse(addQtyCtrl.text.trim());
              final newPrice = double.parse(addPriceCtrl.text.trim());

              if ((newPrice - currentPrice).abs() > 0.01) {
                Navigator.pop(ctx);
                _showPriceMismatchConfirmationDialog(
                  product: product,
                  existingIndex: existingIndex,
                  additionalQty: addQty,
                  oldPrice: currentPrice,
                  newPrice: newPrice,
                );
              } else {
                final newQty = currentQty + addQty;
                setState(() {
                  _invoiceItems[existingIndex]['quantity'] = newQty;
                  _invoiceItems[existingIndex]['total'] = newQty * currentPrice;
                });
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('✅ تمت إضافة $addQty $unitStr إلى السطر الحالي (المجموع الجديد: $newQty $unitStr)'),
                    backgroundColor: Colors.green,
                  ),
                );
              }
            },
            child: const Text('تأكيد الإضافة'),
          ),
        ],
      ),
    );
  }

  void _showPriceMismatchConfirmationDialog({
    required Product product,
    required int existingIndex,
    required double additionalQty,
    required double oldPrice,
    required double newPrice,
  }) {
    final existingItem = _invoiceItems[existingIndex];
    final currentQty = (existingItem['quantity'] as num).toDouble();
    final isCarton = existingItem['isCarton'] == true;
    final isWeighed = existingItem['isWeighed'] == true;
    final unitStr = isWeighed ? 'كغ' : (isCarton ? 'كرتون' : 'حبة');

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('اختلاف سعر الشراء', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.orange)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('سعر الشراء الجديد (${newPrice.toStringAsFixed(2)} دج) يختلف عن السعر الحالي المسجل بالوصل (${oldPrice.toStringAsFixed(2)} دج).'),
            const SizedBox(height: 10),
            const Text('ملاحظة: السعر المسجل بصفحة المنتج الكتالوج لن يتغير.'),
            const SizedBox(height: 12),
            const Text('كيف تريد اعتماد السعر للوصل؟', style: TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              final newQty = currentQty + additionalQty;
              setState(() {
                _invoiceItems[existingIndex]['quantity'] = newQty;
                _invoiceItems[existingIndex]['total'] = newQty * oldPrice;
              });
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('✅ تمت إضافة $additionalQty $unitStr بالاحتفاظ بالسعر السابق (${oldPrice.toStringAsFixed(2)} دج)'),
                  backgroundColor: Colors.green,
                ),
              );
            },
            child: Text('الاحتفاظ بالسعر السابق (${oldPrice.toStringAsFixed(2)} دج)'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2E7D32), foregroundColor: Colors.white),
            onPressed: () {
              final newQty = currentQty + additionalQty;
              setState(() {
                _invoiceItems[existingIndex]['quantity'] = newQty;
                _invoiceItems[existingIndex]['purchasePrice'] = newPrice;
                _invoiceItems[existingIndex]['price'] = newPrice;
                _invoiceItems[existingIndex]['total'] = newQty * newPrice;
              });
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('✅ تم تحديث السعر للوصل إلى (${newPrice.toStringAsFixed(2)} دج) وإضافة الكمية بنجاح'),
                  backgroundColor: Colors.green,
                ),
              );
            },
            child: Text('تحديث للسعر الجديد (${newPrice.toStringAsFixed(2)} دج)'),
          ),
        ],
      ),
    );
  }

  void _showConfigureProductItemDialog(Product product, {int? editIndex}) {
    final isEdit = editIndex != null;
    final existingItem = isEdit ? _invoiceItems[editIndex] : null;

    final initialQty = isEdit
        ? (existingItem!['quantity'] as num).toDouble()
        : 1.0;

    bool isCarton = isEdit
        ? (existingItem!['isCarton'] == true)
        : (!product.isWeighed && product.canSellCarton);

    // حساب سعر الشراء الأولي الصحيح بحسب الوحدة المختارة (كرتون vs حبة)
    double basePiecePrice = product.purchasePrice > 0 ? product.purchasePrice : product.priceUnitNormal;
    if (basePiecePrice <= 0 && product.priceCartonNormal > 0 && product.unitsPerCarton > 0) {
      basePiecePrice = product.priceCartonNormal / product.unitsPerCarton;
    }

    double calculatedInitialPrice;
    if (isEdit) {
      calculatedInitialPrice = (existingItem!['purchasePrice'] as num).toDouble();
    } else {
      calculatedInitialPrice = (isCarton && product.unitsPerCarton > 0)
          ? basePiecePrice * product.unitsPerCarton
          : basePiecePrice;
    }

    final qtyCtrl = TextEditingController(text: initialQty.toString());
    final priceCtrl = TextEditingController(
      text: calculatedInitialPrice > 0
          ? calculatedInitialPrice.toStringAsFixed(calculatedInitialPrice == calculatedInitialPrice.roundToDouble() ? 0 : 2)
          : '0',
    );
    final itemFormKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Row(
                children: [
                  const Icon(Icons.inventory_2_outlined, color: Color(0xFF2E7D32)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      product.arabicName.isNotEmpty ? product.arabicName : product.name,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              content: Form(
                key: itemFormKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!product.isWeighed && product.canSellCarton && product.canSellUnit) ...[
                      Row(
                        children: [
                          const Text('الوحدة: ', style: TextStyle(fontWeight: FontWeight.bold)),
                          const SizedBox(width: 10),
                          ChoiceChip(
                            label: const Text('كرتون'),
                            selected: isCarton,
                            onSelected: (sel) {
                              if (sel && !isCarton) {
                                if (product.unitsPerCarton <= 0) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('بيانات الكرتون غير صالحة لهذا المنتج'), backgroundColor: Colors.red),
                                  );
                                  return;
                                }
                                setDialogState(() {
                                  isCarton = true;
                                  final currentP = double.tryParse(priceCtrl.text.trim()) ?? 0.0;
                                  if (currentP > 0 && product.unitsPerCarton > 0) {
                                    final cartonP = currentP * product.unitsPerCarton;
                                    priceCtrl.text = cartonP.toStringAsFixed(cartonP == cartonP.roundToDouble() ? 0 : 2);
                                  }
                                });
                              }
                            },
                          ),
                          const SizedBox(width: 8),
                          ChoiceChip(
                            label: const Text('حبة'),
                            selected: !isCarton,
                            onSelected: (sel) {
                              if (sel && isCarton) {
                                if (product.unitsPerCarton <= 0) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('بيانات الكرتون غير صالحة لهذا المنتج'), backgroundColor: Colors.red),
                                  );
                                  return;
                                }
                                setDialogState(() {
                                  isCarton = false;
                                  final currentP = double.tryParse(priceCtrl.text.trim()) ?? 0.0;
                                  if (currentP > 0 && product.unitsPerCarton > 0) {
                                    final pieceP = currentP / product.unitsPerCarton;
                                    priceCtrl.text = pieceP.toStringAsFixed(pieceP == pieceP.roundToDouble() ? 0 : 4);
                                  }
                                });
                              }
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],
                    TextFormField(
                      controller: qtyCtrl,
                      decoration: InputDecoration(
                        labelText: product.isWeighed
                            ? 'الكمية (بالكيلوغرام)'
                            : (isCarton ? 'عدد الكراتين' : 'عدد الحبات'),
                        border: const OutlineInputBorder(),
                        suffixText: product.isWeighed ? 'كغ' : (isCarton ? 'كرتون' : 'حبة'),
                      ),
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      validator: (v) {
                        final numVal = double.tryParse(v ?? '');
                        if (numVal == null || numVal <= 0) return 'ادخل كمية صحيحة أكبر من الصفر';
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: priceCtrl,
                      decoration: InputDecoration(
                        labelText: product.isWeighed
                            ? 'سعر شراء الكيلوغرام (دج)'
                            : (isCarton ? 'سعر شراء الكرتون (دج)' : 'سعر شراء القطعة (دج)'),
                        border: const OutlineInputBorder(),
                        suffixText: 'دج',
                      ),
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      validator: (v) {
                        final numVal = double.tryParse(v ?? '');
                        if (numVal == null || numVal < 0) return 'ادخل سعر شراء صحيح';
                        return null;
                      },
                    ),
                    if (product.unitsPerCarton > 1 && isCarton) ...[
                      const SizedBox(height: 8),
                      Text(
                        'الكرتون يحتوي على ${product.unitsPerCarton} حبة',
                        style: const TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogCtx),
                  child: const Text('إلغاء'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2E7D32),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () {
                    if (!itemFormKey.currentState!.validate()) return;
                    final qty = double.parse(qtyCtrl.text.trim());
                    final price = double.parse(priceCtrl.text.trim());

                    final itemData = {
                      'productId': product.id,
                      'productName': product.name,
                      'arabicName': product.arabicName,
                      'quantity': qty,
                      'purchasePrice': price,
                      'price': price,
                      'total': qty * price,
                      'isCarton': isCarton,
                      'isWeighed': product.isWeighed,
                      'unitsPerCarton': product.unitsPerCarton,
                    };

                    setState(() {
                      if (isEdit) {
                        _invoiceItems[editIndex] = itemData;
                      } else {
                        // فحص مزدوج لمنع تكرار productId
                        final existingIndex = _invoiceItems.indexWhere((it) => it['productId'] == product.id);
                        if (existingIndex != -1) {
                          _invoiceItems[existingIndex] = itemData;
                        } else {
                          _invoiceItems.add(itemData);
                        }
                      }
                    });

                    Navigator.pop(dialogCtx);
                  },
                  child: Text(isEdit ? 'حفظ التعديل' : 'إضافة إلى الوصل'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _saveInvoice() async {
    if (_selectedSupplier == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يرجى اختيار المورد أولاً'), backgroundColor: Colors.red),
      );
      return;
    }

    if (_invoiceItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يرجى إضافة منتج واحد على الأقل إلى وصل الشراء'), backgroundColor: Colors.red),
      );
      return;
    }

    // فحص الحسابات والبيانات المالية قبل الحفظ
    if (_paidAmount < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('المبلغ المدفوع لا يمكن أن يكون سالباً'), backgroundColor: Colors.red),
      );
      return;
    }

    if (_paidAmount > (_totalInvoice + 0.01)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('المبلغ المدفوع (${_paidAmount.toStringAsFixed(2)} دج) أكبر من إجمالي الوصل (${_totalInvoice.toStringAsFixed(2)} دج)'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    if (_totalInvoice.isNaN || _totalInvoice.isInfinite || _paidAmount.isNaN || _paidAmount.isInfinite) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('القيم المالية المدخلة غير صالحة'), backgroundColor: Colors.red),
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      final now = DateTime.now();
      final invoiceId = now.millisecondsSinceEpoch.toString();
      final invoiceNum = 'ACH-${DateFormat('yyyyMMdd-HHmmss').format(now)}-${(now.microsecondsSinceEpoch % 1000).toString().padLeft(3, "0")}';

      final invoice = PurchaseInvoice(
        id: invoiceId,
        invoiceNumber: invoiceNum,
        supplierId: _selectedSupplier!.id,
        supplierName: _selectedSupplier!.name,
        supplierPhone: _selectedSupplier!.phone,
        date: DateFormat('dd/MM/yyyy - HH:mm').format(now),
        items: List.from(_invoiceItems),
        total: _totalInvoice,
        paidAmount: _paidAmount,
        remainingAmount: _remainingAmount,
        notes: _notesController.text.trim(),
        createdAt: now,
      );

      await DataService.savePurchaseInvoice(invoice);

      if (!mounted) return;
      setState(() => _isSaving = false);

      // عرض معاينة وتأكيد طباعة الوصل
      final printedOrDone = await PurchaseReceiptPreviewDialog.show(
        context,
        invoice: invoice,
        supplierName: _selectedSupplier!.name,
        supplierPhone: _selectedSupplier!.phone,
        amountPaid: _paidAmount,
        supplierDebtBalance: _selectedSupplier!.totalRemaining,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('✅ تم حفظ وصل الشراء وتحديث المخزون بنجاح'),
            backgroundColor: Colors.green,
          ),
        );
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('❌ خطأ أثناء حفظ وصل الشراء: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: const Text('إنشاء وصل شراء جديد', style: TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: const Color(0xFF2E7D32),
        foregroundColor: Colors.white,
      ),
      body: _isLoadingSuppliers || _isLoadingProducts
          ? const Center(child: CircularProgressIndicator())
          : Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // بطاقة اختيار المورد
                  Card(
                    elevation: 2,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Row(
                                children: [
                                  Icon(Icons.person_pin_rounded, color: Color(0xFF2E7D32)),
                                  SizedBox(width: 8),
                                  Text('بيانات المورد', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                                ],
                              ),
                              TextButton.icon(
                                onPressed: _showAddSupplierDialog,
                                icon: const Icon(Icons.add, size: 18),
                                label: const Text('مورد جديد'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          DropdownButtonFormField<SupplierModel>(
                            value: _selectedSupplier,
                            decoration: const InputDecoration(
                              labelText: 'اختر المورد *',
                              border: OutlineInputBorder(),
                              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                            ),
                            items: _suppliers.map((s) {
                              return DropdownMenuItem<SupplierModel>(
                                value: s,
                                child: Text('${s.name} ${s.phone.isNotEmpty ? "(${s.phone})" : ""}'),
                              );
                            }).toList(),
                            onChanged: (val) {
                              setState(() => _selectedSupplier = val);
                            },
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 16),

                  // بطاقة المنتجات المضافة
                  Card(
                    elevation: 2,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Row(
                                children: [
                                  Icon(Icons.shopping_cart_outlined, color: Color(0xFF2E7D32)),
                                  SizedBox(width: 8),
                                  Text('منتجات الوصل', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                                ],
                              ),
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF2E7D32),
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                                onPressed: _openProductPickerModal,
                                icon: const Icon(Icons.add_shopping_cart, size: 18),
                                label: const Text('إضافة منتج'),
                              ),
                            ],
                          ),
                          const Divider(height: 24),

                          if (_invoiceItems.isEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(vertical: 32),
                              alignment: Alignment.center,
                              child: Column(
                                children: [
                                  Icon(Icons.inventory_2_outlined, size: 48, color: Colors.grey.shade400),
                                  const SizedBox(height: 8),
                                  const Text('لم يتم إضافة منتجات بعد. انقر على «إضافة منتج» للاختيار من المخزن.',
                                      style: TextStyle(color: Colors.grey), textAlign: TextAlign.center),
                                ],
                              ),
                            )
                          else
                            ListView.separated(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              itemCount: _invoiceItems.length,
                              separatorBuilder: (_, __) => const Divider(),
                              itemBuilder: (context, index) {
                                final item = _invoiceItems[index];
                                final pName = (item['arabicName']?.toString().isNotEmpty == true)
                                    ? item['arabicName']
                                    : item['productName'];
                                final qty = (item['quantity'] as num).toDouble();
                                final price = (item['purchasePrice'] as num).toDouble();
                                final total = (item['total'] as num).toDouble();
                                final isCarton = item['isCarton'] == true;
                                final isWeighed = item['isWeighed'] == true;

                                final unitStr = isWeighed ? 'كغ' : (isCarton ? 'كرتون' : 'حبة');

                                final matchedProd = _allProducts.where((p) => p.id == item['productId']).firstOrNull;

                                return ListTile(
                                  leading: CircleAvatar(
                                    backgroundColor: const Color(0xFFE8F5E9),
                                    child: Text('${index + 1}', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF2E7D32))),
                                  ),
                                  title: Text(pName.toString(), style: const TextStyle(fontWeight: FontWeight.bold)),
                                  subtitle: Text(
                                    'الكمية: $qty $unitStr | بسعر: ${price.toStringAsFixed(2)} دج',
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '${total.toStringAsFixed(2)} دج',
                                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF2E7D32)),
                                      ),
                                      const SizedBox(width: 8),
                                      IconButton(
                                        icon: const Icon(Icons.edit_outlined, size: 20, color: Colors.blue),
                                        onPressed: () {
                                          if (matchedProd != null) {
                                            _showConfigureProductItemDialog(matchedProd, editIndex: index);
                                          }
                                        },
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline, size: 20, color: Colors.red),
                                        onPressed: () {
                                          setState(() {
                                            _invoiceItems.removeAt(index);
                                          });
                                        },
                                      ),
                                    ],
                                  ),
                                );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 16),

                  // بطاقة الإجمالي والدفع
                  Card(
                    elevation: 2,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(Icons.payments_outlined, color: Color(0xFF2E7D32)),
                              SizedBox(width: 8),
                              Text('الملخص المالي والدفع', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: isDark ? Colors.grey.shade900 : Colors.grey.shade100,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text('إجمالي الوصل:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                                Text(
                                  '${_totalInvoice.toStringAsFixed(2)} دج',
                                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: Color(0xFF2E7D32)),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          TextFormField(
                            controller: _paidController,
                            decoration: const InputDecoration(
                              labelText: 'المبلغ المدفوع للمورد (دج)',
                              border: OutlineInputBorder(),
                              prefixIcon: Icon(Icons.money),
                              suffixText: 'دج',
                            ),
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (_) => setState(() {}),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('المبلغ المتبقي (دين للمورد):', style: TextStyle(fontWeight: FontWeight.bold)),
                              Text(
                                '${_remainingAmount.toStringAsFixed(2)} دج',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15,
                                  color: _remainingAmount > 0 ? Colors.red : Colors.green,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          TextFormField(
                            controller: _notesController,
                            decoration: const InputDecoration(
                              labelText: 'ملاحظات إضافية (اختياري)',
                              border: OutlineInputBorder(),
                              prefixIcon: Icon(Icons.note_alt_outlined),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 24),

                  // زر الحفظ
                  SizedBox(
                    height: 50,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF2E7D32),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      onPressed: _isSaving ? null : _saveInvoice,
                      icon: _isSaving
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                          : const Icon(Icons.check_circle_outline),
                      label: Text(
                        _isSaving ? 'جاري حفظ الوصل وتحديث المخزون...' : 'حفظ وصل الشراء والمعاينة',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

/// نافذة اختيار منتج مع بحث سريع وصورة وعلامة تجارية
class _ProductPickerSheet extends StatefulWidget {
  final List<Product> products;
  final List<Brand> brands;
  final ValueChanged<Product> onProductSelected;

  const _ProductPickerSheet({
    required this.products,
    required this.brands,
    required this.onProductSelected,
  });

  @override
  State<_ProductPickerSheet> createState() => _ProductPickerSheetState();
}

class _ProductPickerSheetState extends State<_ProductPickerSheet> {
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();

  Brand? _getBrandById(String brandId) {
    if (brandId.isEmpty) return null;
    return widget.brands.where((b) => b.id == brandId).firstOrNull;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = widget.products.where((p) {
      final q = _searchQuery.trim().toLowerCase();
      if (q.isEmpty) return true;
      final nameMatch = p.name.toLowerCase().contains(q);
      final arabicMatch = p.arabicName.toLowerCase().contains(q);
      final brand = _getBrandById(p.brandId);
      final brandMatch = brand?.name.toLowerCase().contains(q) ?? false;
      return nameMatch || arabicMatch || brandMatch;
    }).toList();

    return Container(
      height: MediaQuery.of(context).size.height * 0.8,
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              const Icon(Icons.search_rounded, color: Color(0xFF2E7D32)),
              const SizedBox(width: 8),
              const Text('اختر المنتج المراد شراؤه', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const Spacer(),
              IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: 'ابحث عن المنتج بالاسم أو العلامة التجارية...',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _searchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        setState(() {
                          _searchCtrl.clear();
                          _searchQuery = '';
                        });
                      },
                    )
                  : null,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            onChanged: (val) {
              setState(() => _searchQuery = val);
            },
          ),
          const SizedBox(height: 12),
          Expanded(
            child: filtered.isEmpty
                ? const Center(child: Text('لم يتم العثور على منتجات مطابقة'))
                : ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (ctx, idx) {
                      final p = filtered[idx];
                      final brand = _getBrandById(p.brandId);
                      final displayName = p.arabicName.isNotEmpty ? p.arabicName : p.name;

                      return ListTile(
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: p.imagePath.isNotEmpty
                              ? Image.network(
                                  p.imagePath,
                                  width: 48,
                                  height: 48,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => Container(
                                    width: 48,
                                    height: 48,
                                    color: Colors.grey.shade200,
                                    child: const Icon(Icons.inventory_2, color: Colors.grey),
                                  ),
                                )
                              : Container(
                                  width: 48,
                                  height: 48,
                                  color: Colors.grey.shade200,
                                  child: const Icon(Icons.inventory_2, color: Colors.grey),
                                ),
                        ),
                        title: Text(displayName, style: const TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: Text(
                          brand != null ? 'العلامة: ${brand.name}' : 'مخزون حالي: ${p.stockQuantity}',
                          style: const TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                        trailing: const Icon(Icons.add_circle_outline, color: Color(0xFF2E7D32)),
                        onTap: () => widget.onProductSelected(p),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
