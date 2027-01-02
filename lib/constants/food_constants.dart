/// MealFleet (Food) constants — meal slots, statuses, permissions and the
/// authoritative error-code → user-facing message map. Mirrors the web Food
/// Booking module (`src/constants/foodConstants.js`).
class FoodConstants {
  FoodConstants._();

  /// Publication meal slots, in display / submission order.
  static const List<String> mealOrder = ['BREAKFAST', 'LUNCH', 'DINNER'];

  static const Map<String, String> mealLabels = {
    'BREAKFAST': 'Breakfast',
    'LUNCH': 'Lunch',
    'DINNER': 'Dinner',
  };

  /// Booking statuses that still count as an active booking (block rebooking).
  static const Set<String> activeBookingStatuses = {
    'PENDING_PAYMENT',
    'CONFIRMED',
  };

  static String mealLabel(String? mealType) {
    final key = (mealType ?? '').trim().toUpperCase();
    if (key.isEmpty) return '';
    return mealLabels[key] ?? key;
  }
}

/// Required MealFleet permissions (returned by `GET /session`).
class FoodPermissions {
  FoodPermissions._();

  static const String read = 'food_booking.read';
  static const String create = 'food_booking.create';
  static const String cancel = 'food_booking.cancel';
  static const String bookForOthers = 'food_booking.book_for_others';
  static const String paymentCreate = 'food_payment.create';
  static const String paymentRead = 'food_payment.read';
  static const String paymentReconcile = 'food_payment.reconcile';
}

/// MealFleet error codes → friendly, user-facing messages.
///
/// Codes are authoritative (see the MealFleet API guide §12). Anything
/// unmapped falls back to the backend `message` or a generic string.
const Map<String, String> foodErrorMessages = {
  // Auth / identity
  'AUTHENTICATION_REQUIRED': 'Please sign in to continue.',
  'INVALID_FOOD_IDENTITY':
      "Your account isn't authorized for the Food service.",
  'INACTIVE_FOOD_IDENTITY':
      'Your Food access is inactive. Please contact your administrator.',
  'INVALID_FLEET_IAM_RESPONSE':
      "We couldn't verify your identity. Please try again.",
  'FLEET_IAM_TIMEOUT': 'Identity verification timed out. Please try again.',
  'FLEET_IAM_UNAVAILABLE':
      'Identity service is temporarily unavailable. Please try again.',

  // Permissions / access
  'FOOD_PERMISSION_REQUIRED': "You don't have permission for this action.",
  'FOOD_EMPLOYEE_REQUIRED': 'This action is only available to employees.',
  'FOOD_MODULE_DISABLED': 'Food service is disabled for your company.',
  'FOOD_EMPLOYEE_ACCESS_DISABLED':
      "You're not enabled for Food service at this office.",
  'FOOD_DEPARTMENT_NOT_ALLOWED':
      "Your department isn't eligible for Food service at this office.",
  'FOOD_OFFICE_SERVICE_DISABLED': 'Food service is disabled for your office.',
  'FOOD_EMPLOYEE_OFFICE_REQUIRED': "We couldn't determine your serving office.",
  'FOOD_BOOK_FOR_OTHERS_REQUIRED':
      "You don't have permission to book for others.",

  // Menu discovery
  'FOOD_MENU_AVAILABILITY_DATE_RANGE_INVALID': 'Invalid date range.',
  'FOOD_MENU_AVAILABILITY_DATE_RANGE_TOO_LARGE':
      'Date range is too large (max 366 days).',

  // Booking creation / eligibility
  'FOOD_MENU_PUBLICATION_NOT_FOUND':
      'This menu is no longer available. Please refresh.',
  'FOOD_BOOKING_DATE_PASSED': 'This date has already passed.',
  'FOOD_BOOKING_OUTSIDE_HORIZON': "You can't book this far in advance.",
  'FOOD_SAME_DAY_BOOKING_DISABLED': "Same-day booking isn't allowed.",
  'FOOD_NON_SERVICE_DAY': "Food isn't served on this day.",
  'FOOD_MEAL_NOT_SERVED_AT_OFFICE': "This meal isn't served at your office.",
  'FOOD_SERVICE_HOLIDAY': 'Food service is on holiday for this date.',
  'FOOD_BOOKING_CUTOFF_PASSED': 'The booking cutoff for this meal has passed.',
  'FOOD_VENDOR_NOT_ASSIGNED_TO_OFFICE':
      'No food vendor is currently assigned to your office.',
  'FOOD_MENU_ITEM_UNAVAILABLE': 'One of the selected items is unavailable.',
  'FOOD_DAILY_MEAL_LIMIT_EXCEEDED': "You've reached the daily meal limit.",
  'FOOD_BOOKING_ALREADY_EXISTS':
      'You already have a booking for this meal and date.',
  'FOOD_BOOKING_CONFLICT': 'This booking was just created. Please refresh.',
  'FOOD_TIMEZONE_CONFIGURATION_INVALID':
      "Meal timing isn't configured correctly. Please contact support.",
  'FOOD_BENEFICIARY_VERIFICATION_UNAVAILABLE':
      'Booking for others is temporarily unavailable.',

  // Cancellation / collection
  'FOOD_BOOKING_NOT_FOUND': 'Booking not found.',
  'FOOD_BOOKING_NOT_CANCELLABLE': 'This booking can no longer be cancelled.',
  'FOOD_BOOKING_ALREADY_COMPLETED':
      'Completed bookings cannot be cancelled.',
  'FOOD_CANCELLATION_REQUEST_REQUIRED':
      'Confirmed bookings need a cancellation request.',
  'FOOD_CANCELLATION_REQUEST_PENDING':
      'A cancellation request is already pending.',
  'FOOD_CANCELLATION_REQUEST_APPROVED':
      'Cancellation has already been approved for this booking.',
  'FOOD_PAYMENT_PENDING': 'Payment is still pending for this booking.',
  'FOOD_PAYMENT_REFUND_REQUIRED': 'A refund is required before cancelling.',
  'FOOD_CANCELLATION_CUTOFF_PASSED': 'The cancellation cutoff has passed.',
  'FOOD_ORDER_NOT_READY_FOR_COLLECTION':
      "This order isn't ready for pickup yet.",
  'FOOD_COLLECTION_WINDOW_CLOSED': 'The pickup window has closed.',
  'FOOD_COLLECTION_ALREADY_FINAL': 'This meal has already been collected.',
  'FOOD_COLLECTION_NOT_AVAILABLE': "Pickup details aren't available yet.",
  'FOOD_COLLECTION_BENEFICIARY_REQUIRED':
      'Only the meal recipient can view pickup details.',

  // Payment / refund
  'FOOD_COMPANY_PAID_BOOKING': 'This booking is paid by your company.',
  'FOOD_PAYER_SELECTION_NOT_AVAILABLE': "Payer selection isn't available.",
  'FOOD_PAYER_SELECTION_REQUIRED': 'Choose who will pay before continuing.',
  'FOOD_BOOKING_ALREADY_CONFIRMED': 'This booking is already confirmed.',
  'FOOD_BOOKING_ALREADY_CANCELLED':
      'This booking was cancelled and can no longer be paid.',
  'FOOD_BOOKING_EXPIRED': 'This order has expired. Please book again.',
  'FOOD_BOOKING_NOT_PAYABLE':
      'This order has expired or can no longer be paid. Please book again.',
  'FOOD_PAYMENT_ALREADY_STARTED':
      'A payment attempt is already in progress for this booking.',
  'FOOD_PAYMENT_ALREADY_SUCCEEDED': 'This booking has already been paid.',
  'FOOD_PAYMENT_NOT_FOUND': 'Payment not found.',
  'FOOD_PAYMENT_CONFLICT': 'A payment attempt already exists for this booking.',
  'FOOD_VENDOR_PAYMENT_GATEWAY_NOT_CONFIGURED':
      "Your food vendor hasn't enabled online payments yet. Please contact the vendor.",
  'FOOD_PAYMENT_GATEWAY_ACCOUNT_UNAVAILABLE':
      "We can't verify this payment right now. Please try again.",
  'PAYMENT_ENCRYPTION_NOT_CONFIGURED':
      'Online payments are temporarily unavailable. Please contact support.',
  'PAYMENT_ENCRYPTION_KEY_INVALID':
      'Online payments are temporarily unavailable. Please contact support.',
  'PAYMENT_CREDENTIAL_DECRYPTION_FAILED':
      'Stored payment credentials could not be loaded. Please contact support.',
  'PAYMENT_GATEWAY_UNAVAILABLE':
      'The payment provider is temporarily unavailable. Please try again.',
  'PAYMENT_GATEWAY_AUTHENTICATION_FAILED':
      'The payment provider rejected the configured credentials. Please contact support.',
  'PAYMENT_GATEWAY_INVALID_RESPONSE':
      'The payment provider returned an unexpected response. Please try again.',
  'PAYMENT_GATEWAY_ORDER_NOT_FOUND':
      'The payment reference could not be found. Please try again.',
  'PAYMENT_RECONCILIATION_NOT_SUPPORTED':
      "This payment can't be refreshed right now. Please try again.",
  'FOOD_REFUND_NOT_FOUND': 'Refund not found.',
  'FOOD_REFUND_ACCESS_DENIED': "You don't have access to this refund.",

  // Idempotency
  'IDEMPOTENCY_KEY_REUSED':
      'Duplicate request detected. Please refresh and retry.',
};

/// Maps a MealFleet error [code] to friendly copy, falling back to the
/// backend [message] when the code is unmapped. Returns `null` when neither
/// carries text so callers can apply status-code copy.
String? foodErrorMessage(String? code, [String? message]) {
  final normalizedCode = (code ?? '').trim();
  if (normalizedCode.isNotEmpty) {
    final mapped = foodErrorMessages[normalizedCode];
    if (mapped != null) return mapped;
  }
  final normalizedMessage = (message ?? '').trim();
  if (normalizedMessage.isNotEmpty) return normalizedMessage;
  return null;
}
