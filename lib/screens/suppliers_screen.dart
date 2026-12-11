import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../models/models.dart';
import '../services/data_service.dart';
import '../utils/page_transitions.dart';
import '../widgets/purchase_receipt_preview_dialog.dart';
import 'create_purchase_invoice_screen.dart';

class SuppliersScreen extends StatefulWidget {
  const SuppliersScreen({super.key});

  @override
  State<SuppliersScreen> createState() => _SuppliersScreenState();
}

class _SuppliersScreenState extends State<SuppliersScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _showAddSupplierDialog([SupplierModel? supplierToEdit]) {
    final nameCtrl = TextEditingController(text: supplierToEdit?.name ?? '');
    final phoneCtrl = TextEditingController(text: supplierToEdit?.phone ?? '');
    final notesCtrl = TextEditingController(text: supplierToEdit?.notes ?? '');
    final key = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(supplierToEdit == null ? 'إضافة مورد جديد' : 'تعديل بيانات المورد', style: const TextStyle(fontWeight: FontWeight.bold)),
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
              if (supplierToEdit == null) {
                final newSup = SupplierModel(
                  id: DateTime.now().millisecondsSinceEpoch.toString(),
                  name: nameCtrl.text.trim(),
                  phone: phoneCtrl.text.trim(),
                  notes: notesCtrl.text.trim(),
                  createdAt: DateTime.now(),
                );
                await DataService.saveSupplier(newSup);
              } else {
                final updated = supplierToEdit.copyWith(
                  name: nameCtrl.text.trim(),
                  phone: phoneCtrl.text.trim(),
                  notes: notesCtrl.text.trim(),
                  updatedAt: DateTime.now(),
                );
                await DataService.updateSupplierInfo(updated);
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: Text(supplierToEdit == null ? 'إضافة' : 'تعديل'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('إدارة الموردين والمشتريات', style: TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: const Color(0xFF2E7D32),
        foregroundColor: Colors.white,
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: Colors.white,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          tabs: const [
            Tab(icon: Icon(Icons.people_alt_rounded), text: 'الموردون النشطون'),
            Tab(icon: Icon(Icons.archive_outlined), text: 'الموردون المؤرشفون'),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.add_business_rounded),
            tooltip: 'إضافة مورد جديد',
            onPressed: () => _showAddSupplierDialog(),
          ),
        ],
      ),
      body: Column(
        children: [
          // شريط البحث
          Padding(
            padding: const EdgeInsets.all(12.0),
            child: TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                hintText: 'ابحث باسم المورد أو رقم الهاتف...',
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
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              ),
              onChanged: (v) => setState(() => _searchQuery = v),
            ),
          ),

          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildSuppliersList(archived: false),
                _buildSuppliersList(archived: true),
              ],
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: const Color(0xFF2E7D32),
        foregroundColor: Colors.white,
        icon: const Icon(Icons.post_add_rounded),
        label: const Text('وصل شراء جديد'),
        onPressed: () {
          Navigator.push(
            context,
            SlidePageRoute(page: const CreatePurchaseInvoiceScreen()),
          );
        },
      ),
    );
  }

  Widget _buildSuppliersList({required bool archived}) {
    return StreamBuilder<List<SupplierModel>>(
      stream: DataService.getSuppliersStream(includeArchived: archived),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }

        final suppliers = snapshot.data ?? [];
        final filtered = suppliers.where((s) {
          final q = _searchQuery.trim().toLowerCase();
          if (q.isEmpty) return true;
          return s.name.toLowerCase().contains(q) || s.phone.contains(q);
        }).toList();

        if (filtered.isEmpty) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(archived ? Icons.archive_outlined : Icons.person_off_outlined, size: 64, color: Colors.grey.shade400),
                const SizedBox(height: 12),
                Text(
                  archived ? 'لا يوجد موردون مؤرشفون' : 'لا يوجد موردون مسجلون',
                  style: const TextStyle(fontSize: 16, color: Colors.grey),
                ),
              ],
            ),
          );
        }

        return ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          itemCount: filtered.length,
          itemBuilder: (ctx, index) {
            final s = filtered[index];
            return _SupplierCard(
              supplier: s,
              onEdit: () => _showAddSupplierDialog(s),
              onOpenDetails: () {
                Navigator.push(
                  context,
                  SlidePageRoute(page: SupplierDetailScreen(supplier: s)),
                );
              },
            );
          },
        );
      },
    );
  }
}

class _SupplierCard extends StatelessWidget {
  final SupplierModel supplier;
  final VoidCallback onEdit;
  final VoidCallback onOpenDetails;

  const _SupplierCard({
    required this.supplier,
    required this.onEdit,
    required this.onOpenDetails,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      elevation: 2,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onOpenDetails,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: const Color(0xFFE8F5E9),
                    child: Text(
                      supplier.name.isNotEmpty ? supplier.name[0].toUpperCase() : 'M',
                      style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF2E7D32)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(supplier.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                        if (supplier.phone.isNotEmpty)
                          Text('هاتف: ${supplier.phone}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 20, color: Colors.blue),
                    onPressed: onEdit,
                  ),
                  const Icon(Icons.chevron_left, color: Colors.grey),
                ],
              ),
              const Divider(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _metricTile('إجمالي المشتريات', '${supplier.totalPurchases.toStringAsFixed(2)} دج', Colors.blue),
                  _metricTile('إجمالي المدفوع', '${supplier.totalPaid.toStringAsFixed(2)} دج', Colors.green),
                  _metricTile(
                    'المتبقي / الدين',
                    '${supplier.totalRemaining.toStringAsFixed(2)} دج',
                    supplier.totalRemaining > 0 ? Colors.red : Colors.grey,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _metricTile(String label, String val, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 10, color: Colors.grey)),
        const SizedBox(height: 2),
        Text(val, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: color)),
      ],
    );
  }
}

/// شاشة تفاصيل المورد وسجل وصولات الشراء والتسديدات
class SupplierDetailScreen extends StatefulWidget {
  final SupplierModel supplier;

  const SupplierDetailScreen({super.key, required this.supplier});

  @override
  State<SupplierDetailScreen> createState() => _SupplierDetailScreenState();
}

class _SupplierDetailScreenState extends State<SupplierDetailScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _showAddPaymentDialog(SupplierModel supplier, {PurchaseInvoice? targetInvoice}) {
    final maxAllowed = targetInvoice != null ? targetInvoice.remainingAmount : supplier.totalRemaining;
    final amountCtrl = TextEditingController(text: maxAllowed > 0 ? maxAllowed.toString() : '');
    final noteCtrl = TextEditingController();
    final key = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          targetInvoice != null
              ? 'تسديد على وصل شراء #${targetInvoice.shortId}'
              : 'تسديد حساب عام للمورد',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        content: Form(
          key: key,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                targetInvoice != null
                    ? 'المتبقي على هذا الوصل: ${targetInvoice.remainingAmount.toStringAsFixed(2)} دج'
                    : 'إجمالي الدين المتبقي للمورد: ${supplier.totalRemaining.toStringAsFixed(2)} دج',
                style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.red),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: amountCtrl,
                decoration: const InputDecoration(
                  labelText: 'المبلغ المسدد (دج) *',
                  border: OutlineInputBorder(),
                  suffixText: 'دج',
                ),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                validator: (v) {
                  final val = double.tryParse(v ?? '');
                  if (val == null || val <= 0) return 'يرجى إدخال مبلغ صحيح أكبر من الصفر';
                  if (maxAllowed > 0 && val > (maxAllowed + 0.01)) {
                    return 'المبلغ يتجاوز الدين المتبقي (${maxAllowed.toStringAsFixed(2)} دج)';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: noteCtrl,
                decoration: InputDecoration(
                  labelText: targetInvoice != null
                      ? 'ملاحظة (مثلاً: دفعة على الوصل #${targetInvoice.shortId})'
                      : 'ملاحظة (مثلاً: تسديد حساب عام)',
                  border: const OutlineInputBorder(),
                ),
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
              final amount = double.parse(amountCtrl.text.trim());
              try {
                await DataService.addSupplierPayment(
                  supplierId: supplier.id,
                  amount: amount,
                  purchaseInvoiceId: targetInvoice?.id,
                  note: noteCtrl.text.trim().isNotEmpty
                      ? noteCtrl.text.trim()
                      : (targetInvoice != null ? 'دفعة على وصل #${targetInvoice.shortId}' : 'تسديد حساب عام'),
                );
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('✅ تم تسديد المبلغ وتحديث جميع الحسابات بنجاح'), backgroundColor: Colors.green),
                  );
                }
              } catch (e) {
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('❌ تعذر التسديد: $e'), backgroundColor: Colors.red),
                  );
                }
              }
            },
            child: const Text('تأكيد التسديد'),
          ),
        ],
      ),
    );
  }

  void _confirmArchiveSupplier(SupplierModel supplier) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('أرشفة المورد'),
        content: Text('هل أنت أأكد من أرشفة المورد «${supplier.name}»؟ لن يتم حذف حركاته السابقة.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.orange, foregroundColor: Colors.white),
            onPressed: () async {
              await DataService.archiveSupplier(supplier.id);
              if (ctx.mounted) Navigator.pop(ctx);
              if (mounted) Navigator.pop(context);
            },
            child: const Text('أرشفة'),
          ),
        ],
      ),
    );
  }

  void _confirmCancelPurchaseInvoice(PurchaseInvoice invoice) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إلغاء وصل الشراء'),
        content: const Text('هل أنت أأكد من إلغاء وصل الشراء هذا؟ سيتم خصم الكميات المضافة من المخزن وعكس التأثير المالي على المورد.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('رجوع')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () async {
              try {
                await DataService.cancelPurchaseInvoice(invoice);
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('✅ تم إلغاء وصل الشراء وعكس المخزون بنجاح'), backgroundColor: Colors.green),
                  );
                }
              } catch (e) {
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('❌ تعذر إلغاء الوصل: $e'), backgroundColor: Colors.red),
                  );
                }
              }
            },
            child: const Text('إلغاء الوصل'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<SupplierModel?>(
      stream: DataService.getSuppliersStream(includeArchived: true).map(
        (sups) => sups.where((s) => s.id == widget.supplier.id).firstOrNull,
      ),
      builder: (context, snapshot) {
        final supplier = snapshot.data ?? widget.supplier;

        return Scaffold(
          appBar: AppBar(
            title: Text(supplier.name, style: const TextStyle(fontWeight: FontWeight.bold)),
            backgroundColor: const Color(0xFF2E7D32),
            foregroundColor: Colors.white,
            actions: [
              IconButton(
                icon: const Icon(Icons.archive_outlined),
                tooltip: 'أرشفة المورد',
                onPressed: () => _confirmArchiveSupplier(supplier),
              ),
            ],
          ),
          body: Column(
            children: [
              // بطاقة الرصيد والمعلومات
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                color: const Color(0xFF2E7D32).withOpacity(0.08),
                child: Column(
                  children: [
                    if (supplier.phone.isNotEmpty)
                      Text('هاتف: ${supplier.phone}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                    if (supplier.notes.isNotEmpty)
                      Text('ملاحظات: ${supplier.notes}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _cardStat('إجمالي المشتريات', '${supplier.totalPurchases.toStringAsFixed(2)} دج', Colors.blue),
                        _cardStat('إجمالي المدفوع', '${supplier.totalPaid.toStringAsFixed(2)} دج', Colors.green),
                        _cardStat('المتبقي (الدين)', '${supplier.totalRemaining.toStringAsFixed(2)} دج', supplier.totalRemaining > 0 ? Colors.red : Colors.grey),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.blue.shade700,
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.payment_rounded, size: 18),
                          label: const Text('تسديد المورد'),
                          onPressed: () => _showAddPaymentDialog(supplier),
                        ),
                        const SizedBox(width: 12),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF2E7D32),
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.add_shopping_cart, size: 18),
                          label: const Text('وصل شراء جديد'),
                          onPressed: () {
                            Navigator.push(
                              context,
                              SlidePageRoute(page: CreatePurchaseInvoiceScreen(initialSupplier: supplier)),
                            );
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // التبويبات (وصولات الشراء / التسديدات)
              TabBar(
                controller: _tabController,
                labelColor: const Color(0xFF2E7D32),
                unselectedLabelColor: Colors.grey,
                indicatorColor: const Color(0xFF2E7D32),
                tabs: const [
                  Tab(icon: Icon(Icons.receipt_long), text: 'سجل الوصولات'),
                  Tab(icon: Icon(Icons.history), text: 'سجل التسديدات'),
                ],
              ),

              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _buildInvoicesList(supplier),
                    _buildPaymentsList(supplier),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _cardStat(String title, String val, Color color) {
    return Column(
      children: [
        Text(title, style: const TextStyle(fontSize: 11, color: Colors.grey)),
        const SizedBox(height: 4),
        Text(val, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: color)),
      ],
    );
  }

  Widget _buildInvoicesList(SupplierModel supplier) {
    return StreamBuilder<List<PurchaseInvoice>>(
      stream: DataService.getPurchaseInvoicesStream(supplierId: supplier.id),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }

        final invoices = snapshot.data ?? [];
        if (invoices.isEmpty) {
          return const Center(
            child: Text('لا توجد وصولات شراء لهذا المورد حتى الآن', style: TextStyle(color: Colors.grey)),
          );
        }

        return ListView.separated(
          padding: const EdgeInsets.all(12),
          itemCount: invoices.length,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (ctx, idx) {
            final inv = invoices[idx];
            return Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              child: ListTile(
                title: Row(
                  children: [
                    Text('وصل #${inv.shortId}', style: const TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(width: 8),
                    if (inv.isCancelled)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(color: Colors.red.shade100, borderRadius: BorderRadius.circular(4)),
                        child: const Text('ملغى', style: TextStyle(fontSize: 10, color: Colors.red, fontWeight: FontWeight.bold)),
                      ),
                  ],
                ),
                subtitle: Text('التاريخ: ${inv.date} | العناصر: ${inv.items.length}'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '${inv.total.toStringAsFixed(2)} دج',
                          style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF2E7D32)),
                        ),
                        if (inv.remainingAmount > 0 && inv.isActive)
                          Text(
                            'متبقي: ${inv.remainingAmount.toStringAsFixed(2)} دج',
                            style: const TextStyle(fontSize: 10, color: Colors.red, fontWeight: FontWeight.bold),
                          ),
                      ],
                    ),
                    const SizedBox(width: 4),
                    if (inv.isActive && inv.remainingAmount > 0)
                      IconButton(
                        icon: const Icon(Icons.payment_rounded, size: 20, color: Colors.green),
                        tooltip: 'تسديد هذا الوصل',
                        onPressed: () => _showAddPaymentDialog(supplier, targetInvoice: inv),
                      ),
                    IconButton(
                      icon: const Icon(Icons.print_rounded, size: 20, color: Colors.blueAccent),
                      tooltip: 'معاينة وطباعة الوصل',
                      onPressed: () {
                        PurchaseReceiptPreviewDialog.show(
                          context,
                          invoice: inv,
                          supplierName: supplier.name,
                          supplierPhone: supplier.phone,
                          amountPaid: inv.paidAmount,
                          supplierDebtBalance: supplier.totalRemaining,
                        );
                      },
                    ),
                    if (inv.isActive)
                      IconButton(
                        icon: const Icon(Icons.cancel_outlined, size: 20, color: Colors.red),
                        tooltip: 'إلغاء الوصل',
                        onPressed: () => _confirmCancelPurchaseInvoice(inv),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildPaymentsList(SupplierModel supplier) {
    return StreamBuilder<List<SupplierPaymentTransaction>>(
      stream: DataService.getSupplierPaymentsStream(supplier.id),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }

        final payments = snapshot.data ?? [];
        if (payments.isEmpty) {
          return const Center(
            child: Text('لا توجد تسديدات مسجلة لهذا المورد حتى الآن', style: TextStyle(color: Colors.grey)),
          );
        }

        return ListView.separated(
          padding: const EdgeInsets.all(12),
          itemCount: payments.length,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (ctx, idx) {
            final p = payments[idx];
            final dtStr = p.createdAt != null
                ? DateFormat('dd/MM/yyyy - HH:mm').format(p.createdAt!)
                : '';

            return Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              child: ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFE8F5E9),
                  child: Icon(Icons.arrow_upward_rounded, color: Colors.green),
                ),
                title: Text('${p.amount.toStringAsFixed(2)} دج', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.green)),
                subtitle: Text('${p.note.isNotEmpty ? p.note : "تسديد لمورد"} | $dtStr'),
              ),
            );
          },
        );
      },
    );
  }
}
