import 'dart:io' show File;
import 'dart:convert' show utf8, jsonEncode, jsonDecode;
import 'dart:typed_data';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:http/http.dart' as http;
import 'package:crypto/crypto.dart' show sha256;
import 'package:intl/intl.dart';

import '../models/models.dart' as app_models;
import '../utils/converters.dart';

/// حالة كلمة سر الإدارة (isSet = موجودة، notSet = مؤكد من السيرفر أنها غير معيّنة، unknown = لا نستطيع التأكد الآن)
enum AdminPwStatus { isSet, notSet, unknown }

/// نتيجة التحقق من كلمة السر (unknown = لا اتصال ولا نسخة محلية للتحقق)
enum AdminPwCheck { ok, wrong, unknown }

class DataService {
  static final _db = FirebaseFirestore.instance;
  static final _storage = FirebaseStorage.instance;

  // ══════════════════════════════════════════════════════
  //   🔧 أدوات مساعدة
  // ══════════════════════════════════════════════════════
  static int _colorValue(Color c) {
    // ignore: deprecated_member_use
    return c.value;
  }

  static int _i(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString()) ?? 0;
  }

  static double _d(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  /// تحويل مستند Firestore إلى Map مع id
  static Map<String, dynamic> _doc(DocumentSnapshot<Map<String, dynamic>> d) {
    return {...(d.data() ?? {}), 'id': d.id};
  }

  static Map<String, dynamic> _qDoc(QueryDocumentSnapshot<Map<String, dynamic>> d) {
    return {...d.data(), 'id': d.id};
  }

  // ══════════════════════════════════════════════════════
  //   📴 أدوات العمل بدون إنترنت
  //   Firestore يحفظ الكتابات محلياً ويزامنها عند عودة الشبكة، لكن انتظار تأكيد السيرفر
  //   (await) يعلّق التطبيق بلا إنترنت. لذلك ننتظر مهلة قصيرة ثم نكمل (الكتابة تبقى في الطابور).
  // ══════════════════════════════════════════════════════

  /// قراءة مستند: السيرفر بمهلة قصيرة، ثم التخزين المحلي (لا نعلق عند ضعف الشبكة)
  static Future<DocumentSnapshot<Map<String, dynamic>>> _getDocBounded(
      DocumentReference<Map<String, dynamic>> ref) async {
    try {
      return await ref.get().timeout(const Duration(seconds: 4));
    } catch (_) {
      return await ref.get(const GetOptions(source: Source.cache));
    }
  }

  /// قراءة قائمة: السيرفر بمهلة قصيرة ثم التخزين المحلي (حتى لا يعلق التحميل عند ضعف الشبكة)
  static Future<QuerySnapshot<Map<String, dynamic>>> _getQ(
      Query<Map<String, dynamic>> q) async {
    try {
      return await q.get().timeout(const Duration(seconds: 5));
    } catch (_) {
      return await q.get(const GetOptions(source: Source.cache));
    }
  }

  /// عدد الحبات في كرتون منتج: من التخزين المحلي أولاً (فوري ويعمل بلا إنترنت) ثم السيرفر. null = غير معروف.
  static Future<int?> _unitsPerCartonOf(String pid) async {
    try {
      final c = await _db
          .collection('products')
          .doc(pid)
          .get(const GetOptions(source: Source.cache));
      if (c.exists) {
        final u = toInt(c.data()?['unitsPerCarton'] ?? 1);
        return u > 0 ? u : 1;
      }
    } catch (_) {}
    try {
      final r = await _db
          .collection('products')
          .doc(pid)
          .get()
          .timeout(const Duration(seconds: 4));
      if (r.exists) {
        final u = toInt(r.data()?['unitsPerCarton'] ?? 1);
        return u > 0 ? u : 1;
      }
    } catch (_) {}
    return null;
  }

  /// تنفيذ batch: عند وجود إنترنت ينتظر التأكيد، وبدونه يكمل بعد مهلة والكتابة تبقى في الطابور
  static Future<void> _commitQueued(WriteBatch batch) async {
    final f = batch.commit();
    f.catchError((e) {
      debugPrint('❌ فشلت كتابة مؤجّلة: $e');
    });
    await f.timeout(const Duration(seconds: 4), onTimeout: () {
      debugPrint('📴 الكتابة محفوظة محلياً وستُزامَن عند عودة الاتصال');
    });
  }

  /// نفس الفكرة لكتابة مفردة (set/update/delete)
  static Future<void> _queued(Future<void> write) async {
    write.catchError((e) {
      debugPrint('❌ فشلت كتابة مؤجّلة: $e');
    });
    await write.timeout(const Duration(seconds: 4), onTimeout: () {
      debugPrint('📴 الكتابة محفوظة محلياً وستُزامَن عند عودة الاتصال');
    });
  }

  // ══════════════════════════════════════════════════════
  //   📷 الصور
  // ══════════════════════════════════════════════════════
  static Future<String> uploadImage(String filePath, String folder) async {
    if (filePath.isEmpty) return '';
    try {
      debugPrint('🚀 بدء رفع الصورة: $filePath في مجلد $folder');
      final name = DateTime.now().millisecondsSinceEpoch.toString();
      final ref = _storage.ref().child('$folder/$name.jpg');
      final metadata = SettableMetadata(contentType: 'image/jpeg');

      if (kIsWeb) {
        debugPrint('🌐 استخدام وضع الويب للرفع...');
        Uint8List? bytes;
        try {
          final xFile = XFile(filePath);
          bytes = await xFile.readAsBytes();
          debugPrint('✅ تم قراءة البيانات باستخدام XFile (${bytes.length} bytes)');
        } catch (e) {
          debugPrint('⚠️ XFile failed: $e. Trying fetch/http...');
          try {
            final response = await http.get(Uri.parse(filePath));
            bytes = response.bodyBytes;
            debugPrint('✅ تم قراءة البيانات باستخدام http.get (${bytes.length} bytes)');
          } catch (e2) {
            debugPrint('❌ فشل كلي في قراءة بيانات الصورة على الويب: $e2');
            return '';
          }
        }

        if (bytes != null && bytes.isNotEmpty) {
          final uploadTask = ref.putData(bytes, metadata);
          final snapshot = await uploadTask;
          final url = await snapshot.ref.getDownloadURL();
          debugPrint('📤 تم الرفع بنجاح (ويب): $url');
          return url;
        } else {
          debugPrint('❌ بيانات الصورة فارغة');
          return '';
        }
      } else {
        debugPrint('📱 استخدام وضع الهاتف للرفع...');
        final file = File(filePath);
        if (!await file.exists()) {
          debugPrint('⚠️ الملف غير موجود محلياً: $filePath');
          return '';
        }
        final uploadTask = ref.putFile(file, metadata);
        final snapshot = await uploadTask;
        final url = await snapshot.ref.getDownloadURL();
        debugPrint('📤 تم الرفع بنجاح (هاتف): $url');
        return url;
      }
    } catch (e) {
      debugPrint('❌ خطأ حرج في uploadImage: $e');
      return '';
    }
  }

  static Future<void> deleteImageFromStorage(String imageUrl) async {
    if (imageUrl.trim().isEmpty) return;
    if (!imageUrl.startsWith('http')) return;
    try {
      await _storage.refFromURL(imageUrl).delete();
      debugPrint('🗑️ تم حذف الصورة');
    } catch (e) {
      debugPrint('⚠️ deleteImage: $e');
    }
  }

  // ══════════════════════════════════════════════════════
  //   🗂️ الفئات
  // ══════════════════════════════════════════════════════
  static Future<List<app_models.Category>> getCategories() async {
    try {
      final snap = await _getQ(_db.collection('categories'));
      final list = snap.docs
          .map((d) => app_models.Category.fromJson(_qDoc(d)))
          .toList();
      list.sort((a, b) {
        final c = a.order.compareTo(b.order);
        return c != 0 ? c : a.name.compareTo(b.name);
      });
      return list;
    } catch (e) {
      debugPrint('❌ getCategories: $e');
      return [];
    }
  }

  static Stream<List<app_models.Category>> getCategoriesStream() {
    return _db.collection('categories').snapshots().map((snap) {
      final list = snap.docs
          .map((d) => app_models.Category.fromJson(_qDoc(d)))
          .toList();
      list.sort((a, b) => a.order.compareTo(b.order));
      return list;
    });
  }

  static Future<void> saveCategory(app_models.Category category) async {
    await _db.collection('categories').doc(category.id).set({
      'name': category.name,
      'icon': category.icon,
      'order': category.order,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    debugPrint('✅ فئة محفوظة: ${category.name}');
  }

  static Future<void> deleteCategory(String categoryId) async {
    try {
      final batch = _db.batch();

      // فكّ ارتباط العلامات
      final brands = await _db
          .collection('brands')
          .where('categoryId', isEqualTo: categoryId)
          .get();
      for (final d in brands.docs) {
        batch.update(d.reference, {'categoryId': ''});
      }

      // فكّ ارتباط المنتجات
      final products = await _db
          .collection('products')
          .where('categoryId', isEqualTo: categoryId)
          .get();
      for (final d in products.docs) {
        batch.update(d.reference, {'categoryId': ''});
      }

      batch.delete(_db.collection('categories').doc(categoryId));
      await batch.commit();
      debugPrint('🗑️ تم حذف الفئة: $categoryId');
    } catch (e) {
      debugPrint('❌ deleteCategory: $e');
      rethrow;
    }
  }

  // ══════════════════════════════════════════════════════
  //   🏪 العلامات التجارية
  // ══════════════════════════════════════════════════════
  static Future<List<app_models.Brand>> getBrands() async {
    try {
      final snap = await _getQ(_db.collection('brands'));
      final list =
      snap.docs.map((d) => app_models.Brand.fromJson(_qDoc(d))).toList();
      list.sort((a, b) => a.name.compareTo(b.name));
      return list;
    } catch (e) {
      debugPrint('❌ getBrands: $e');
      return [];
    }
  }



  static Future<void> saveBrand(app_models.Brand brand,
      {String? logoPath}) async {
    String logoUrl = brand.logoPath;
    if (logoPath != null && logoPath.isNotEmpty) {
      final url = await uploadImage(logoPath, 'brands');
      if (url.isNotEmpty) logoUrl = url;
    }
    await _db.collection('brands').doc(brand.id).set({
      'name': brand.name,
      'logoPath': logoUrl,
      'categoryId': brand.categoryId,
      'createdAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    debugPrint('✅ علامة محفوظة: ${brand.name}');
  }

  static Future<void> updateBrand(app_models.Brand brand,
      {String? logoPath}) async {
    String logoUrl = brand.logoPath;

    if (logoPath != null && logoPath.isNotEmpty) {
      final url = await uploadImage(logoPath, 'brands');
      if (url.isNotEmpty) {
        // حذف الشعار القديم
        if (brand.logoPath.isNotEmpty && brand.logoPath != url) {
          await deleteImageFromStorage(brand.logoPath);
        }
        logoUrl = url;
      }
    }

    await _db.collection('brands').doc(brand.id).set({
      'name': brand.name,
      'logoPath': logoUrl,
      'categoryId': brand.categoryId,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    debugPrint('✏️ تم تعديل العلامة: ${brand.name}');
  }

  static Future<void> deleteBrand(String brandId) async {
    try {
      // 1) حذف شعار العلامة
      final brandDoc = await _db.collection('brands').doc(brandId).get();
      await deleteImageFromStorage(brandDoc.data()?['logoPath'] ?? '');

      // 2) حذف المنتجات وصورها
      final products = await _db
          .collection('products')
          .where('brandId', isEqualTo: brandId)
          .get();

      final batch = _db.batch();
      for (final d in products.docs) {
        await deleteImageFromStorage(d.data()['imagePath'] ?? '');
        batch.delete(d.reference);
      }

      batch.delete(_db.collection('brands').doc(brandId));
      await batch.commit();
      debugPrint('🗑️ تم حذف العلامة و ${products.docs.length} منتج');
    } catch (e) {
      debugPrint('❌ deleteBrand: $e');
      rethrow;
    }
  }

  // ══════════════════════════════════════════════════════
  //   📦 المنتجات
  // ══════════════════════════════════════════════════════
  static List<app_models.Product>? _cachedAllProducts;
  static DateTime? _lastProductsFetchTime;
  static const Duration _cacheDuration = Duration(minutes: 5);

  static void invalidateProductsCache() {
    _cachedAllProducts = null;
    _lastProductsFetchTime = null;
  }

  static Future<List<app_models.Product>> getProducts(String brandId) async {
    try {
      if (brandId.isEmpty) return [];
      final snap = await _db
          .collection('products')
          .where('brandId', isEqualTo: brandId)
          .get();
      final list =
      snap.docs.map((d) => app_models.Product.fromJson(_qDoc(d))).toList();
      list.sort((a, b) {
        if (a.isAvailable != b.isAvailable) return a.isAvailable ? -1 : 1;
        return a.name.compareTo(b.name);
      });
      return list;
    } catch (e) {
      debugPrint('❌ getProducts: $e');
      return [];
    }
  }

  static Future<List<app_models.Product>> getAllProducts({bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedAllProducts != null && _lastProductsFetchTime != null) {
      if (DateTime.now().difference(_lastProductsFetchTime!) < _cacheDuration) {
        return _cachedAllProducts!;
      }
    }
    try {
      final snap = await _getQ(_db.collection('products'));
      final list =
      snap.docs.map((d) => app_models.Product.fromJson(_qDoc(d))).toList();
      list.sort((a, b) {
        if (a.isAvailable != b.isAvailable) return a.isAvailable ? -1 : 1;
        return a.name.compareTo(b.name);
      });
      _cachedAllProducts = list;
      _lastProductsFetchTime = DateTime.now();
      return list;
    } catch (e) {
      debugPrint('❌ getAllProducts: $e');
      return _cachedAllProducts ?? [];
    }
  }

  static Future<List<app_models.Product>> getProductsByCategory(
      String categoryId) async {
    try {
      if (categoryId.isEmpty) return getAllProducts();
      final snap = await _db
          .collection('products')
          .where('categoryId', isEqualTo: categoryId)
          .get();
      final list =
      snap.docs.map((d) => app_models.Product.fromJson(_qDoc(d))).toList();
      list.sort((a, b) {
        if (a.isAvailable != b.isAvailable) return a.isAvailable ? -1 : 1;
        return a.name.compareTo(b.name);
      });
      return list;
    } catch (e) {
      debugPrint('❌ getProductsByCategory: $e');
      return [];
    }
  }

  static Future<List<app_models.Product>> getFeaturedProducts(
      {int limit = 10}) async {
    try {
      final snap = await _db
          .collection('products')
          .where('isFeatured', isEqualTo: true)
          .limit(limit)
          .get();

      if (snap.docs.isNotEmpty) {
        final list = snap.docs
            .map((d) => app_models.Product.fromJson(_qDoc(d)))
            .toList();
        list.sort((a, b) {
          if (a.isAvailable != b.isAvailable) return a.isAvailable ? -1 : 1;
          return a.name.compareTo(b.name);
        });
        return list;
      }

      // لا يوجد مميز → أعد أول منتجات
      final all = await _db.collection('products').limit(limit).get();
      final list = all.docs
          .map((d) => app_models.Product.fromJson(_qDoc(d)))
          .toList();
      list.sort((a, b) {
        if (a.isAvailable != b.isAvailable) return a.isAvailable ? -1 : 1;
        return a.name.compareTo(b.name);
      });
      return list;
    } catch (e) {
      debugPrint('❌ getFeaturedProducts: $e');
      return [];
    }
  }

  static Future<app_models.Product?> getProductById(String id) async {
    try {
      if (id.isEmpty) return null;
      final doc = await _db.collection('products').doc(id).get();
      if (!doc.exists) return null;
      return app_models.Product.fromJson(_doc(doc));
    } catch (e) {
      debugPrint('❌ getProductById: $e');
      return null;
    }
  }

  /// بحث في كل المنتجات (client-side)
  static Future<List<app_models.Product>> searchProducts(String query) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return [];
    final all = await getAllProducts();
    return all.where((p) => p.name.toLowerCase().contains(q) || p.arabicName.toLowerCase().contains(q)).toList();
  }

  static Map<String, dynamic> _productMap(app_models.Product p, String url) => {
    'brandId': p.brandId,
    'categoryId': p.categoryId,
    'name': p.name,
    'arabicName': p.arabicName,
    'priceCartonNormal': p.priceCartonNormal,
    'priceUnitNormal': p.priceUnitNormal,
    'priceCartonSpecial': p.priceCartonSpecial,
    'priceUnitSpecial': p.priceUnitSpecial,
    'imagePath': url,
    'isAvailable': p.isAvailable,
    'discount': p.discount,
    'sellType': p.sellType.name,
    'maxQtyNormal': p.maxQtyNormal,
    'maxQtySpecial': p.maxQtySpecial,
    'flavors': p.flavors.map((f) => f.toJson()).toList(),
    'isFeatured': p.isFeatured,
    'purchasePrice': p.purchasePrice,
    'stockQuantity': p.stockQuantity,
    'unitsPerCarton': p.unitsPerCarton,
    'isWeighed': p.isWeighed,
  };

  static Future<void> saveProduct(app_models.Product product,
      {String? imagePath}) async {
    String url = product.imagePath;
    if (imagePath != null && imagePath.isNotEmpty) {
      final u = await uploadImage(imagePath, 'products');
      if (u.isNotEmpty) url = u;
    }
    await _db.collection('products').doc(product.id).set({
      ..._productMap(product, url),
      'createdAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    invalidateProductsCache();
    debugPrint('✅ منتج محفوظ: ${product.name}');
  }

  static Future<void> updateProduct(app_models.Product product,
      {String? imagePath}) async {
    String url = product.imagePath;

    if (imagePath != null && imagePath.isNotEmpty) {
      final u = await uploadImage(imagePath, 'products');
      if (u.isNotEmpty) {
        if (product.imagePath.isNotEmpty && product.imagePath != u) {
          await deleteImageFromStorage(product.imagePath);
        }
        url = u;
      }
    }

    await _db.collection('products').doc(product.id).set({
      ..._productMap(product, url),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    invalidateProductsCache();
    debugPrint('✏️ تم تعديل المنتج: ${product.name}');
  }

  static Future<void> updateProductAvailability(
      String productId, bool isAvailable) async {
    await _db.collection('products').doc(productId).update({
      'isAvailable': isAvailable,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    invalidateProductsCache();
  }

  static Future<void> updateProductFeatured(
      String productId, bool isFeatured) async {
    await _db.collection('products').doc(productId).update({
      'isFeatured': isFeatured,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    invalidateProductsCache();
  }



  static Future<void> deleteProduct(String productId) async {
    try {
      final doc = await _db.collection('products').doc(productId).get();
      await deleteImageFromStorage(doc.data()?['imagePath'] ?? '');
      await _db.collection('products').doc(productId).delete();
      invalidateProductsCache();
      debugPrint('🗑️ تم حذف المنتج: $productId');
    } catch (e) {
      debugPrint('❌ deleteProduct: $e');
      rethrow;
    }
  }

  // ══════════════════════════════════════════════════════
  //   🧾 الطلبات
  // ══════════════════════════════════════════════════════
  /// ✅ ترتيب من جهة العميل — يضمن ظهور الطلبات القديمة
  /// التي لا تحتوي على حقل createdAt (orderBy يستبعدها!)
  static int _cmpOrders(app_models.Order a, app_models.Order b) {
    final da = a.createdAt ?? a.dateTime;
    final db = b.createdAt ?? b.dateTime;
    if (da != null && db != null) return db.compareTo(da);
    if (da != null) return -1;
    if (db != null) return 1;
    return b.id.compareTo(a.id);
  }

  static Stream<List<app_models.Order>> getOrdersStream({int? limit}) {
    Query<Map<String, dynamic>> q = _db.collection('orders');
    if (limit != null) q = q.limit(limit);

    return q.snapshots().map((snap) {
      final list =
      snap.docs.map((d) => app_models.Order.fromJson(_qDoc(d))).toList();
      list.sort(_cmpOrders);
      return list;
    }).handleError((e) {
      debugPrint('❌ getOrdersStream: $e');
    });
  }

  static Future<List<app_models.Order>> getAllOrders() async {
    try {
      final snap = await _getQ(_db.collection('orders'));
      final list =
      snap.docs.map((d) => app_models.Order.fromJson(_qDoc(d))).toList();
      list.sort(_cmpOrders);
      return list;
    } catch (e) {
      debugPrint('❌ getAllOrders: $e');
      return [];
    }
  }

  static Future<List<app_models.Order>> getUserOrders(String userId) async {
    try {
      if (userId.isEmpty) return [];
      // بدون orderBy → لا يحتاج فهرس مركّب
      final snap = await _db
          .collection('orders')
          .where('userId', isEqualTo: userId)
          .get();
      final list =
      snap.docs.map((d) => app_models.Order.fromJson(_qDoc(d))).toList();
      list.sort(_cmpOrders);
      return list;
    } catch (e) {
      debugPrint('❌ getUserOrders: $e');
      return [];
    }
  }

  static Stream<List<app_models.Order>> getUserOrdersStream(String userId) {
    if (userId.isEmpty) return Stream.value(<app_models.Order>[]);
    return _db
        .collection('orders')
        .where('userId', isEqualTo: userId)
        .snapshots()
        .map((snap) {
      final list =
      snap.docs.map((d) => app_models.Order.fromJson(_qDoc(d))).toList();
      list.sort(_cmpOrders);
      return list;
    });
  }

  static Future<app_models.Order?> getOrderById(String orderId) async {
    try {
      final doc = await _db.collection('orders').doc(orderId).get();
      if (!doc.exists) return null;
      return app_models.Order.fromJson(_doc(doc));
    } catch (e) {
      debugPrint('❌ getOrderById: $e');
      return null;
    }
  }

  /// ✅ يحفظ كل الحقول + خصم المخزن
  static Future<void> saveOrder(app_models.Order order) async {
    final batch = _db.batch();

    // 1) حفظ الطلب
    batch.set(_db.collection('orders').doc(order.id), {
      'customerName': order.customerName,
      'customerPhone': order.customerPhone,
      'items': order.items,
      'total': order.total,
      'isSpecialPrice': order.isSpecialPrice,
      'date': order.date,
      'userId': order.userId,
      'status': order.status,
      'paidAmount': order.paidAmount,
      'remainingBalance': order.remainingBalance,
      if (order.latitude != null) 'latitude': order.latitude,
      if (order.longitude != null) 'longitude': order.longitude,
      if (order.address != null && order.address!.isNotEmpty)
        'address': order.address,
      'createdAt': FieldValue.serverTimestamp(),
    });

    // 2) خصم المخزن لكل منتج في الطلبية (مع تجميع المنتجات المكررة ودعم المخزون السالب)
    final productPiecesMap = <String, double>{};
    for (final it in order.items) {
      final pid = it['productId']?.toString() ?? '';
      if (pid.isEmpty) continue;
      final qtySold = toDouble(it['quantity']);
      final isCarton = it['isCarton'] == true;
      final isWeighed = it['isWeighed'] == true;

      double pieces = qtySold;
      if (!isWeighed) {
        final upc = await _unitsPerCartonOf(pid);
        if (upc == null || upc <= 0) {
          debugPrint('❌ خطأ حماية المخزن: تعذر جلب unitsPerCarton للمنتج العادي $pid — تم تخطي خصم المخزن تفادياً للخطأ');
          continue;
        }
        pieces = isCarton ? (qtySold * upc) : qtySold;
      }
      productPiecesMap[pid] = (productPiecesMap[pid] ?? 0.0) + pieces;
    }

    productPiecesMap.forEach((pid, totalPieces) {
      batch.update(_db.collection('products').doc(pid), {
        'stockQuantity': FieldValue.increment(-totalPieces),
      });
    });

    await _commitQueued(batch);
    debugPrint('✅ الطلب محفوظ وتم تحديث المخزن: ${order.id}');
  }

  /// ✅ إرسال طلبية الزبون بصورة آمنة عبر Cloud Function الرسمية (Transaction + الخصم الفوري للمخزن + Idempotency)
  static Future<Map<String, dynamic>> submitOrderViaFunction(app_models.Order order) async {
    try {
      final functions = FirebaseFunctions.instanceFor(region: 'us-central1');
      final callable = functions.httpsCallable(
        'submitOrder',
        options: HttpsCallableOptions(timeout: const Duration(seconds: 25)),
      );

      final payload = {
        'orderId': order.id,
        'customerName': order.customerName,
        'customerPhone': order.customerPhone,
        'items': order.items,
        'isSpecialPrice': order.isSpecialPrice,
        'paidAmount': order.paidAmount,
        'date': order.date,
        if (order.latitude != null) 'latitude': order.latitude,
        if (order.longitude != null) 'longitude': order.longitude,
        if (order.address != null && order.address!.isNotEmpty) 'address': order.address,
      };

      final result = await callable.call(payload);
      final resData = Map<String, dynamic>.from(result.data as Map);

      if (resData['success'] == true) {
        return resData;
      }
      throw Exception(resData['message'] ?? 'حدث خطأ أثناء حفظ الطلبية، حاول مجدداً');
    } on FirebaseFunctionsException catch (e) {
      debugPrint('❌ FirebaseFunctionsException: code=${e.code}, message=${e.message}, details=${e.details}');
      String errorMsg = switch (e.code) {
        'unauthenticated' => 'يجب تسجيل الدخول لإرسال الطلبية.',
        'permission-denied' => 'غير مصرح لك بإرسال هذه الطلبية.',
        'not-found' => e.message ?? 'بيانات الطلبية غير موجودة.',
        'failed-precondition' => e.message ?? 'المخزون غير كافٍ أو المنتج غير متاح حالياً.',
        'invalid-argument' => e.message ?? 'بيانات الطلب غير صالحة.',
        'unavailable' => 'تعذر الاتصال بالخادم، يرجى التحقق من اتصال الإنترنت والمحاولة مجدداً.',
        'deadline-exceeded' => 'انتهت مهلة الاتصال بالخادم، يرجى إعادة المحاولة.',
        _ => e.message ?? 'حدث خطأ غير متوقع، حاول مجدداً.',
      };
      throw Exception(errorMsg);
    } catch (e) {
      debugPrint('❌ submitOrderViaFunction Error: $e');
      if (e is Exception) rethrow;
      throw Exception('تعذر إرسال الطلب: $e');
    }
  }

  /// ✅ إصلاح 3: دالة مساعدة لإرجاع/خصم المخزن ضمن batch
  /// restore = true  → إرجاع الكميات للمخزن
  /// restore = false → خصم الكميات من المخزن
  static Future<void> _applyStockChange(
      WriteBatch batch,
      List items, {
        required bool restore,
      }) async {
    for (final it in items) {
      if (it is! Map) continue;
      final pid = it['productId']?.toString() ?? '';
      if (pid.isEmpty) continue;

      final qty = toDouble(it['quantity']);
      final isCarton = it['isCarton'] == true;
      final isWeighed = it['isWeighed'] == true;

      final pRef = _db.collection('products').doc(pid);
      double pieces = qty;
      if (!isWeighed) {
        final upc = await _unitsPerCartonOf(pid);
        if (upc == null || upc <= 0) {
          debugPrint('❌ خطأ حماية المخزن: تعذر جلب unitsPerCarton للمنتج العادي $pid أثناء تغيير المخزن — تم تخطي العملية');
          continue;
        }
        pieces = isCarton ? (qty * upc) : qty;
      }

      batch.update(pRef, {
        'stockQuantity': FieldValue.increment(restore ? pieces : -pieces),
      });
    }
  }

  /// ✅ إصلاح 3: عند الرفض يُرجع المخزن، وعند التراجع عن الرفض يُفحص المخزون ويُخصم من جديد بحصانة ضد التزامن (Transaction)
  static Future<void> updateOrderStatus(String orderId, String status) async {
    final orderRef = _db.collection('orders').doc(orderId);

    String oldStatus = 'pending';
    List items = const [];
    double total = 0.0;
    double paid = 0.0;

    await _db.runTransaction((transaction) async {
      final doc = await transaction.get(orderRef);
      if (!doc.exists) {
        throw Exception('الطلب المطلوب غير موجود');
      }
      final data = doc.data() ?? {};
      oldStatus = (data['status'] ?? 'pending').toString();
      items = (data['items'] is List) ? data['items'] as List : const [];
      total = _d(data['total']);
      paid = _d(data['paidAmount']);

      if (oldStatus == status) return;

      if (oldStatus != 'rejected' && status == 'rejected') {
        // 1) رُفض الآن → أرجع المخزن لكل منتج
        for (final it in items) {
          if (it is! Map) continue;
          final pid = it['productId']?.toString() ?? '';
          if (pid.isEmpty) continue;

          final qty = toDouble(it['quantity']);
          final isCarton = it['isCarton'] == true;
          final isWeighed = it['isWeighed'] == true;

          final pRef = _db.collection('products').doc(pid);
          final pDoc = await transaction.get(pRef);
          if (!pDoc.exists) continue;

          double pieces = qty;
          if (!isWeighed) {
            final upc = toInt(pDoc.data()?['unitsPerCarton'] ?? 1);
            pieces = isCarton ? (qty * (upc > 0 ? upc : 1)) : qty;
          }

          final currentStock = toDouble(pDoc.data()?['stockQuantity']);
          transaction.update(pRef, {
            'stockQuantity': currentStock + pieces,
          });
        }
      } else if (oldStatus == 'rejected' && status != 'rejected') {
        // 2) تراجع عن الرفض → خصم الكميات من المخزن (مع دعم المخزون السالب والتكرار)
        final updates = <DocumentReference, double>{};

        for (final it in items) {
          if (it is! Map) continue;
          final pid = it['productId']?.toString() ?? '';
          if (pid.isEmpty) continue;

          final qty = toDouble(it['quantity']);
          final isCarton = it['isCarton'] == true;
          final isWeighed = it['isWeighed'] == true;

          final pRef = _db.collection('products').doc(pid);
          final pDoc = await transaction.get(pRef);
          if (!pDoc.exists) {
            throw Exception('المنتج $pid لم يعد موجوداً في قاعدة البيانات');
          }

          double pieces = qty;
          if (!isWeighed) {
            final upc = toInt(pDoc.data()?['unitsPerCarton'] ?? 1);
            pieces = isCarton ? (qty * (upc > 0 ? upc : 1)) : qty;
          }

          final currentStock = toDouble(pDoc.data()?['stockQuantity']);
          final baseStock = updates.containsKey(pRef) ? updates[pRef]! : currentStock;
          updates[pRef] = baseStock - pieces;
        }

        updates.forEach((pRef, newStock) {
          transaction.update(pRef, {'stockQuantity': newStock});
        });
      }

      transaction.update(orderRef, {
        'status': status,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });

    // 3) مزامنة الدين المسجّل على الزبون لهذه الطلبية
    try {
      final remaining = (total - paid) > 0 ? (total - paid) : 0.0;
      if (oldStatus != 'rejected' && status == 'rejected') {
        await syncOrderDebt(orderId: orderId, newRemaining: 0);
      } else if (oldStatus == 'rejected' && status != 'rejected') {
        await syncOrderDebt(orderId: orderId, newRemaining: remaining);
      }
    } catch (e) {
      debugPrint('⚠️ فشل مزامنة الدين عند تغيير الحالة: $e');
    }
    debugPrint('🔄 حالة الطلب $orderId → $status');
  }

  /// ✅ إصلاح 4: تعديل الطلب بشكل ذرّي
  /// نحسب الفرق الصافي لكل منتج (القديم − الجديد) ونطبّقه مع حفظ الطلب في batch واحدة،
  /// فإما ينجح كل شيء أو لا يتغير شيء. الطلب المرفوض لا يُحتسب (مخزونه أُرجع مسبقاً).
  static Future<void> updateFullOrder(app_models.Order order) async {
    final orderRef = _db.collection('orders').doc(order.id);
    final oldDoc = await _getDocBounded(orderRef);

    List oldItems = const [];
    bool oldCounted = false;
    if (oldDoc.exists) {
      final oldData = oldDoc.data();
      oldItems = (oldData?['items'] is List) ? oldData!['items'] as List : const [];
      oldCounted = (oldData?['status'] ?? 'pending').toString() != 'rejected';
    }
    final newCounted = order.status != 'rejected';

    // 1) جمع معرفات المنتجات المعنية
    final pids = <String>{};
    void collect(List items) {
      for (final it in items) {
        if (it is! Map) continue;
        final pid = it['productId']?.toString() ?? '';
        if (pid.isNotEmpty) pids.add(pid);
      }
    }
    if (oldCounted) collect(oldItems);
    if (newCounted) collect(order.items);

    // 2) جلب عدد الحبات في الكرتون لكل منتج (مرة واحدة)
    final upcMap = <String, int>{};
    for (final pid in pids) {
      final upc = await _unitsPerCartonOf(pid);
      if (upc != null && upc > 0) {
        upcMap[pid] = upc;
      } else {
        debugPrint('⚠️ تحذير: تعذر قراءة unitsPerCarton للمنتج $pid في updateFullOrder');
      }
    }

    // 3) حساب الفرق الصافي لكل منتج (+ إرجاع، − خصم)
    final net = <String, double>{};
    void accumulate(List items, double sign) {
      for (final it in items) {
        if (it is! Map) continue;
        final pid = it['productId']?.toString() ?? '';
        if (pid.isEmpty) continue;
        final qty = toDouble(it['quantity']);
        final isCarton = it['isCarton'] == true;
        final isWeighed = it['isWeighed'] == true;

        double pieces = qty;
        if (!isWeighed) {
          if (!upcMap.containsKey(pid)) {
            debugPrint('❌ تخطي المنتج $pid في حساب مخزون updateFullOrder لعدم توفر unitsPerCarton');
            continue;
          }
          final upc = upcMap[pid]!;
          pieces = isCarton ? qty * upc : qty;
        }
        net[pid] = (net[pid] ?? 0.0) + sign * pieces;
      }
    }
    if (oldCounted) accumulate(oldItems, 1.0);
    if (newCounted) accumulate(order.items, -1.0);

    // 4) حفظ الطلب + تحديث المخزن في batch واحدة
    final batch = _db.batch();
    batch.set(
      orderRef,
      {...order.toJson(), 'updatedAt': FieldValue.serverTimestamp()},
      SetOptions(merge: true),
    );
    net.forEach((pid, delta) {
      if (delta != 0) {
        batch.update(_db.collection('products').doc(pid), {
          'stockQuantity': FieldValue.increment(delta),
        });
      }
    });
    await _commitQueued(batch);

    debugPrint('📝 تم تحديث الطلب والمخزن بشكل ذرّي: ${order.id}');
  }

  static Future<void> updateOrderLocation(
      String orderId,
      double lat,
      double lng,
      String address,
      ) async {
    await _db.collection('orders').doc(orderId).update({
      'latitude': lat,
      'longitude': lng,
      'address': address,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    debugPrint('📍 تم تحديث موقع الطلب: $orderId');
  }

  /// ✅ إصلاح 3: عند الحذف يُرجع المخزن (إلا إذا كان الطلب مرفوضاً لأنه أُرجع سابقاً)
  /// ✅ إصلاح 2: ويُلغى الدين المسجّل على الزبون لهذه الطلبية
  static Future<void> deleteOrder(String orderId) async {
    final orderRef = _db.collection('orders').doc(orderId);
    final doc = await _getDocBounded(orderRef);

    final batch = _db.batch();
    bool debtActive = false;

    if (doc.exists) {
      final data = doc.data();
      final oldStatus = (data?['status'] ?? 'pending').toString();
      final items =
      (data?['items'] is List) ? data!['items'] as List : const [];

      if (oldStatus != 'rejected') {
        await _applyStockChange(batch, items, restore: true);
        debtActive = true; // الطلب المرفوض دينه أُلغي وقت الرفض
      }
    }

    batch.delete(orderRef);
    await _commitQueued(batch);

    if (debtActive) {
      try {
        await syncOrderDebt(orderId: orderId, newRemaining: 0);
      } catch (e) {
        debugPrint('⚠️ فشل إلغاء دين الطلب المحذوف: $e');
      }
    }
    debugPrint('🗑️ تم حذف الطلب وإرجاع المخزن: $orderId');
  }

  /// ✅ كل الطلبات التي تنتظر المراجعة (وليس آخر 10 فقط)
  static Future<List<app_models.Order>> getPendingOrders() async {
    try {
      final snap = await _getQ(_db
          .collection('orders')
          .where('status', isEqualTo: 'pending'));
      final list =
      snap.docs.map((d) => app_models.Order.fromJson(_qDoc(d))).toList();
      list.sort(_cmpOrders);
      return list;
    } catch (e) {
      debugPrint('❌ getPendingOrders: $e');
      return [];
    }
  }

  static Stream<int> getPendingOrdersCount() {
    return _db
        .collection('orders')
        .where('status', isEqualTo: 'pending')
        .snapshots()
        .map((s) => s.docs.length)
        .handleError((e) => debugPrint('❌ pendingCount: $e'));
  }



  // ══════════════════════════════════════════════════════
  //   ⚙️ الإعدادات
  // ══════════════════════════════════════════════════════
  static Future<bool> getIsSpecialPrice() async {
    try {
      final doc = await _db.collection('settings').doc('pricing').get();
      final v = doc.data()?['isSpecialPrice'];
      if (v is bool) return v;
      return false;
    } catch (e) {
      debugPrint('⚠️ getIsSpecialPrice (offline): $e');
      try {
        final prefs = await SharedPreferences.getInstance();
        return prefs.getBool('isSpecialPrice') ?? false;
      } catch (_) {
        return false;
      }
    }
  }

  static Future<void> setIsSpecialPrice(bool value) async {
    try {
      await _db.collection('settings').doc('pricing').set(
        {'isSpecialPrice': value, 'updatedAt': FieldValue.serverTimestamp()},
        SetOptions(merge: true),
      );
    } catch (e) {
      debugPrint('⚠️ setIsSpecialPrice: $e');
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('isSpecialPrice', value);
    } catch (_) {}
  }

  static Future<Map<String, dynamic>> getSettings() async {
    try {
      final doc = await _db.collection('settings').doc('general').get();
      return doc.data() ?? {};
    } catch (e) {
      debugPrint('❌ getSettings: $e');
      return {};
    }
  }

  static Future<void> saveSettings(Map<String, dynamic> data) async {
    await _db.collection('settings').doc('general').set(
      {...data, 'updatedAt': FieldValue.serverTimestamp()},
      SetOptions(merge: true),
    );
  }

  // ══════════════════════════════════════════════════════
  //   🔒 كلمة سر لوحة الإدارة
  // ══════════════════════════════════════════════════════
  static Future<String?> getAdminPassword() async {
    try {
      final doc = await _db.collection('settings').doc('security').get();
      final v = doc.data()?['adminPassword'];
      return v is String && v.isNotEmpty ? v : null;
    } catch (e) {
      debugPrint('❌ getAdminPassword: $e');
      return null;
    }
  }

  static Future<void> setAdminPassword(String password) async {
    await _queued(_db.collection('settings').doc('security').set(
      {
        'adminPassword': password,
        'updatedAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    ));
    await _cachePasswordHash(password); // نسخة محلية مشفّرة للتحقق بدون إنترنت
    debugPrint('🔒 تم تحديث كلمة سر الإدارة');
  }

  // ── نسخة محلية مشفّرة (hash) من كلمة السر للتحقق بدون إنترنت ──
  static const String _pwHashKey = 'admin_pw_hash';

  static String _hashPw(String password) =>
      sha256.convert(utf8.encode('alqanaa::$password')).toString();

  static Future<void> _cachePasswordHash(String password) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_pwHashKey, _hashPw(password));
    } catch (_) {}
  }

  static Future<String?> _localPasswordHash() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_pwHashKey);
    } catch (_) {
      return null;
    }
  }

  /// هل لكلمة سر الإدارة وجود؟ تُميّز بين "غير معيّنة فعلاً" و"لا نستطيع التأكد الآن"
  /// (بدون هذا التمييز كان غياب الإنترنت يُظهر شاشة "تعيين كلمة سر جديدة" لأي شخص).
  static Future<AdminPwStatus> adminPasswordStatus() async {
    final localHash = await _localPasswordHash();
    try {
      final doc = await _db
          .collection('settings')
          .doc('security')
          .get()
          .timeout(const Duration(seconds: 5));
      final v = doc.data()?['adminPassword'];
      if (v is String && v.isNotEmpty) {
        await _cachePasswordHash(v);
        return AdminPwStatus.isSet;
      }
      // لا قيمة: إن كانت النتيجة من الكاش المحلي فلا نثق بها
      if (doc.metadata.isFromCache) {
        return localHash != null ? AdminPwStatus.isSet : AdminPwStatus.unknown;
      }
      return AdminPwStatus.notSet; // السيرفر أكّد أنها غير معيّنة
    } catch (_) {
      return localHash != null ? AdminPwStatus.isSet : AdminPwStatus.unknown;
    }
  }

  /// التحقق من كلمة السر: من السيرفر إن أمكن، وإلا من النسخة المحلية المشفّرة
  static Future<AdminPwCheck> verifyAdminPassword(String entered) async {
    try {
      final doc = await _db
          .collection('settings')
          .doc('security')
          .get()
          .timeout(const Duration(seconds: 5));
      final v = doc.data()?['adminPassword'];
      if (v is String && v.isNotEmpty) {
        await _cachePasswordHash(v);
        return entered == v ? AdminPwCheck.ok : AdminPwCheck.wrong;
      }
    } catch (_) {}
    final h = await _localPasswordHash();
    if (h == null) return AdminPwCheck.unknown;
    return _hashPw(entered) == h ? AdminPwCheck.ok : AdminPwCheck.wrong;
  }

  // ══════════════════════════════════════════════════════
  //   📊 الإحصائيات - مُحدَّثة للجرد وصافي الربح
  // ══════════════════════════════════════════════════════
  static Future<Map<String, dynamic>> getStats({DateTime? specificDate}) async {
    try {
      // ✅ إصلاح 2: الطلبات المرفوضة لا تُحتسب في المبيعات والأرباح
      final allOrders = await getAllOrders();
      final orders = allOrders.where((o) => !o.isRejected).toList();
      final productsList = await getAllProducts();

      // خريطة أسعار الشراء (للحبة) لتسهيل الحساب
      final Map<String, double> buyPrices = {
        for (var p in productsList) p.id: p.purchasePrice
      };

      // ✅ إصلاح 2: خريطة عدد الحبات في الكرتون
      final Map<String, int> unitsPerCartonMap = {
        for (var p in productsList) p.id: p.unitsPerCarton
      };

      final nowLocal = DateTime.now().toLocal();
      final targetDateLocal = (specificDate ?? nowLocal).toLocal();

      bool isOrderOnDay(app_models.Order o, DateTime targetDay) {
        final dayStr = DateFormat('dd/MM/yyyy', 'en_US').format(targetDay.toLocal());
        if (o.date.isNotEmpty && o.date.startsWith(dayStr)) {
          return true;
        }
        final d = (o.createdAt ?? o.dateTime)?.toLocal();
        if (d != null) {
          final tLocal = targetDay.toLocal();
          return d.year == tLocal.year &&
                 d.month == tLocal.month &&
                 d.day == tLocal.day;
        }
        return false;
      }

      final todayOrdersList = <app_models.Order>[];
      final week = <app_models.Order>[];
      final month = <app_models.Order>[];
      final targetDayOrders = <app_models.Order>[];

      for (final o in orders) {
        if (isOrderOnDay(o, nowLocal)) todayOrdersList.add(o);
        if (isOrderOnDay(o, targetDateLocal)) targetDayOrders.add(o);

        final d = (o.createdAt ?? o.dateTime)?.toLocal();
        if (d != null) {
          if (nowLocal.difference(d).inDays <= 7 && !d.isAfter(nowLocal.add(const Duration(days: 1)))) week.add(o);
          if (d.year == nowLocal.year && d.month == nowLocal.month) month.add(o);
        } else {
          final monthStr = DateFormat('MM/yyyy', 'en_US').format(nowLocal);
          if (o.date.contains(monthStr)) month.add(o);
        }
      }

      // حساب صافي الربح لليوم المختار
      double targetDayProfit = 0;
      // ✅ الكرتون والحبة يُجمَّعان منفصلين (مفتاح = اسم المنتج + النوع)
      final Map<String, Map<String, dynamic>> targetDayItems = {};

      for (final o in targetDayOrders) {
        for (final it in o.items) {
          final pid = it['productId']?.toString() ?? '';
          final name = it['productName']?.toString() ?? 'منتج';
          final sellPrice = toDouble(it['price']);
          final qty = toDouble(it['quantity']);

          final isCartonItem = it['isCarton'] == true;
          final entry = targetDayItems.putIfAbsent(
            '$name|${isCartonItem ? 'c' : 'u'}',
                () => <String, dynamic>{
              'name': name,
              'type': isCartonItem ? 'كرتون' : 'حبة',
              'quantity': 0.0,
              'revenue': 0.0,
            },
          );
          entry['quantity'] = (entry['quantity'] as double) + qty;
          entry['revenue'] = (entry['revenue'] as double) + (sellPrice * qty);

          final storedCost = toDouble(it['cost']);
          final isCarton = it['isCarton'] == true;
          final upc = unitsPerCartonMap[pid] ?? 1;
          final unitCost = storedCost > 0
              ? storedCost
              : (pid.isNotEmpty && buyPrices.containsKey(pid)
                  ? buyPrices[pid]! * (isCarton ? upc : 1)
                  : 0.0);

          if (sellPrice > 0 || unitCost > 0) {
            targetDayProfit += (sellPrice - unitCost) * qty;
          }
        }
      }

      final targetDayProducts = targetDayItems.values.toList();

      // أكثر المنتجات مبيعاً (تاريخي)
      final Map<String, double> salesCount = {};
      // ✅ الكرتون والحبة منفصلان (لا يُجمعان معاً لأن وحدتيهما مختلفتان)
      final Map<String, double> cartonSales = {};
      final Map<String, double> unitSales = {};
      for (final o in orders) {
        for (final it in o.items) {
          final name = (it['productName'] ?? '').toString();
          if (name.isEmpty) continue;
          final q = toDouble(it['quantity']);
          salesCount[name] = (salesCount[name] ?? 0.0) + q;
          if (it['isCarton'] == true) {
            cartonSales[name] = (cartonSales[name] ?? 0.0) + q;
          } else {
            unitSales[name] = (unitSales[name] ?? 0.0) + q;
          }
        }
      }

      List<Map<String, dynamic>> topOf(Map<String, double> m, String type) {
        final list = m.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        return list
            .take(5)
            .map((e) => <String, dynamic>{
          'name': e.key,
          'type': type,
          'quantity': e.value,
        })
            .toList();
      }

      final topCartonProducts = topOf(cartonSales, 'كرتون');
      final topUnitProducts = topOf(unitSales, 'حبة');

      final sorted = salesCount.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));

      final topProducts = sorted.take(5).map((e) => {
        'name': e.key,
        'quantity': e.value,
      }).toList();

      double sum(List<app_models.Order> l) =>
          l.fold(0.0, (s, o) => s + o.total);

      double sumPaid(List<app_models.Order> l) =>
          l.fold(0.0, (s, o) => s + o.paidAmount);

      double sumRemaining(List<app_models.Order> l) =>
          l.fold(0.0, (s, o) => s + ((o.total - o.paidAmount) > 0 ? (o.total - o.paidAmount) : 0.0));

      return {
        'totalOrders': orders.length,
        'todayOrders': todayOrdersList.length,
        'weekOrders': week.length,
        'monthOrders': month.length,
        'totalSales': sum(orders),
        'todaySales': sum(todayOrdersList),
        'todayPaid': sumPaid(todayOrdersList),
        'todayRemaining': sumRemaining(todayOrdersList),
        'weekSales': sum(week),
        'monthSales': sum(month),
        'topProducts': topProducts,
        'topCartonProducts': topCartonProducts,
        'topUnitProducts': topUnitProducts,

        // بيانات اليوم المختار (للبحث التاريخي)
        'targetDaySales': sum(targetDayOrders),
        'targetDayOrdersCount': targetDayOrders.length,
        'targetDayProfit': targetDayProfit,
        'targetDayProducts': targetDayProducts,
      };
    } catch (e) {
      debugPrint('❌ getStats: $e');
      return {
        'totalOrders': 0, 'todayOrders': 0, 'totalSales': 0.0,
        'targetDayProfit': 0.0, 'targetDayProducts': [],
      };
    }
  }

  // ══════════════════════════════════════════════════════
  //   📢 الإعلانات
  // ══════════════════════════════════════════════════════
  static Future<void> saveAnnouncement(
      app_models.AnnouncementModel a) async {
    await _db.collection('announcements').doc(a.id).set({
      'message': a.message,
      'type': a.type,
      'isActive': a.isActive,
      // ✅ Timestamp موحّد (وليس String) — يمنع أخطاء الترتيب
      'createdAt': Timestamp.fromDate(a.createdAt),
    });
    debugPrint('✅ إعلان محفوظ: ${a.id}');
  }

  /// ✅ بدون orderBy على السيرفر → لا يحتاج فهرس مركّب
  static Stream<List<app_models.AnnouncementModel>>
  getAnnouncementsStream() {
    return _db
        .collection('announcements')
        .where('isActive', isEqualTo: true)
        .snapshots()
        .map((snap) {
      final list = snap.docs
          .map((d) => app_models.AnnouncementModel.fromJson(_qDoc(d)))
          .toList();
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list;
    }).handleError((e) {
      debugPrint('❌ announcementsStream: $e');
    });
  }

  static Future<List<app_models.AnnouncementModel>>
  getAnnouncements() async {
    try {
      final snap = await _db
          .collection('announcements')
          .where('isActive', isEqualTo: true)
          .get();
      final list = snap.docs
          .map((d) => app_models.AnnouncementModel.fromJson(_qDoc(d)))
          .toList();
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list;
    } catch (e) {
      debugPrint('❌ getAnnouncements: $e');
      return [];
    }
  }

  static Future<void> deleteAnnouncement(String id) async {
    await _db.collection('announcements').doc(id).delete();
    debugPrint('🗑️ تم حذف الإعلان: $id');
  }



  // ══════════════════════════════════════════════════════
  //   🖼️ البانرات
  // ══════════════════════════════════════════════════════
  static Future<List<app_models.BannerModel>> getBanners() async {
    try {
      final snap = await _db
          .collection('banners')
          .where('isActive', isEqualTo: true)
          .get();
      final list = snap.docs
          .map((d) => app_models.BannerModel.fromJson(_qDoc(d)))
          .toList();
      list.sort((a, b) => a.order.compareTo(b.order));
      return list;
    } catch (e) {
      debugPrint('❌ getBanners: $e');
      return [];
    }
  }

  static Future<List<app_models.BannerModel>> getAllBanners() async {
    try {
      final snap = await _db.collection('banners').get();
      final list = snap.docs
          .map((d) => app_models.BannerModel.fromJson(_qDoc(d)))
          .toList();
      list.sort((a, b) => a.order.compareTo(b.order));
      return list;
    } catch (e) {
      debugPrint('❌ getAllBanners: $e');
      return [];
    }
  }

  static Stream<List<app_models.BannerModel>> getBannersStream() {
    return _db
        .collection('banners')
        .where('isActive', isEqualTo: true)
        .snapshots()
        .map((snap) {
      final list = snap.docs
          .map((d) => app_models.BannerModel.fromJson(_qDoc(d)))
          .toList();
      list.sort((a, b) => a.order.compareTo(b.order));
      return list;
    }).handleError((e) {
      debugPrint('❌ bannersStream: $e');
    });
  }

  static Future<void> saveBanner(app_models.BannerModel banner,
      {String? imagePath}) async {
    String url = banner.imageUrl;
    if (imagePath != null && imagePath.isNotEmpty) {
      final u = await uploadImage(imagePath, 'banners');
      if (u.isNotEmpty) url = u;
    }

    await _db.collection('banners').doc(banner.id).set({
      'title': banner.title,
      'subtitle': banner.subtitle,
      'imageUrl': url,
      'colorValue': _colorValue(banner.color),
      'iconCodePoint': banner.icon.codePoint,
      'iconFontFamily': banner.icon.fontFamily ?? 'MaterialIcons',
      'isActive': banner.isActive,
      'order': banner.order,
      'productId': banner.productId,
      'categoryId': banner.categoryId,
      'brandId': banner.brandId,
      'actionUrl': banner.actionUrl,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    debugPrint('✅ بانر محفوظ: ${banner.title}');
  }

  static Future<void> updateBannerStatus(
      String bannerId, bool isActive) async {
    await _db
        .collection('banners')
        .doc(bannerId)
        .update({'isActive': isActive});
  }

  static Future<void> deleteBanner(String bannerId) async {
    try {
      final doc = await _db.collection('banners').doc(bannerId).get();
      await deleteImageFromStorage(doc.data()?['imageUrl'] ?? '');
      await _db.collection('banners').doc(bannerId).delete();
      debugPrint('🗑️ تم حذف البانر: $bannerId');
    } catch (e) {
      debugPrint('❌ deleteBanner: $e');
      rethrow;
    }
  }

  // ══════════════════════════════════════════════════════
  //   👥 الزبائن والديون
  // ══════════════════════════════════════════════════════
  static Future<List<app_models.CustomerModel>> getCustomers() async {
    try {
      final snap = await _getQ(_db.collection('customers'));
      final list = snap.docs
          .map((d) => app_models.CustomerModel.fromJson(_qDoc(d)))
          .toList();
      list.sort((a, b) => a.name.compareTo(b.name));
      return list;
    } catch (e) {
      debugPrint('❌ getCustomers: $e');
      return [];
    }
  }

  static Stream<List<app_models.CustomerModel>> getCustomersStream() {
    return _db.collection('customers').snapshots().map((snap) {
      final list = snap.docs
          .map((d) => app_models.CustomerModel.fromJson(_qDoc(d)))
          .toList();
      list.sort((a, b) => a.name.compareTo(b.name));
      return list;
    }).handleError((e) {
      debugPrint('❌ customersStream: $e');
    });
  }

  static Stream<app_models.CustomerModel?> getCustomerStream(
      String customerId) {
    return _db
        .collection('customers')
        .doc(customerId)
        .snapshots()
        .map((doc) {
      if (!doc.exists) return null;
      return app_models.CustomerModel.fromJson(_doc(doc));
    }).handleError((e) {
      debugPrint('❌ customerStream: $e');
    });
  }

  static Future<app_models.CustomerModel?> getCustomerById(
      String customerId) async {
    try {
      if (customerId.isEmpty) return null;
      final doc = await _db.collection('customers').doc(customerId).get();
      if (!doc.exists) return null;
      return app_models.CustomerModel.fromJson(_doc(doc));
    } catch (e) {
      debugPrint('❌ getCustomerById: $e');
      return null;
    }
  }

  static Future<void> saveCustomer(app_models.CustomerModel customer) async {
    await _queued(_db.collection('customers').doc(customer.id).set({
      'name': customer.name,
      'phone': customer.phone,
      'address': customer.address ?? '',
      'balance': customer.balance,
      'visitDays': customer.visitDays,
      'createdAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true)));
    debugPrint('✅ زبون محفوظ: ${customer.name}');
  }

  static Future<void> updateCustomerInfo(
      app_models.CustomerModel customer) async {
    await _queued(_db.collection('customers').doc(customer.id).set({
      'name': customer.name,
      'phone': customer.phone,
      'address': customer.address ?? '',
      'visitDays': customer.visitDays,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true)));
    debugPrint('✏️ تم تعديل بيانات الزبون: ${customer.name}');
  }

  static Future<void> updateCustomerVisitDays(
      String customerId, List<String> visitDays) async {
    await _queued(_db.collection('customers').doc(customerId).set({
      'visitDays': visitDays,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true)));
    debugPrint('✏️ تم تعديل أيام الزيارة للزبون: $customerId');
  }

  static Future<void> deleteCustomer(String customerId) async {
    try {
      final batch = _db.batch();
      final txns = await _db
          .collection('debt_transactions')
          .where('customerId', isEqualTo: customerId)
          .get();
      for (final d in txns.docs) {
        batch.delete(d.reference);
      }
      batch.delete(_db.collection('customers').doc(customerId));
      await _commitQueued(batch);
      debugPrint('🗑️ تم حذف الزبون وسجل ديونه: $customerId');
    } catch (e) {
      debugPrint('❌ deleteCustomer: $e');
      rethrow;
    }
  }

  /// ✅ إضافة دين أو تسديد — يحدّث رصيد الزبون بشكل ذرّي (atomic)
  /// عبر معاملة Firestore، ويسجّل الحركة في سجل منفصل
  static Future<void> addDebtTransaction({
    required String customerId,
    required String type, // 'charge' (إضافة دين) أو 'payment' (تسديد)
    required double amount,
    String note = '',
    String? orderId, // ✅ إصلاح 4: ربط الحركة بالطلبية
  }) async {
    final txnId = DateTime.now().millisecondsSinceEpoch.toString();
    final customerRef = _db.collection('customers').doc(customerId);
    final txnRef = _db.collection('debt_transactions').doc(txnId);

    // ✅ batch + increment بدل runTransaction: المعاملات لا تعمل بدون إنترنت، أما هذه فتُحفظ محلياً
    // وتُزامَن لاحقاً، والزيادة (increment) تُدمَج صحيحاً حتى لو سجّل جهازان على نفس الزبون.
    final delta = type == 'payment' ? -amount : amount;
    final batch = _db.batch();
    batch.set(txnRef, {
      'customerId': customerId,
      'type': type,
      'amount': amount,
      'note': note,
      if (orderId != null && orderId.isNotEmpty) 'orderId': orderId,
      'createdAt': FieldValue.serverTimestamp(),
    });
    batch.update(customerRef, {
      'balance': FieldValue.increment(delta),
      'updatedAt': FieldValue.serverTimestamp(),
    });
    await _commitQueued(batch);
    debugPrint('✅ معاملة دين مسجّلة: $type $amount للزبون $customerId');
  }

  static final Set<String> _syncingOrders = {};

  /// ✅ تحديث الطلب أولاً ثم مزامنة الدين لضمان تطابق البيانات وعدم اختلاف الحالة في حال فشل التحديث
  static Future<double?> updateOrderAndSyncDebt(app_models.Order order) async {
    await updateFullOrder(order);
    final newRemaining = order.total - order.paidAmount;
    return await syncOrderDebt(orderId: order.id, newRemaining: newRemaining);
  }

  /// ✅ إصلاح 4: مزامنة دين الزبون عند تعديل الطلبية.
  /// تقارن الدين المسجّل فعلاً لهذه الطلبية في سجل الحركات بالدين الجديد
  /// وتسجّل الفرق فقط (إضافة دين أو تسديد). آمنة عند التكرار (لا تُسجّل شيئاً إن لم يتغير الدين).
  /// ترجع رصيد الزبون بعد المزامنة، أو null إذا لم تكن الطلبية مسجّلة على زبون.
  static Future<double?> syncOrderDebt({
    required String orderId,
    required double newRemaining,
  }) async {
    while (_syncingOrders.contains(orderId)) {
      await Future.delayed(const Duration(milliseconds: 100));
    }
    _syncingOrders.add(orderId);
    try {
      final snap = await _db
          .collection('debt_transactions')
          .where('orderId', isEqualTo: orderId)
          .get();

      String customerId = '';
      double recorded = 0;

      if (snap.docs.isNotEmpty) {
        for (final d in snap.docs) {
          final data = d.data();
          final cid = data['customerId']?.toString() ?? '';
          if (cid.isNotEmpty) customerId = cid;
          final amount = _d(data['amount']);
          recorded += data['type'] == 'payment' ? -amount : amount;
        }
      } else {
        // لم تسجّل حركات سابقة لهذه الطلبية (كانت مسددة بالكامل)
        final orderDoc = await _db.collection('orders').doc(orderId).get();
        if (orderDoc.exists) {
          final oData = orderDoc.data();
          final uid = oData?['userId']?.toString() ?? '';
          final phone = oData?['customerPhone']?.toString() ?? '';
          if (uid.isNotEmpty) {
            final cDoc = await _db.collection('customers').doc(uid).get();
            if (cDoc.exists) customerId = uid;
          }
          if (customerId.isEmpty && phone.isNotEmpty) {
            final cSnap = await _db
                .collection('customers')
                .where('phone', isEqualTo: phone)
                .limit(1)
                .get();
            if (cSnap.docs.isNotEmpty) {
              customerId = cSnap.docs.first.id;
            }
          }
        }
      }

      if (customerId.isEmpty) return null;

      final delta = newRemaining - recorded;
      if (delta.abs() > 0.05) {
        await addDebtTransaction(
          customerId: customerId,
          type: delta > 0 ? 'charge' : 'payment',
          amount: delta.abs(),
          note: 'تعديل فاتورة رقم #$orderId',
          orderId: orderId,
        );
      }

      final customer = await getCustomerById(customerId);
      return customer?.balance;
    } catch (e) {
      debugPrint('❌ syncOrderDebt: $e');
      rethrow;
    } finally {
      _syncingOrders.remove(orderId);
    }
  }

  static Future<List<app_models.DebtTransactionModel>>
  getCustomerTransactions(String customerId) async {
    try {
      final snap = await _db
          .collection('debt_transactions')
          .where('customerId', isEqualTo: customerId)
          .get();
      final list = snap.docs
          .map((d) => app_models.DebtTransactionModel.fromJson(_qDoc(d)))
          .toList();
      list.sort(_cmpTransactions);
      return list;
    } catch (e) {
      debugPrint('❌ getCustomerTransactions: $e');
      return [];
    }
  }

  static Stream<List<app_models.DebtTransactionModel>>
  getCustomerTransactionsStream(String customerId) {
    return _db
        .collection('debt_transactions')
        .where('customerId', isEqualTo: customerId)
        .snapshots()
        .map((snap) {
      final list = snap.docs
          .map((d) => app_models.DebtTransactionModel.fromJson(_qDoc(d)))
          .toList();
      list.sort(_cmpTransactions);
      return list;
    }).handleError((e) {
      debugPrint('❌ customerTransactionsStream: $e');
    });
  }

  static int _cmpTransactions(
      app_models.DebtTransactionModel a, app_models.DebtTransactionModel b) {
    final da = a.createdAt;
    final db = b.createdAt;
    if (da != null && db != null) return db.compareTo(da);
    if (da != null) return -1;
    if (db != null) return 1;
    return b.id.compareTo(a.id);
  }



  // 🧠 الربط الذكي للموردين (OCR)
  static Future<String?> getMappedProductId(String supplierText) async {
    try {
      final snap = await _db.collection('supplier_mappings').doc(supplierText).get();
      return snap.data()?['productId'];
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveSupplierMapping(String supplierText, String productId) async {
    await _db.collection('supplier_mappings').doc(supplierText).set({
      'productId': productId,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  // ══════════════════════════════════════════════════════════
  //   📦 نظام المشتريات وإدارة الموردين
  // ══════════════════════════════════════════════════════════
  static Future<List<app_models.SupplierModel>> getSuppliers({bool includeArchived = false}) async {
    final q = includeArchived
        ? _db.collection('suppliers')
        : _db.collection('suppliers').where('isArchived', isEqualTo: false);
    final snap = await _getQ(q);
    final list = snap.docs.map((doc) => app_models.SupplierModel.fromJson(doc.data())).toList();
    list.sort((a, b) => a.name.compareTo(b.name));
    return list;
  }

  static Stream<List<app_models.SupplierModel>> getSuppliersStream({bool includeArchived = false}) {
    final q = includeArchived
        ? _db.collection('suppliers')
        : _db.collection('suppliers').where('isArchived', isEqualTo: false);
    return q.snapshots().map((snap) {
      final list = snap.docs.map((doc) => app_models.SupplierModel.fromJson(doc.data())).toList();
      list.sort((a, b) => a.name.compareTo(b.name));
      return list;
    });
  }

  static Future<app_models.SupplierModel?> getSupplierById(String supplierId) async {
    if (supplierId.isEmpty) return null;
    final doc = await _getDocBounded(_db.collection('suppliers').doc(supplierId));
    if (!doc.exists || doc.data() == null) return null;
    return app_models.SupplierModel.fromJson(doc.data()!);
  }

  static Future<void> saveSupplier(app_models.SupplierModel supplier) async {
    final ref = _db.collection('suppliers').doc(supplier.id);
    final data = supplier.toJson();
    data['createdAt'] = FieldValue.serverTimestamp();
    data['updatedAt'] = FieldValue.serverTimestamp();
    await ref.set(data);
  }

  static Future<void> updateSupplierInfo(app_models.SupplierModel supplier) async {
    final ref = _db.collection('suppliers').doc(supplier.id);
    await ref.update({
      'name': supplier.name,
      'phone': supplier.phone,
      'notes': supplier.notes,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  static Future<void> archiveSupplier(String supplierId) async {
    final ref = _db.collection('suppliers').doc(supplierId);
    await ref.update({
      'isArchived': true,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// دالة مساعدة لدمج العناصر المكررة بنفس productId داخل وصل الشراء
  static List<Map<String, dynamic>> mergeInvoiceItems(List<Map<String, dynamic>> rawItems) {
    final Map<String, Map<String, dynamic>> mergedMap = {};

    for (final item in rawItems) {
      final pid = item['productId']?.toString() ?? '';
      if (pid.isEmpty) continue;

      final qty = toDouble(item['quantity']);
      final price = toDouble(item['purchasePrice']);
      final lineTotal = toDouble(item['total']) > 0 ? toDouble(item['total']) : (qty * price);

      if (mergedMap.containsKey(pid)) {
        final existing = mergedMap[pid]!;
        final oldQty = toDouble(existing['quantity']);
        final oldTotal = toDouble(existing['total']);

        final newQty = oldQty + qty;
        final newTotal = oldTotal + lineTotal;
        final avgPrice = newQty > 0 ? newTotal / newQty : price;

        existing['quantity'] = newQty;
        existing['total'] = newTotal;
        existing['purchasePrice'] = avgPrice;
        existing['price'] = avgPrice;
      } else {
        mergedMap[pid] = Map<String, dynamic>.from(item);
      }
    }

    return mergedMap.values.toList();
  }

  /// ✅ حفظ وصل الشراء: تجميع الكميات حسب المنتج + قراءات أولاً ثم كتابات في المعاملة
  static Future<void> savePurchaseInvoice(app_models.PurchaseInvoice invoice) async {
    final cleanItems = mergeInvoiceItems(invoice.items);
    final cleanInvoice = invoice.copyWith(items: cleanItems);

    // ── فحص البيانات قبل المعاملة ──
    if (cleanInvoice.supplierId.trim().isEmpty) {
      throw Exception('يرجى تحديد المورد');
    }
    if (cleanInvoice.items.isEmpty) {
      throw Exception('يرجى إضافة منتج واحد على الأقل في وصل الشراء');
    }
    for (final item in cleanInvoice.items) {
      final pid = item['productId']?.toString() ?? '';
      if (pid.trim().isEmpty) {
        throw Exception('يوجد عنصر بدون معرف منتج صالح');
      }
      final qty = toDouble(item['quantity']);
      final price = toDouble(item['purchasePrice']);
      if (qty <= 0) {
        throw Exception('كمية المنتج "${item['productName']}" يجب أن تكون أكبر من الصفر');
      }
      if (price < 0) {
        throw Exception('سعر شراء المنتج "${item['productName']}" لا يمكن أن يكون سالباً');
      }
    }

    final invoiceRef = _db.collection('purchases').doc(cleanInvoice.id);
    final supplierRef = _db.collection('suppliers').doc(cleanInvoice.supplierId);

    await _db.runTransaction((transaction) async {
      // ── 1. READS FIRST (جميع القراءات قبل أي كتابة) ──
      final invDoc = await transaction.get(invoiceRef);
      if (invDoc.exists) {
        debugPrint('⚠️ وصل الشراء محفوظ مسبقاً (${cleanInvoice.id}) — تم تخطي التكرار');
        return;
      }

      final supDoc = await transaction.get(supplierRef);
      if (!supDoc.exists) {
        throw Exception('المورد المحدد غير موجود في قاعدة البيانات');
      }

      // تجميع عناصر الوصل حسب productId لحساب المجموع الصافي لكل منتج
      final Map<String, double> groupedPieces = {};
      for (final item in cleanInvoice.items) {
        final pid = item['productId']?.toString() ?? '';
        final qty = toDouble(item['quantity']);
        final isCarton = item['isCarton'] == true;
        final isWeighed = item['isWeighed'] == true;
        final unitsPerCarton = toInt(item['unitsPerCarton'] ?? 1);

        final double piecesAdded = isWeighed
            ? qty
            : (isCarton ? (qty * (unitsPerCarton > 0 ? unitsPerCarton : 1)) : qty);

        groupedPieces[pid] = (groupedPieces[pid] ?? 0.0) + piecesAdded;
      }

      // قراءة مستند كل منتج فريد مرة واحدة فقط داخل المعاملة
      final productDocs = <String, DocumentSnapshot<Map<String, dynamic>>>{};
      for (final pid in groupedPieces.keys) {
        final pRef = _db.collection('products').doc(pid);
        final pDoc = await transaction.get(pRef);
        if (!pDoc.exists) {
          throw Exception('أحد المنتجات المطلوبة غير موجود في قاعدة البيانات');
        }
        productDocs[pid] = pDoc;
      }

      // ── 2. WRITES AFTER ALL READS ──
      // أ) تحديث المخزون مرة واحدة لكل منتج فريد
      for (final pid in groupedPieces.keys) {
        final pDoc = productDocs[pid]!;
        final currentStock = toDouble(pDoc.data()?['stockQuantity']);
        final piecesAdded = groupedPieces[pid]!;
        final newStock = currentStock + piecesAdded;

        final pRef = _db.collection('products').doc(pid);
        transaction.update(pRef, {
          'stockQuantity': newStock,
        });
      }

      // ب) تسجيل حركات المخزون لكل عنصر في الوصل
      for (final item in cleanInvoice.items) {
        final pid = item['productId']?.toString() ?? '';
        final pDoc = productDocs[pid];
        if (pDoc == null) continue;

        final qty = toDouble(item['quantity']);
        final isCarton = item['isCarton'] == true;
        final isWeighed = item['isWeighed'] == true;
        final unitsPerCarton = toInt(item['unitsPerCarton'] ?? 1);

        final double piecesAdded = isWeighed
            ? qty
            : (isCarton ? (qty * (unitsPerCarton > 0 ? unitsPerCarton : 1)) : qty);

        final currentStock = toDouble(pDoc.data()?['stockQuantity']);

        final movRef = _db.collection('stock_movements').doc();
        transaction.set(movRef, {
          'id': movRef.id,
          'productId': pid,
          'productName': pDoc.data()?['name'] ?? item['productName'],
          'arabicName': pDoc.data()?['arabicName'] ?? item['arabicName'],
          'quantityAdded': piecesAdded,
          'type': 'purchase',
          'purchaseInvoiceId': cleanInvoice.id,
          'supplierId': cleanInvoice.supplierId,
          'supplierName': cleanInvoice.supplierName,
          'stockBefore': currentStock,
          'stockAfter': currentStock + groupedPieces[pid]!,
          'date': cleanInvoice.date,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }

      // ج) تحديث رصيد المورد
      final curPurchases = toDouble(supDoc.data()?['totalPurchases']);
      final curPaid = toDouble(supDoc.data()?['totalPaid']);
      final curRemaining = toDouble(supDoc.data()?['totalRemaining']);

      transaction.update(supplierRef, {
        'totalPurchases': curPurchases + cleanInvoice.total,
        'totalPaid': curPaid + cleanInvoice.paidAmount,
        'totalRemaining': curRemaining + cleanInvoice.remainingAmount,
        'updatedAt': FieldValue.serverTimestamp(),
      });

      // د) حفظ وصل الشراء
      final invData = cleanInvoice.toJson();
      invData['createdAt'] = FieldValue.serverTimestamp();
      invData['updatedAt'] = FieldValue.serverTimestamp();
      transaction.set(invoiceRef, invData);

      // هـ) تسجيل دفعة الشراء المرفقة مع الوصل
      if (cleanInvoice.paidAmount > 0) {
        final payRef = _db.collection('supplier_payments').doc();
        transaction.set(payRef, {
          'id': payRef.id,
          'supplierId': cleanInvoice.supplierId,
          'purchaseInvoiceId': cleanInvoice.id,
          'type': 'payment',
          'amount': cleanInvoice.paidAmount,
          'paymentMethod': 'cash',
          'note': 'دفعة مع وصل الشراء #${cleanInvoice.shortId}',
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
    });
  }

  /// ✅ إلغاء وصل الشراء وعكس المخزون مع التجميع وفحص المخزون الفعلي من Firestore
  static Future<void> cancelPurchaseInvoice(app_models.PurchaseInvoice invoice) async {
    final invoiceRef = _db.collection('purchases').doc(invoice.id);
    final supplierRef = _db.collection('suppliers').doc(invoice.supplierId);

    await _db.runTransaction((transaction) async {
      // ── 1. READS FIRST (قراءة المستندات الحقيقية المخزنة في Firestore) ──
      final invDoc = await transaction.get(invoiceRef);
      if (!invDoc.exists) throw Exception('وصل الشراء غير موجود في قاعدة البيانات');
      final invData = invDoc.data() ?? {};

      final currentStatus = (invData['status'] ?? 'active').toString();
      if (currentStatus == 'cancelled') {
        throw Exception('وصل الشراء ملغى مسبقاً');
      }

      // استخراج البيانات الحقيقية للوصل من Firestore
      final savedInvoice = app_models.PurchaseInvoice.fromJson(invData);

      final supDoc = await transaction.get(supplierRef);
      if (!supDoc.exists) throw Exception('المورد المحدد غير موجود');

      // تجميع الكميات المطلوبة للخصم حسب productId
      final Map<String, double> groupedPiecesToSubtract = {};
      for (final item in savedInvoice.items) {
        final pid = item['productId']?.toString() ?? '';
        if (pid.isEmpty) continue;

        final qty = toDouble(item['quantity']);
        final isCarton = item['isCarton'] == true;
        final isWeighed = item['isWeighed'] == true;
        final unitsPerCarton = toInt(item['unitsPerCarton'] ?? 1);

        final double pieces = isWeighed
            ? qty
            : (isCarton ? (qty * (unitsPerCarton > 0 ? unitsPerCarton : 1)) : qty);

        groupedPiecesToSubtract[pid] = (groupedPiecesToSubtract[pid] ?? 0.0) + pieces;
      }

      // قراءة جميع مستندات المنتجات مرة واحدة
      final productDocs = <String, DocumentSnapshot<Map<String, dynamic>>>{};
      for (final pid in groupedPiecesToSubtract.keys) {
        final pRef = _db.collection('products').doc(pid);
        final pDoc = await transaction.get(pRef);
        if (!pDoc.exists) {
          throw Exception('أحد منتجات الوصل غير موجود في قاعدة البيانات');
        }
        productDocs[pid] = pDoc;
      }

      // ── 2. VALIDATION (فحص كفاية المخزون لكل منتج قبل إجراء أي خصم) ──
      for (final pid in groupedPiecesToSubtract.keys) {
        final pDoc = productDocs[pid]!;
        final currentStock = toDouble(pDoc.data()?['stockQuantity']);
        final needed = groupedPiecesToSubtract[pid]!;

        if (currentStock < needed) {
          final pName = pDoc.data()?['name'] ?? 'منتج';
          throw Exception(
            'تعذر إلغاء وصل الشراء: تم استهلاك كمية من المنتج "$pName" والمخزون الحالي ($currentStock) غير كافٍ لخصم الكمية المضافة ($needed)',
          );
        }
      }

      // ── 3. WRITES AFTER ALL READS ──
      // أ) خصم المخزون لكل منتج فريد
      for (final pid in groupedPiecesToSubtract.keys) {
        final pDoc = productDocs[pid]!;
        final currentStock = toDouble(pDoc.data()?['stockQuantity']);
        final needed = groupedPiecesToSubtract[pid]!;
        final newStock = currentStock - needed;

        final pRef = _db.collection('products').doc(pid);
        transaction.update(pRef, {
          'stockQuantity': newStock,
        });
      }

      // ب) تسجيل حركات إلغاء المخزون لكل عنصر
      for (final item in savedInvoice.items) {
        final pid = item['productId']?.toString() ?? '';
        final pDoc = productDocs[pid];
        if (pDoc == null) continue;

        final qty = toDouble(item['quantity']);
        final isCarton = item['isCarton'] == true;
        final isWeighed = item['isWeighed'] == true;
        final unitsPerCarton = toInt(item['unitsPerCarton'] ?? 1);

        final double pieces = isWeighed
            ? qty
            : (isCarton ? (qty * (unitsPerCarton > 0 ? unitsPerCarton : 1)) : qty);

        final currentStock = toDouble(pDoc.data()?['stockQuantity']);

        final movRef = _db.collection('stock_movements').doc();
        transaction.set(movRef, {
          'id': movRef.id,
          'productId': pid,
          'productName': pDoc.data()?['name'] ?? item['productName'],
          'arabicName': pDoc.data()?['arabicName'] ?? item['arabicName'],
          'quantityAdded': -pieces,
          'type': 'purchase_cancel',
          'purchaseInvoiceId': savedInvoice.id,
          'supplierId': savedInvoice.supplierId,
          'supplierName': savedInvoice.supplierName,
          'stockBefore': currentStock,
          'stockAfter': currentStock - groupedPiecesToSubtract[pid]!,
          'date': app_models.fmtDate(DateTime.now()),
          'createdAt': FieldValue.serverTimestamp(),
        });
      }

      // ج) عكس التأثير المالي على المورد
      final curPurchases = toDouble(supDoc.data()?['totalPurchases']);
      final curPaid = toDouble(supDoc.data()?['totalPaid']);
      final curRemaining = toDouble(supDoc.data()?['totalRemaining']);

      final newPurchases = (curPurchases - savedInvoice.total) < 0 ? 0.0 : (curPurchases - savedInvoice.total);
      final newPaid = (curPaid - savedInvoice.paidAmount) < 0 ? 0.0 : (curPaid - savedInvoice.paidAmount);
      final newRemaining = (curRemaining - savedInvoice.remainingAmount) < 0 ? 0.0 : (curRemaining - savedInvoice.remainingAmount);

      transaction.update(supplierRef, {
        'totalPurchases': newPurchases,
        'totalPaid': newPaid,
        'totalRemaining': newRemaining,
        'updatedAt': FieldValue.serverTimestamp(),
      });

      // د) تحديث حالة الوصل إلى cancelled
      transaction.update(invoiceRef, {
        'status': 'cancelled',
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  /// ✅ إضافة تسديد للمورد وتحديث رصيده ورصيد الوصل المرتبط به (إن وجد)
  static Future<void> addSupplierPayment({
    required String supplierId,
    required double amount,
    String? purchaseInvoiceId,
    String paymentMethod = 'cash',
    String note = '',
  }) async {
    if (amount <= 0 || supplierId.isEmpty) {
      throw Exception('يرجى إدخال مبلغ تسديد صحيح أكثر من الصفر');
    }
    final supplierRef = _db.collection('suppliers').doc(supplierId);
    final payRef = _db.collection('supplier_payments').doc();

    final DocumentReference<Map<String, dynamic>>? invoiceRef = (purchaseInvoiceId != null && purchaseInvoiceId.isNotEmpty)
        ? _db.collection('purchases').doc(purchaseInvoiceId)
        : null;

    // قراءة الوصولات النشطة المفتوحة المتبقي عليها دين في حالة الدفع العام
    List<DocumentSnapshot<Map<String, dynamic>>> openInvoiceDocs = [];
    if (invoiceRef == null) {
      final openSnap = await _db
          .collection('purchases')
          .where('supplierId', isEqualTo: supplierId)
          .where('status', isEqualTo: 'active')
          .get();
      openInvoiceDocs = openSnap.docs
          .where((d) => toDouble(d.data()?['remainingAmount']) > 0)
          .toList();
      openInvoiceDocs.sort((a, b) {
        final da = toDateTime(a.data()?['createdAt']) ?? DateTime.now();
        final db = toDateTime(b.data()?['createdAt']) ?? DateTime.now();
        return da.compareTo(db);
      });
    }

    await _db.runTransaction((transaction) async {
      // ── 1. READS FIRST (جميع القراءات في بداية المعاملة) ──
      final supDoc = await transaction.get(supplierRef);
      if (!supDoc.exists) throw Exception('المورد غير موجود في قاعدة البيانات');

      DocumentSnapshot<Map<String, dynamic>>? invDoc;
      if (invoiceRef != null) {
        invDoc = await transaction.get(invoiceRef);
        if (!invDoc.exists) throw Exception('وصل الشراء المرتبط غير موجود');
        final invData = invDoc.data() ?? {};
        final invStatus = (invData['status'] ?? 'active').toString();
        if (invStatus == 'cancelled') throw Exception('لا يمكن الدفع على وصل شراء ملغى');

        final invSupId = (invData['supplierId'] ?? '').toString();
        if (invSupId.isNotEmpty && invSupId != supplierId) {
          throw Exception('المورد المحدد لا يطابق المورد المسجل في وصل الشراء');
        }
      }

      final curPaid = toDouble(supDoc.data()?['totalPaid']);
      final curRemaining = toDouble(supDoc.data()?['totalRemaining']);

      // ── 2. VALIDATION & PREPARATION ──
      if (invDoc != null && invDoc.exists) {
        final invTotal = toDouble(invDoc.data()?['total']);
        final invPaid = toDouble(invDoc.data()?['paidAmount']);
        final invRemaining = invTotal - invPaid;

        if (amount > (invRemaining + 0.01)) {
          throw Exception(
            'المبلغ المدفوع (${amount.toStringAsFixed(2)} دج) أكبر من المتبقي على الوصل (${invRemaining.toStringAsFixed(2)} دج)',
          );
        }

        final newInvPaid = invPaid + amount;
        final newInvRemaining = (invTotal - newInvPaid) < 0 ? 0.0 : (invTotal - newInvPaid);

        transaction.update(invoiceRef!, {
          'paidAmount': newInvPaid,
          'remainingAmount': newInvRemaining,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      } else {
        if (curRemaining >= 0 && amount > (curRemaining + 0.01)) {
          throw Exception(
            'لا يمكن دفع مبلغ (${amount.toStringAsFixed(2)} دج) أكبر من الدين المتبقي للمورد (${curRemaining.toStringAsFixed(2)} دج)',
          );
        }

        // توزيع الدفعة العامة على الوصولات النشطة المفتوحة حسب الأقدمية FIFO
        double unallocatedAmount = amount;
        for (final openDoc in openInvoiceDocs) {
          if (unallocatedAmount <= 0) break;
          final freshDoc = await transaction.get(openDoc.reference);
          if (!freshDoc.exists) continue;
          final d = freshDoc.data() ?? {};
          if ((d['status'] ?? 'active').toString() == 'cancelled') continue;

          final invTotal = toDouble(d['total']);
          final invPaid = toDouble(d['paidAmount']);
          final invRem = toDouble(d['remainingAmount']);
          if (invRem <= 0) continue;

          final payForThisInvoice = unallocatedAmount > invRem ? invRem : unallocatedAmount;
          final newPaid = invPaid + payForThisInvoice;
          final newRem = (invTotal - newPaid) < 0 ? 0.0 : (invTotal - newPaid);

          transaction.update(openDoc.reference, {
            'paidAmount': newPaid,
            'remainingAmount': newRem,
            'updatedAt': FieldValue.serverTimestamp(),
          });

          unallocatedAmount -= payForThisInvoice;
        }
      }

      // ── 3. WRITES ──
      final newPaid = curPaid + amount;
      final newRemaining = (curRemaining - amount) < 0 ? 0.0 : (curRemaining - amount);

      transaction.update(supplierRef, {
        'totalPaid': newPaid,
        'totalRemaining': newRemaining,
        'updatedAt': FieldValue.serverTimestamp(),
      });

      transaction.set(payRef, {
        'id': payRef.id,
        'supplierId': supplierId,
        'purchaseInvoiceId': purchaseInvoiceId,
        'type': 'payment',
        'amount': amount,
        'paymentMethod': paymentMethod,
        'note': note.isNotEmpty ? note : 'تسديد حساب المورد',
        'createdAt': FieldValue.serverTimestamp(),
      });
    });
  }

  /// ✅ استعلام سجل حركات المخزون
  static Stream<List<Map<String, dynamic>>> getStockMovementsStream({String? productId}) {
    Query<Map<String, dynamic>> q = _db.collection('stock_movements');
    if (productId != null && productId.isNotEmpty) {
      q = q.where('productId', isEqualTo: productId);
    }
    return q.snapshots().map((snap) {
      final list = snap.docs.map((doc) {
        final d = doc.data();
        d['id'] = doc.id;
        return d;
      }).toList();
      list.sort((a, b) {
        final da = toDateTime(a['createdAt']);
        final db = toDateTime(b['createdAt']);
        if (da != null && db != null) return db.compareTo(da);
        return 0;
      });
      return list;
    });
  }

  static Stream<List<app_models.PurchaseInvoice>> getPurchaseInvoicesStream({String? supplierId}) {
    Query<Map<String, dynamic>> q = _db.collection('purchases');
    if (supplierId != null && supplierId.isNotEmpty) {
      q = q.where('supplierId', isEqualTo: supplierId);
    }
    return q.snapshots().map((snap) {
      final list = snap.docs
          .map((doc) => app_models.PurchaseInvoice.fromJson(doc.data()))
          .toList();
      list.sort((a, b) => (b.createdAt ?? DateTime.now()).compareTo(a.createdAt ?? DateTime.now()));
      return list;
    });
  }

  static Future<List<app_models.PurchaseInvoice>> getPurchaseInvoices({String? supplierId}) async {
    Query<Map<String, dynamic>> q = _db.collection('purchases');
    if (supplierId != null && supplierId.isNotEmpty) {
      q = q.where('supplierId', isEqualTo: supplierId);
    }
    final snap = await _getQ(q);
    final list = snap.docs
        .map((doc) => app_models.PurchaseInvoice.fromJson(doc.data()))
        .toList();
    list.sort((a, b) => (b.createdAt ?? DateTime.now()).compareTo(a.createdAt ?? DateTime.now()));
    return list;
  }

  static Stream<List<app_models.SupplierPaymentTransaction>> getSupplierPaymentsStream(String supplierId) {
    return _db
        .collection('supplier_payments')
        .where('supplierId', isEqualTo: supplierId)
        .snapshots()
        .map((snap) {
      final list = snap.docs
          .map((doc) => app_models.SupplierPaymentTransaction.fromJson(doc.data()))
          .toList();
      list.sort((a, b) => (b.createdAt ?? DateTime.now()).compareTo(a.createdAt ?? DateTime.now()));
      return list;
    });
  }
}