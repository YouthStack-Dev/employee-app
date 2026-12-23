/// Write-side request for `POST /api/v1/bookings` (`BookingCreate`).
///
/// Mirrors the MealFleet contract exactly:
/// - `publication_id` — one publication = one date + one meal.
/// - `items` — 1..100 entries of `publication_item_id` + `quantity` (1..100).
/// - `beneficiary_employee_id` — optional; omitted from JSON when absent.
///
/// Client-computed prices and totals are **never** sent — the server owns
/// money. [FoodBookingRequest.validate] enforces the contract limits before
/// any network call, mirroring the read-side guard style used by
/// `FoodService.fetchBookings`.
class FoodBookingRequest {
  const FoodBookingRequest({
    required this.publicationId,
    required this.items,
    this.beneficiaryEmployeeId,
  });

  /// The publication (single date + meal) being booked.
  final String publicationId;

  /// Selected publication items with their quantities (1..100 entries).
  final List<FoodBookingItemRequest> items;

  /// Optional employee the booking is made for; omitted when null/blank.
  final String? beneficiaryEmployeeId;

  /// Returns `null` when the request satisfies the contract, otherwise a
  /// user-facing reason it must not be sent. Checks required fields, the
  /// 1..100 item-count bound and the 1..100 quantity bound.
  String? validate() {
    if (publicationId.trim().isEmpty) {
      return 'A menu must be selected before booking.';
    }
    if (items.isEmpty || items.length > 100) {
      return 'Select between 1 and 100 items to book.';
    }
    for (final item in items) {
      if (item.publicationItemId.trim().isEmpty) {
        return 'One of the selected items is invalid.';
      }
      if (item.quantity < 1 || item.quantity > 100) {
        return 'Quantity must be between 1 and 100.';
      }
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'publication_id': publicationId,
        'items': [for (final item in items) item.toJson()],
        if (beneficiaryEmployeeId != null &&
            beneficiaryEmployeeId!.trim().isNotEmpty)
          'beneficiary_employee_id': beneficiaryEmployeeId,
      };
}

/// One line inside a booking request (`BookingItemCreate`).
class FoodBookingItemRequest {
  const FoodBookingItemRequest({
    required this.publicationItemId,
    required this.quantity,
  });

  /// Id of the published item **within its publication** (not `menu_item_id`).
  final String publicationItemId;

  /// Ordered quantity, contract range 1..100.
  final int quantity;

  Map<String, dynamic> toJson() => {
        'publication_item_id': publicationItemId,
        'quantity': quantity,
      };
}
