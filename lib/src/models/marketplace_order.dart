class MarketplaceOrder {
  const MarketplaceOrder({
    required this.orderId,
    required this.totalAmount,
    required this.status,
    required this.createdAt,
    required this.deliveryAddress,
    required this.items,
    this.customerId = '',
    this.checkoutId = '',
    this.shippedAt,
    this.completedAt,
    this.payment,
  });

  final String orderId;
  final String customerId;
  final double totalAmount;
  final String status;
  final DateTime createdAt;
  final String deliveryAddress;
  final String checkoutId;
  final DateTime? shippedAt;
  final DateTime? completedAt;
  final List<MarketplaceOrderItem> items;
  final MarketplacePayment? payment;
  String? get paymentStatus => payment?.paymentStatus;
  String? get transactionRef => payment?.transactionRef;

  factory MarketplaceOrder.fromMap(Map<String, dynamic> row) {
    final rawItems = row['order_item'] as List<dynamic>? ?? [];
    final rawPayment = row['payment'];
    final Map<String, dynamic>? payment = switch (rawPayment) {
      Map<String, dynamic> value => value,
      List<dynamic> value when value.isNotEmpty => Map<String, dynamic>.from(
        value.first as Map,
      ),
      _ => null,
    };
    return MarketplaceOrder(
      orderId: row['order_id'] as String,
      customerId: row['customer_id'] as String? ?? '',
      totalAmount: (row['total_amount'] as num).toDouble(),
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
            (item) =>
                MarketplaceOrderItem.fromMap(item as Map<String, dynamic>),
          )
          .toList(),
      payment: payment == null ? null : MarketplacePayment.fromMap(payment),
    );
  }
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

  factory MarketplaceOrderItem.fromMap(Map<String, dynamic> row) {
    final product = row['marketplace_product'] as Map<String, dynamic>? ?? {};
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
