/// An employee food booking (`BookingOut`) — read-side fields only.
///
/// Ids and money are **strings** per the MealFleet contract (ids 1–36 chars,
/// `total_amount` / price fields serialized as strings). All fields are
/// nullable: nothing is defaulted client-side.
class FoodBooking {
  final String? id;
  final String? publicationId;
  final String? vendorId;
  final String? bookedByEmployeeId;
  final String? beneficiaryEmployeeId;
  final String? officeId;
  final String? serviceDate;
  final String? mealType;
  final String? foodType;
  final String? status;
  final String? fulfillmentStatus;
  final String? collectionStatus;
  final String? payerType;
  final String? totalAmount;
  final String? bookedAt;
  final String? cancelledAt;
  final String? deliveredAt;
  final String? deliveredByType;
  final String? boxCode;
  final List<FoodBookingItem> items;

  const FoodBooking({
    this.id,
    this.publicationId,
    this.vendorId,
    this.bookedByEmployeeId,
    this.beneficiaryEmployeeId,
    this.officeId,
    this.serviceDate,
    this.mealType,
    this.foodType,
    this.status,
    this.fulfillmentStatus,
    this.collectionStatus,
    this.payerType,
    this.totalAmount,
    this.bookedAt,
    this.cancelledAt,
    this.deliveredAt,
    this.deliveredByType,
    this.boxCode,
    this.items = const <FoodBookingItem>[],
  });

  factory FoodBooking.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    return FoodBooking(
      id: json['id']?.toString(),
      publicationId: json['publication_id']?.toString(),
      vendorId: json['vendor_id']?.toString(),
      bookedByEmployeeId: json['booked_by_employee_id']?.toString(),
      beneficiaryEmployeeId: json['beneficiary_employee_id']?.toString(),
      officeId: json['office_id']?.toString(),
      serviceDate: json['service_date']?.toString(),
      mealType: json['meal_type']?.toString(),
      foodType: json['food_type']?.toString(),
      status: json['status']?.toString(),
      fulfillmentStatus: json['fulfillment_status']?.toString(),
      collectionStatus: json['collection_status']?.toString(),
      payerType: json['payer_type']?.toString(),
      totalAmount: json['total_amount']?.toString(),
      bookedAt: json['booked_at']?.toString(),
      cancelledAt: json['cancelled_at']?.toString(),
      deliveredAt: json['delivered_at']?.toString(),
      deliveredByType: json['delivered_by_type']?.toString(),
      boxCode: json['box_code']?.toString(),
      items: rawItems is List
          ? rawItems
                .whereType<Map>()
                .map(
                  (item) =>
                      FoodBookingItem.fromJson(Map<String, dynamic>.from(item)),
                )
                .toList()
          : const <FoodBookingItem>[],
    );
  }

  /// Payment/ownership state derived from the server's booking fields.
  ///
  /// The backend sets `payer_type` to `COMPANY` for COMPANY_POSTPAID tenants
  /// and `EMPLOYEE` for EMPLOYEE_PREPAID bookings (and zero-total bookings).
  /// The app must never guess a tenant's payment mode from its own defaults.
  String get _normalizedStatus => (status ?? '').trim().toUpperCase();

  String get _normalizedPayerType => (payerType ?? '').trim().toUpperCase();

  bool get isPendingPayment => _normalizedStatus == 'PENDING_PAYMENT';

  bool get isConfirmed => _normalizedStatus == 'CONFIRMED';

  bool get isCancelled => _normalizedStatus == 'CANCELLED';

  bool get isCompanyPaid => _normalizedPayerType == 'COMPANY';

  bool get isEmployeePaid => _normalizedPayerType == 'EMPLOYEE';

  /// True only when the server sent an explicit zero amount. A missing amount
  /// is treated as unknown, not as free.
  bool get hasZeroTotal {
    final raw = (totalAmount ?? '').trim();
    if (raw.isEmpty) return false;
    return double.tryParse(raw) == 0;
  }

  /// Whether the employee still has to complete payment in the app.
  bool get requiresPayment =>
      isPendingPayment && !isCompanyPaid && !hasZeroTotal;

  /// Employee-prepaid booking that has already been paid and confirmed.
  bool get paymentCompleted => isConfirmed && isEmployeePaid && !hasZeroTotal;

  /// Company-paid or free bookings never need an employee payment.
  bool get noPaymentRequired => isCompanyPaid || hasZeroTotal;

  FoodBooking copyWith({
    String? id,
    String? publicationId,
    String? vendorId,
    String? bookedByEmployeeId,
    String? beneficiaryEmployeeId,
    String? officeId,
    String? serviceDate,
    String? mealType,
    String? foodType,
    String? status,
    String? fulfillmentStatus,
    String? collectionStatus,
    String? payerType,
    String? totalAmount,
    String? bookedAt,
    String? cancelledAt,
    String? deliveredAt,
    String? deliveredByType,
    String? boxCode,
    List<FoodBookingItem>? items,
  }) {
    return FoodBooking(
      id: id ?? this.id,
      publicationId: publicationId ?? this.publicationId,
      vendorId: vendorId ?? this.vendorId,
      bookedByEmployeeId: bookedByEmployeeId ?? this.bookedByEmployeeId,
      beneficiaryEmployeeId:
          beneficiaryEmployeeId ?? this.beneficiaryEmployeeId,
      officeId: officeId ?? this.officeId,
      serviceDate: serviceDate ?? this.serviceDate,
      mealType: mealType ?? this.mealType,
      foodType: foodType ?? this.foodType,
      status: status ?? this.status,
      fulfillmentStatus: fulfillmentStatus ?? this.fulfillmentStatus,
      collectionStatus: collectionStatus ?? this.collectionStatus,
      payerType: payerType ?? this.payerType,
      totalAmount: totalAmount ?? this.totalAmount,
      bookedAt: bookedAt ?? this.bookedAt,
      cancelledAt: cancelledAt ?? this.cancelledAt,
      deliveredAt: deliveredAt ?? this.deliveredAt,
      deliveredByType: deliveredByType ?? this.deliveredByType,
      boxCode: boxCode ?? this.boxCode,
      items: items ?? this.items,
    );
  }
}

/// One line inside a food booking (`BookingItemOut`).
class FoodBookingItem {
  final String? id;
  final String? publicationItemId;
  final String? itemName;
  final String? dietaryType;
  final String? unitPrice;
  final int? quantity;
  final String? lineTotal;

  const FoodBookingItem({
    this.id,
    this.publicationItemId,
    this.itemName,
    this.dietaryType,
    this.unitPrice,
    this.quantity,
    this.lineTotal,
  });

  factory FoodBookingItem.fromJson(Map<String, dynamic> json) {
    return FoodBookingItem(
      id: json['id']?.toString(),
      publicationItemId: json['publication_item_id']?.toString(),
      itemName: json['item_name']?.toString(),
      dietaryType: json['dietary_type']?.toString(),
      unitPrice: json['unit_price']?.toString(),
      quantity: json['quantity'] is int
          ? json['quantity'] as int
          : int.tryParse(json['quantity']?.toString() ?? ''),
      lineTotal: json['line_total']?.toString(),
    );
  }

  FoodBookingItem copyWith({
    String? id,
    String? publicationItemId,
    String? itemName,
    String? dietaryType,
    String? unitPrice,
    int? quantity,
    String? lineTotal,
  }) {
    return FoodBookingItem(
      id: id ?? this.id,
      publicationItemId: publicationItemId ?? this.publicationItemId,
      itemName: itemName ?? this.itemName,
      dietaryType: dietaryType ?? this.dietaryType,
      unitPrice: unitPrice ?? this.unitPrice,
      quantity: quantity ?? this.quantity,
      lineTotal: lineTotal ?? this.lineTotal,
    );
  }
}
