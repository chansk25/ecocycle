import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../models/marketplace_data.dart';
import '../models/marketplace_order.dart';
import 'error_messages.dart';

/// Text for marketplace failures: checkout errors carry their own message.
String marketplaceErrorMessage(Object error) =>
    error is MarketplaceCheckoutException
    ? error.message
    : friendlyErrorMessage(error);

class MarketplaceCheckoutException implements Exception {
  const MarketplaceCheckoutException(this.message, {this.checkoutId});
  final String? checkoutId;

  final String message;

  @override
  String toString() => message;
}

abstract class MarketplaceStore {
  Future<List<MarketplaceProduct>> loadProducts({bool admin = false});
  Future<List<RefurbishmentCandidate>> loadCandidates();
  Future<MarketplaceListingDraft?> loadListingDraft(String itemId);

  /// What was done to the device, for the product page. Null when there is
  /// nothing to show.
  Future<RefurbishmentNotes?> loadRefurbishmentNotes(String productId);

  /// Buyback price and refurbishment cost by product id. Admin only.
  Future<Map<String, ListingCost>> loadListingCosts();
  Future<String> uploadPhoto(Uint8List bytes);
  Future<void> publish({
    required String itemId,
    required String conditionAfter,
    required String repairNote,
    required double refurbishmentCost,
    required String productName,
    required double price,
    required String grade,
    required int? batteryHealth,
    required String diagnostics,
    required int warrantyMonths,
    String? imagePath,
    List<String>? extraImagePaths,
    List<String>? expectedExtraImagePaths,
  });
  Future<void> updateProduct({
    required MarketplaceProduct product,
    required String name,
    required double price,
    required String diagnostics,
    required int warrantyMonths,
    required String grade,
    required int? batteryHealth,
    required bool archived,
    String? imagePath,
    List<String>? extraImagePaths,
    List<String>? expectedExtraImagePaths,
  });
  Future<DeliveryRecipient> loadRecipient();
  Future<String> loadDeliveryAddress();
  Future<MarketplaceCheckoutLink> startCheckout(
    Map<String, int> cart,
    String deliveryAddress, {
    required DeliveryRecipient recipient,
    required int expectedTotalCents,
    String? rewardRedemptionId,
  });
  Future<MarketplaceCheckoutState> syncCheckout({String? checkoutId});
  Future<MarketplaceCheckoutState> cancelCheckout(String checkoutId);
  Future<List<MarketplaceOrder>> loadOrders({
    bool admin = false,
    String? orderId,
    String? returnId,
  });

  Future<List<String>> saveShipment(
    MarketplaceOrder order,
    String courier,
    String tracking, {
    String? reason,
    List<String> checked = const [],
  });
  Future<void> confirmDelivery(
    MarketplaceOrder order,
    DateTime deliveredAt,
    String basis,
  );
  Future<void> acknowledgeDelivery(String orderId);
  Future<void> withdrawReturn(String returnId);
  Future<void> requestReturn(String orderId, String reasonCode, String details);
  Future<String> cancelPaidOrder(String orderId, String reason);
  Future<void> issueReturnInstructions(
    ReturnRequest request,
    String address,
    String note,
  );
  Future<void> submitReturnShipment(
    ReturnRequest request,
    String courier,
    String tracking,
    String? proof,
  );
  Future<String> uploadReturnProof(String returnId, Uint8List bytes);
  Future<String> returnProofUrl(String path);
  Future<void> receiveReturn(String returnId);
  Future<void> inspectReturn(String returnId, bool passed, String note);
  Future<void> decideReturn(String returnId, bool approve, String? note);

  /// Refunds an approved request in full through Stripe. Returns false while
  /// Stripe is still processing it; calling again records it once it is done.
  Future<bool> refundReturn(String returnId);

  /// Records a refund an admin made in the Stripe Dashboard.
  Future<void> recordManualRefund(String returnId, String reference);
}

abstract interface class CheckoutReviewStore {
  Future<List<Map<String, dynamic>>> reviewQueue();
  Future<String> checkPayment(String checkoutId, {String? sessionId});
}

abstract interface class MarketplaceAccountSource {
  String? get cartOwner;
  Stream<String?> get cartOwnerChanges;
}

abstract interface class ParcelIssueStore {
  Future<void> reviewParcel(String orderId, {String? resolution});
}

class SupabaseMarketplaceStore
    implements
        MarketplaceStore,
        CheckoutReviewStore,
        MarketplaceAccountSource,
        ParcelIssueStore {
  const SupabaseMarketplaceStore(this.client);

  final SupabaseClient client;

  @override
  String? get cartOwner => client.auth.currentUser?.id;

  @override
  Stream<String?> get cartOwnerChanges => client.auth.onAuthStateChange
      .map((event) => event.session?.user.id)
      .distinct();

  @override
  Future<List<Map<String, dynamic>>> reviewQueue() async {
    final rows = await client.rpc('admin_checkout_review_queue');
    return (rows as List).cast<Map<String, dynamic>>();
  }

  @override
  Future<String> checkPayment(String checkoutId, {String? sessionId}) async {
    final result = await client.functions.invoke(
      'marketplace-review',
      body: {'checkout_id': checkoutId, 'session_id': ?sessionId},
    );
    return result.data['state'] as String;
  }

  String get _userId =>
      client.auth.currentUser?.id ?? (throw StateError('Please log in again.'));

  @override
  Future<List<MarketplaceProduct>> loadProducts({bool admin = false}) async {
    _userId;
    var query = client.from('marketplace_product').select();
    if (!admin) query = query.eq('product_status', 'available');
    final rows = await query.order('created_at', ascending: false);
    return rows.map(_productFromRow).toList();
  }

  MarketplaceProduct _productFromRow(Map<String, dynamic> row) {
    final path = row['image_path'] as String?;
    return MarketplaceProduct.fromMap(
      row,
      imageUrl: path == null
          ? null
          : client.storage.from('ecocycle-marketplace').getPublicUrl(path),
      extraImageUrls: {
        for (final path
            in (row['extra_image_paths'] as List? ?? const []).cast<String>())
          if (!demoIphoneGallery.contains(path))
            path: client.storage
                .from('ecocycle-marketplace')
                .getPublicUrl(path),
      },
      imageAsset: marketplaceDemoImage(row['product_id'] as String),
    );
  }

  @override
  Future<List<RefurbishmentCandidate>> loadCandidates() async {
    _userId;
    final rows =
        await client.rpc('admin_marketplace_candidates') as List<dynamic>;
    return rows
        .map(
          (row) => RefurbishmentCandidate.fromMap(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .toList();
  }

  @override
  Future<MarketplaceListingDraft?> loadListingDraft(String itemId) async {
    _userId;
    final row = await client
        .from('marketplace_product')
        .select()
        .eq('item_id', itemId)
        .maybeSingle();
    if (row == null) return null;
    final refurbishment = await client
        .from('refurbishment_record')
        .select('condition_after,repair_note,refurbishment_cost')
        .eq('refurbishment_id', row['refurbishment_id'])
        .single();
    return MarketplaceListingDraft(
      product: _productFromRow(row),
      conditionAfter: refurbishment['condition_after'] as String? ?? '',
      repairNote: refurbishment['repair_note'] as String? ?? '',
      refurbishmentCost: (refurbishment['refurbishment_cost'] as num)
          .toDouble(),
    );
  }

  /// PostgREST's answer while refurbishment_visibility_20261206.sql has not
  /// been run yet. The pages then show what they showed before.
  static bool _notInstalled(PostgrestException error) =>
      error.code == 'PGRST202';

  @override
  Future<RefurbishmentNotes?> loadRefurbishmentNotes(String productId) async {
    _userId;
    try {
      final row = await client.rpc(
        'marketplace_refurbishment_notes',
        params: {'p_product_id': productId},
      );
      if (row == null) return null;
      final notes = RefurbishmentNotes.fromMap(
        Map<String, dynamic>.from(row as Map),
      );
      return notes.isEmpty ? null : notes;
    } on PostgrestException catch (error) {
      if (_notInstalled(error)) return null;
      rethrow;
    }
  }

  @override
  Future<Map<String, ListingCost>> loadListingCosts() async {
    _userId;
    try {
      final rows = await client.rpc('admin_marketplace_costs') as List<dynamic>;
      return {
        for (final row in rows.map((r) => Map<String, dynamic>.from(r as Map)))
          row['product_id'] as String: ListingCost.fromMap(row),
      };
    } on PostgrestException catch (error) {
      if (_notInstalled(error)) return const {};
      rethrow;
    }
  }

  @override
  Future<String> uploadPhoto(Uint8List bytes) async {
    final source = img.decodeImage(bytes);
    if (source == null) throw const FormatException('Choose a valid image.');
    final oriented = img.bakeOrientation(source);
    final scaled = oriented.width > 1200
        ? img.copyResize(oriented, width: 1200)
        : oriented;
    final jpeg = Uint8List.fromList(img.encodeJpg(scaled, quality: 82));
    if (jpeg.lengthInBytes > 5242880) {
      throw const FormatException('Product photo must be under 5 MB.');
    }
    final path = '$_userId/${const Uuid().v4()}.jpg';
    await client.storage
        .from('ecocycle-marketplace')
        .uploadBinary(
          path,
          jpeg,
          fileOptions: const FileOptions(contentType: 'image/jpeg'),
        );
    return path;
  }

  @override
  Future<void> publish({
    required String itemId,
    required String conditionAfter,
    required String repairNote,
    required double refurbishmentCost,
    required String productName,
    required double price,
    required String grade,
    required int? batteryHealth,
    required String diagnostics,
    required int warrantyMonths,
    String? imagePath,
    List<String>? extraImagePaths,
    List<String>? expectedExtraImagePaths,
  }) async {
    _userId;
    await client.rpc(
      extraImagePaths == null
          ? 'admin_publish_marketplace_product'
          : 'admin_publish_marketplace_product_gallery',
      params: {
        if (extraImagePaths != null) ...{
          'p_extra_image_paths': extraImagePaths,
          'p_expected_extra_paths': expectedExtraImagePaths,
        },
        'p_item_id': itemId,
        'p_condition_after': conditionAfter,
        'p_repair_note': repairNote,
        'p_refurbishment_cost': refurbishmentCost,
        'p_product_name': productName,
        'p_price': price,
        'p_grade': grade,
        'p_battery_health_pct': batteryHealth,
        'p_diagnostics': diagnostics,
        'p_warranty_months': warrantyMonths,
        'p_image_path': imagePath,
      },
    );
  }

  @override
  Future<void> updateProduct({
    required MarketplaceProduct product,
    required String name,
    required double price,
    required String diagnostics,
    required int warrantyMonths,
    required String grade,
    required int? batteryHealth,
    required bool archived,
    String? imagePath,
    List<String>? extraImagePaths,
    List<String>? expectedExtraImagePaths,
  }) async {
    _userId;
    await client.rpc(
      extraImagePaths == null
          ? 'admin_update_marketplace_product'
          : 'admin_update_marketplace_product_gallery',
      params: {
        if (extraImagePaths != null) ...{
          'p_extra_image_paths': extraImagePaths,
          'p_expected_extra_paths': expectedExtraImagePaths,
        },
        'p_product_id': product.productId,
        'p_product_name': name,
        'p_price': price,
        'p_diagnostics': diagnostics,
        'p_warranty_months': warrantyMonths,
        'p_image_path': imagePath ?? product.imagePath,
        'p_grade': grade,
        'p_battery_health_pct': batteryHealth,
        'p_archive': archived,
      },
    );
  }

  @override
  Future<DeliveryRecipient> loadRecipient() async {
    final row = await client
        .from('profiles')
        .select('display_name,phone')
        .eq('id', _userId)
        .single();
    return DeliveryRecipient(
      row['display_name'] as String? ?? '',
      row['phone'] as String? ?? '',
      '',
    );
  }

  @override
  Future<String> loadDeliveryAddress() async {
    final row = await client
        .from('customer')
        .select('default_address')
        .eq('user_id', _userId)
        .single();
    return row['default_address'] as String? ?? '';
  }

  @override
  Future<MarketplaceCheckoutLink> startCheckout(
    Map<String, int> cart,
    String deliveryAddress, {
    required DeliveryRecipient recipient,
    required int expectedTotalCents,
    String? rewardRedemptionId,
  }) async {
    _userId;
    late final FunctionResponse response;
    try {
      response = await client.functions.invoke(
        'marketplace-checkout',
        body: {
          'items': [
            for (final entry in cart.entries)
              {'product_id': entry.key, 'quantity': entry.value},
          ],
          'delivery_address': deliveryAddress.trim(),
          'recipient': {
            'name': recipient.name.trim(),
            'phone': recipient.phone.trim(),
            'postcode': recipient.postcode.trim(),
          },
          'expected_total_cents': expectedTotalCents,
          'reward_redemption_id': ?rewardRedemptionId,
        },
      );
    } on FunctionException catch (error) {
      if (error.status == 404) {
        throw const MarketplaceCheckoutException(
          'Payment service is not deployed in this Supabase project yet. '
          'Deploy marketplace-checkout before trying again.',
        );
      }
      final details = error.details;
      throw MarketplaceCheckoutException(
        details is Map && details['error'] is String
            ? details['error'] as String
            : 'Could not start secure payment. Please try again.',
        checkoutId: details is Map ? details['checkout_id'] as String? : null,
      );
    }
    if (response.status < 200 || response.status >= 300) {
      final data = response.data;
      throw MarketplaceCheckoutException(
        data is Map && data['error'] is String
            ? data['error'] as String
            : 'Could not start secure payment. Please try again.',
        checkoutId: data is Map ? data['checkout_id'] as String? : null,
      );
    }
    final data = Map<String, dynamic>.from(response.data as Map);
    return MarketplaceCheckoutLink(
      data['checkout_id'] as String,
      Uri.parse(data['url'] as String),
    );
  }

  @override
  Future<MarketplaceCheckoutState> syncCheckout({String? checkoutId}) async {
    _userId;
    late final FunctionResponse response;
    try {
      response = await client.functions.invoke(
        'marketplace-sync',
        body: {'checkout_id': ?checkoutId},
      );
    } on FunctionException catch (error) {
      if (error.status == 404 &&
          !(error.details is Map && error.details['error'] is String)) {
        throw const MarketplaceCheckoutException(
          'Payment status service is not deployed yet. Deploy marketplace-sync '
          'to verify the Stripe payment before paying again.',
        );
      }
      final details = error.details;
      throw MarketplaceCheckoutException(
        details is Map && details['error'] is String
            ? details['error'] as String
            : 'Could not verify payment. Do not pay again; retry shortly.',
      );
    }
    if (response.status < 200 || response.status >= 300) {
      final data = response.data;
      throw MarketplaceCheckoutException(
        data is Map && data['error'] is String
            ? data['error'] as String
            : 'Could not verify payment. Do not pay again; retry shortly.',
      );
    }
    return MarketplaceCheckoutState.fromMap(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  @override
  Future<MarketplaceCheckoutState> cancelCheckout(String checkoutId) async {
    _userId;
    late final FunctionResponse response;
    try {
      response = await client.functions.invoke(
        'marketplace-cancel',
        body: {'checkout_id': checkoutId},
      );
    } on FunctionException catch (error) {
      if (error.status == 404 &&
          !(error.details is Map && error.details['error'] is String)) {
        throw const MarketplaceCheckoutException(
          'Checkout cancellation is not deployed yet. '
          'Deploy marketplace-cancel before trying again.',
        );
      }
      final details = error.details;
      throw MarketplaceCheckoutException(
        details is Map && details['error'] is String
            ? details['error'] as String
            : 'Could not cancel checkout. Please try again.',
      );
    }
    if (response.status < 200 || response.status >= 300) {
      final data = response.data;
      throw MarketplaceCheckoutException(
        data is Map && data['error'] is String
            ? data['error'] as String
            : 'Could not cancel checkout. Please try again.',
      );
    }
    return MarketplaceCheckoutState.fromMap(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  static const _orderColumns =
      '*,'
      'order_item(order_item_id,order_id,product_id,quantity,price,subtotal,product_snapshot,'
      'marketplace_product(product_name,grade,capacity,warranty_months,image_path,category)),'
      'payment(payment_id,order_id,payment_method,amount,payment_status,paid_at,transaction_ref)';

  @override
  Future<List<MarketplaceOrder>> loadOrders({
    bool admin = false,
    String? orderId,
    String? returnId,
  }) async {
    _userId;
    try {
      var query = client
          .from('orders')
          .select(
            '$_orderColumns,courier_name,tracking_no,refund_voucher_outcome,'
            'return_request(return_id,order_id,request_type,reason_code,details,'
            'status,admin_note,decided_at,refund_amount,refund_ref,refunded_at,'
            'requested_at,received_at,inspected_at,inspection_passed,inspection_note,'
            'return_address,ship_by,return_courier,return_tracking_no,return_sent_at,shipping_proof_path,refund_started_at,'
            'refund_state,refund_error,stripe_refund_id)',
          );
      if (orderId != null) query = query.eq('order_id', orderId);
      if (returnId != null) {
        query = query.eq('return_request.return_id', returnId);
      }
      final rows = await query
          // Newest request first: the order shows its latest one.
          .order(
            'requested_at',
            referencedTable: 'return_request',
            ascending: false,
          )
          .order('created_at', ascending: false);
      return rows
          .map(
            (row) => MarketplaceOrder.fromMap(
              row,
              imageUrlForPath: (path) => client.storage
                  .from('ecocycle-marketplace')
                  .getPublicUrl(path),
            ),
          )
          .toList();
    } on PostgrestException catch (error) {
      // Refund and inspection controls require the marketplace feedback migration.
      final missing =
          const {'42703', 'PGRST200', 'PGRST100'}.contains(error.code) ||
          error.message.contains('42703');
      if (!missing) rethrow;
      throw const MarketplaceCheckoutException(
        'Marketplace update is required before orders can be loaded. Contact support.',
      );
    }
  }

  @override
  Future<List<String>> saveShipment(
    MarketplaceOrder order,
    String courier,
    String tracking, {
    String? reason,
    List<String> checked = const [],
  }) async {
    final result = await client.rpc(
      'admin_save_marketplace_shipment',
      params: {
        'p_order_id': order.orderId,
        'p_courier': courier,
        'p_tracking_no': tracking,
        'p_expected_courier': order.courierName,
        'p_expected_tracking': order.trackingNo,
        'p_reason': reason,
        'p_checked': checked,
      },
    );
    return (result as List).cast<String>();
  }

  @override
  Future<void> confirmDelivery(
    MarketplaceOrder order,
    DateTime deliveredAt,
    String basis,
  ) async {
    await client.rpc(
      'admin_confirm_marketplace_delivery',
      params: {
        'p_order_id': order.orderId,
        'p_delivered_at': deliveredAt.toUtc().toIso8601String(),
        'p_basis': basis,
        'p_expected_courier': order.courierName,
        'p_expected_tracking': order.trackingNo,
      },
    );
  }

  @override
  Future<void> reviewParcel(String orderId, {String? resolution}) async {
    await client.rpc(
      'review_parcel_receipt',
      params: {
        'p_order_id': orderId,
        'p_resolve': resolution != null,
        'p_note': resolution,
      },
    );
  }

  @override
  Future<void> acknowledgeDelivery(String orderId) async {
    _userId;
    await client.rpc(
      'customer_acknowledge_delivery',
      params: {'p_order_id': orderId},
    );
  }

  @override
  Future<void> withdrawReturn(String returnId) async {
    _userId;
    await client.rpc(
      'customer_withdraw_return',
      params: {'p_return_id': returnId},
    );
  }

  @override
  Future<void> requestReturn(
    String orderId,
    String reasonCode,
    String details,
  ) async {
    _userId;
    await client.rpc(
      'customer_request_return',
      params: {
        'p_order_id': orderId,
        'p_reason_code': reasonCode,
        'p_details': details.trim(),
      },
    );
  }

  @override
  Future<void> decideReturn(String returnId, bool approve, String? note) async {
    _userId;
    await client.rpc(
      'admin_decide_return',
      params: {
        'p_return_id': returnId,
        'p_approve': approve,
        'p_note': note?.trim(),
      },
    );
  }

  @override
  Future<bool> refundReturn(String returnId) => _refund(returnId);

  Future<bool> _refund(String returnId, {String? verifyRefundId}) async {
    _userId;
    late final FunctionResponse response;
    try {
      response = await client.functions.invoke(
        'marketplace-refund',
        body: {'return_id': returnId, 'verify_refund_id': ?verifyRefundId},
      );
    } on FunctionException catch (error) {
      final details = error.details;
      if (error.status == 404 &&
          !(details is Map && details['error'] is String)) {
        throw const MarketplaceCheckoutException(
          'Stripe refunds are not deployed yet. Deploy marketplace-refund, '
          'or refund in the Stripe Dashboard and record it here.',
        );
      }
      throw MarketplaceCheckoutException(
        details is Map && details['error'] is String
            ? details['error'] as String
            : 'Could not refund. Please try again.',
      );
    }
    if (response.status < 200 || response.status >= 300) {
      final data = response.data;
      throw MarketplaceCheckoutException(
        data is Map && data['error'] is String
            ? data['error'] as String
            : 'Could not refund. Please try again.',
      );
    }
    final data = response.data;
    if (data is Map && data['state'] == 'refunded') return true;
    if (data is Map && ['pending', 'requires_action'].contains(data['state'])) {
      return false;
    }
    throw const MarketplaceCheckoutException(
      'Stripe refund was not confirmed. Refresh and check again.',
    );
  }

  @override
  Future<void> recordManualRefund(String returnId, String reference) async {
    if (!await _refund(returnId, verifyRefundId: reference.trim())) {
      throw const MarketplaceCheckoutException(
        'Stripe refund is still pending. It has not been recorded as successful.',
      );
    }
  }

  @override
  Future<String> cancelPaidOrder(String orderId, String reason) async =>
      await client.rpc(
            'admin_cancel_marketplace_order',
            params: {'p_order_id': orderId, 'p_reason': reason.trim()},
          )
          as String;

  @override
  Future<void> issueReturnInstructions(
    ReturnRequest request,
    String address,
    String note,
  ) async {
    await client.rpc(
      'admin_issue_return_instructions',
      params: {
        'p_return_id': request.returnId,
        'p_address': address.trim(),
        'p_note': note.trim(),
        'p_expected_deadline': request.shipBy?.toUtc().toIso8601String(),
      },
    );
  }

  @override
  Future<void> submitReturnShipment(
    ReturnRequest request,
    String courier,
    String tracking,
    String? proof,
  ) async {
    await client.rpc(
      'customer_submit_return_shipment',
      params: {
        'p_return_id': request.returnId,
        'p_courier': courier.trim(),
        'p_tracking': tracking.trim(),
        'p_proof': proof,
        'p_expected_courier': request.returnCourier,
        'p_expected_tracking': request.returnTracking,
      },
    );
  }

  @override
  Future<String> uploadReturnProof(String returnId, Uint8List bytes) async {
    if (bytes.length < 4 || bytes.length > 5 * 1024 * 1024) {
      throw const MarketplaceCheckoutException(
        'Choose a JPEG or PNG under 5 MB.',
      );
    }
    final jpeg = bytes[0] == 255 && bytes[1] == 216;
    if (!jpeg &&
        !(bytes[0] == 137 &&
            bytes[1] == 80 &&
            bytes[2] == 78 &&
            bytes[3] == 71)) {
      throw const MarketplaceCheckoutException(
        'Choose a JPEG or PNG postage receipt.',
      );
    }
    final path =
        '$_userId/$returnId/${const Uuid().v4()}.${jpeg ? 'jpg' : 'png'}';
    await client.storage
        .from('ecocycle-return-proofs')
        .uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            contentType: jpeg ? 'image/jpeg' : 'image/png',
          ),
        );
    return path;
  }

  @override
  Future<String> returnProofUrl(String path) =>
      client.storage.from('ecocycle-return-proofs').createSignedUrl(path, 300);
  @override
  Future<void> receiveReturn(String returnId) async {
    await client.rpc(
      'admin_receive_marketplace_return',
      params: {'p_return_id': returnId},
    );
  }

  @override
  Future<void> inspectReturn(String returnId, bool passed, String note) async {
    await client.rpc(
      'admin_inspect_marketplace_return',
      params: {
        'p_return_id': returnId,
        'p_passed': passed,
        'p_note': note.trim(),
      },
    );
  }
}
