import 'marketplace_data.dart';

String paymentMethodLabel(String method) => switch (method) {
  'stripe_checkout' => 'Stripe Checkout',
  '' => 'Online payment',
  _ => method,
};

class MarketplaceOrder {
  const MarketplaceOrder({
    required this.orderId,
    required this.totalAmount,
    required this.status,
    required this.createdAt,
    required this.deliveryAddress,
    required this.items,
    this.customerId = '',
    this.subtotalCents,
    this.discountCents = 0,
    this.redemptionId,
    this.checkoutId = '',
    this.shippedAt,
    this.completedAt,
    this.payment,
    this.courierName,
    this.trackingNo,
    this.returnRequest,
  });

  final String orderId;
  final String customerId;
  final int? subtotalCents;
  final int discountCents;
  final String? redemptionId;
  final double totalAmount;
  final String status;
  final DateTime createdAt;
  final String deliveryAddress;
  final String checkoutId;
  final DateTime? shippedAt;
  final DateTime? completedAt;
  final List<MarketplaceOrderItem> items;
  final MarketplacePayment? payment;
  final String? courierName;
  final String? trackingNo;
  final ReturnRequest? returnRequest;
  String? get paymentStatus => payment?.paymentStatus;
  String? get transactionRef => payment?.transactionRef;

  bool get isPaid => payment?.paymentStatus == 'paid';

  bool get readyToShip =>
      isPaid &&
      status == 'processing' &&
      shippedAt == null &&
      (returnRequest == null || returnRequest!.status == 'rejected');
  bool get needsReturnDecision => returnRequest?.status == 'requested';

  /// What the customer may ask for now: cancel before shipping, or return
  /// within [returnWindow] of delivery. The server checks the same rules.
  /// [returnRequest] is the latest request; a declined cancellation does not
  /// stop a later return, but each type can be asked for once.
  String? requestTypeAvailable({DateTime? now}) {
    final latest = returnRequest;
    if (!isPaid || (latest != null && latest.status != 'rejected')) {
      return null;
    }
    String? kind;
    final delivered = completedAt;
    if (status == 'processing') {
      kind = 'cancel';
    } else if (status == 'completed' &&
        delivered != null &&
        (now ?? DateTime.now()).isBefore(delivered.add(returnWindow))) {
      kind = 'return';
    }
    return kind == latest?.requestType ? null : kind;
  }

  factory MarketplaceOrder.fromMap(
    Map<String, dynamic> row, {
    String Function(String path)? imageUrlForPath,
  }) {
    final rawItems = row['order_item'] as List<dynamic>? ?? [];
    final payment = _single(row['payment']);
    final returnRequest = _single(row['return_request']);
    return MarketplaceOrder(
      orderId: row['order_id'] as String,
      customerId: row['customer_id'] as String? ?? '',
      totalAmount: (row['total_amount'] as num).toDouble(),
      subtotalCents: row['subtotal_cents'] as int?,
      discountCents: row['discount_cents'] as int? ?? 0,
      redemptionId: row['redemption_id'] as String?,
      status: row['order_status'] as String,
      createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
      deliveryAddress: row['delivery_address'] as String,
      checkoutId: row['checkout_id'] as String? ?? '',
      shippedAt: row['shipped_at'] == null
          ? null
          : DateTime.parse(row['shipped_at'] as String).toLocal(),
      completedAt: row['completed_at'] == null
          ? null
          : DateTime.parse(row['completed_at'] as String).toLocal(),
      items: rawItems
          .map(
            (item) => MarketplaceOrderItem.fromMap(
              item as Map<String, dynamic>,
              imageUrlForPath: imageUrlForPath,
            ),
          )
          .toList(),
      payment: payment == null ? null : MarketplacePayment.fromMap(payment),
      courierName: row['courier_name'] as String?,
      trackingNo: row['tracking_no'] as String?,
      returnRequest: returnRequest == null
          ? null
          : ReturnRequest.fromMap(returnRequest),
    );
  }
}

/// A one-to-one embed arrives as an object, or as a list from older APIs.
Map<String, dynamic>? _single(Object? value) => switch (value) {
  Map<String, dynamic> map => map,
  Map map => Map<String, dynamic>.from(map),
  List<dynamic> list when list.isNotEmpty => Map<String, dynamic>.from(
    list.first as Map,
  ),
  _ => null,
};

const returnWindow = Duration(days: 7);

const returnReasons = <String, String>{
  'changed_mind': 'Changed my mind',
  'not_as_described': 'Not as described',
  'defective': 'Faulty or not working',
  'damaged_in_delivery': 'Damaged in delivery',
  'other': 'Other reason',
};

/// Couriers offered when shipping; any other name can be typed.
const malaysianCouriers = <String>[
  'J&T Express',
  'Pos Laju',
  'Ninja Van',
  'DHL eCommerce',
  'City-Link Express',
  'GDEX',
  'SPX Express',
];

/// A cancellation (before shipping) or return (after delivery) request and
/// its refund (Project 1 Figure 4.27, return_request).
class ReturnRequest {
  const ReturnRequest({
    required this.returnId,
    required this.orderId,
    required this.requestType,
    required this.reasonCode,
    required this.details,
    required this.status,
    required this.requestedAt,
    this.adminNote,
    this.decidedAt,
    this.refundAmount,
    this.refundRef,
    this.refundedAt,
    this.receivedAt,
    this.inspectedAt,
    this.inspectionPassed,
    this.inspectionNote,
    this.refundState = 'none',
    this.refundError,
    this.stripeRefundId,
  });

  factory ReturnRequest.fromMap(Map<String, dynamic> row) => ReturnRequest(
    returnId: row['return_id'] as String,
    orderId: row['order_id'] as String? ?? '',
    requestType: row['request_type'] as String,
    reasonCode: row['reason_code'] as String,
    details: row['details'] as String? ?? '',
    status: row['status'] as String,
    requestedAt: DateTime.parse(row['requested_at'] as String).toLocal(),
    adminNote: row['admin_note'] as String?,
    decidedAt: row['decided_at'] == null
        ? null
        : DateTime.parse(row['decided_at'] as String).toLocal(),
    refundAmount: (row['refund_amount'] as num?)?.toDouble(),
    refundRef: row['refund_ref'] as String?,
    receivedAt: DateTime.tryParse(
      row['received_at'] as String? ?? '',
    )?.toLocal(),
    inspectedAt: DateTime.tryParse(
      row['inspected_at'] as String? ?? '',
    )?.toLocal(),
    inspectionPassed: row['inspection_passed'] as bool?,
    inspectionNote: row['inspection_note'] as String?,
    refundState: row['refund_state'] as String? ?? 'none',
    refundError: row['refund_error'] as String?,
    stripeRefundId: row['stripe_refund_id'] as String?,
    refundedAt: row['refunded_at'] == null
        ? null
        : DateTime.parse(row['refunded_at'] as String).toLocal(),
  );

  final String returnId;
  final String orderId;
  final String requestType;
  final String reasonCode;
  final String details;
  final String status;
  final DateTime requestedAt;
  final String? adminNote;
  final DateTime? decidedAt;
  final double? refundAmount;
  final String? refundRef;
  final DateTime? refundedAt;
  final DateTime? receivedAt;
  final DateTime? inspectedAt;
  final bool? inspectionPassed;
  final String? inspectionNote;
  final String refundState;
  final String? refundError;
  final String? stripeRefundId;

  bool get isCancel => requestType == 'cancel';
  bool get isOpen => status == 'requested' || status == 'approved';
  String get typeLabel => isCancel ? 'Cancellation' : 'Return';
  String get reasonLabel => returnReasons[reasonCode] ?? reasonCode;
  String get statusLabel => switch (status) {
    'requested' => 'Waiting for review',
    'approved' => 'Approved · refund in progress',
    'rejected' => 'Declined',
    'refunded' => 'Refunded',
    _ => status,
  };
}

class MarketplaceOrderItem {
  const MarketplaceOrderItem({
    required this.productId,
    required this.productName,
    required this.quantity,
    required this.price,
    required this.subtotal,
    this.orderItemId = '',
    this.orderId = '',
    this.grade,
    this.capacity,
    this.warrantyMonths = 0,
    this.imagePath,
    this.imageUrl,
    this.imageAsset = '',
    this.category = 'Smartphone',
  });

  final String productId;
  final String orderItemId;
  final String orderId;
  final String productName;
  final int quantity;
  final double price;
  final double subtotal;
  final String? grade;
  final String? capacity;
  final int warrantyMonths;
  // Display projections of existing product fields; not order_item columns.
  final String? imagePath;
  final String? imageUrl;
  final String imageAsset;
  final String category;

  factory MarketplaceOrderItem.fromMap(
    Map<String, dynamic> row, {
    String Function(String path)? imageUrlForPath,
  }) {
    final listing = _single(row['marketplace_product']) ?? {};
    final snapshot = _single(row['product_snapshot']);
    final product = snapshot ?? listing;
    final path = (snapshot?['image_path'] ?? listing['image_path']) as String?;
    return MarketplaceOrderItem(
      productId: row['product_id'] as String,
      orderItemId: row['order_item_id'] as String? ?? '',
      orderId: row['order_id'] as String? ?? '',
      productName: product['product_name'] as String? ?? 'Device',
      quantity: (row['quantity'] as num).toInt(),
      price: (row['price'] as num).toDouble(),
      subtotal: (row['subtotal'] as num).toDouble(),
      grade: product['grade'] as String?,
      capacity: product['capacity'] as String?,
      warrantyMonths: (product['warranty_months'] as num?)?.toInt() ?? 0,
      imagePath: path,
      imageUrl: path == null || path.isEmpty
          ? null
          : imageUrlForPath?.call(path),
      imageAsset: marketplaceDemoImage(row['product_id'] as String),
      category:
          (snapshot?['category'] ?? listing['category']) as String? ??
          'Smartphone',
    );
  }
}

class MarketplacePayment {
  const MarketplacePayment({
    required this.paymentId,
    required this.orderId,
    required this.paymentMethod,
    required this.amount,
    required this.paymentStatus,
    required this.paidAt,
    required this.transactionRef,
  });

  final String paymentId;
  final String orderId;
  final String paymentMethod;
  final double amount;
  final String paymentStatus;
  final DateTime? paidAt;
  final String transactionRef;

  factory MarketplacePayment.fromMap(Map<String, dynamic> row) =>
      MarketplacePayment(
        paymentId: row['payment_id'] as String? ?? '',
        orderId: row['order_id'] as String? ?? '',
        paymentMethod: row['payment_method'] as String? ?? '',
        amount: (row['amount'] as num?)?.toDouble() ?? 0,
        paymentStatus: row['payment_status'] as String,
        paidAt: row['paid_at'] == null
            ? null
            : DateTime.parse(row['paid_at'] as String).toLocal(),
        transactionRef: row['transaction_ref'] as String? ?? '',
      );
}

class RefurbishmentCandidate {
  const RefurbishmentCandidate({
    required this.itemId,
    required this.deviceName,
    required this.conditionBefore,
  });

  final String itemId;
  final String deviceName;
  final String conditionBefore;

  factory RefurbishmentCandidate.fromMap(Map<String, dynamic> row) =>
      RefurbishmentCandidate(
        itemId: row['item_id'] as String,
        deviceName: row['device_name'] as String,
        conditionBefore: row['condition_before'] as String,
      );
}

class MarketplaceCheckoutLink {
  const MarketplaceCheckoutLink(this.checkoutId, this.url);

  final String checkoutId;
  final Uri url;
}

enum MarketplaceCheckoutStateKind { none, open, processing, paid, expired }

class MarketplaceCheckoutState {
  const MarketplaceCheckoutState({
    required this.kind,
    this.checkoutId,
    this.url,
  });

  final MarketplaceCheckoutStateKind kind;
  final String? checkoutId;
  final Uri? url;

  factory MarketplaceCheckoutState.fromMap(Map<String, dynamic> row) {
    final kind = MarketplaceCheckoutStateKind.values.byName(
      row['state'] as String,
    );
    final rawUrl = row['url'] as String?;
    return MarketplaceCheckoutState(
      kind: kind,
      checkoutId: row['checkout_id'] as String?,
      url: rawUrl == null ? null : Uri.parse(rawUrl),
    );
  }
}
