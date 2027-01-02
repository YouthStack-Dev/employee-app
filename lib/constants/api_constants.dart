class ApiConstants {
  static const String baseUrl = 'https://api.mltcorporate.com';

  static const String login = '/api/v1/app/auth/employee/login';
  static const String requestOtp = '/api/v1/app/auth/employee/request-otp';
  static const String verifyOtp = '/api/v1/app/auth/employee/verify-otp';
  static const String selectTenant = '/api/v1/app/auth/employee/select-tenant';
  static const String switchTenant = '/api/v1/app/auth/employee/switch-tenant';
  static const String refreshToken = '/api/v1/app/auth/refresh-token';
  static const String logout = '/api/v1/auth/logout';

  // Forgot-password flow (employee)
  static const String forgotPassword =
      '/api/v1/app/auth/employee/forgot-password';
  static const String forgotPasswordVerify =
      '/api/v1/app/auth/employee/forgot-password/verify';
  static const String setPassword = '/api/v1/app/auth/employee/password';
  static const String bookings = '/api/v1/app/bookings/employee';
  static const String weekoffConfig = '/api/v1/app/weekoff-configs';
  static const String shifts = '/api/v1/app/shifts';
  static const String createBooking = '/api/v1/app/bookings/';
  static const String createRoundTripBooking =
      '/api/v1/app/bookings/round-trip';
  static const String bookingOperations = '/api/v1/app/bookings';
  static const String reviewTags = '/api/v1/app/reviews/tags';
  static const String bookingReview = '/api/v1/app/employee/bookings';

  // Push Notification endpoints
  static const String registerFcmToken =
      '/api/v1/app/push-notifications/register-token';
  static const String unregisterFcmToken =
      '/api/v1/app/push-notifications/logout';
  static const String employeeNotifications =
      '/api/v1/app/employee/notifications';

  // Alert endpoints
  static const String triggerAlert = '/api/v1/app/alerts/trigger';
  static const String myAlerts = '/api/v1/app/alerts/my-alerts';
  static const String alerts = '/api/v1/app/alerts';

  // Announcements
  static const String employeeAnnouncements =
      '/api/v1/app/employee/announcements';

  // Chat endpoints (Employee ↔ Driver real-time messaging)
  static const String employeeChat = '/api/v1/app/employee/chat';
  static const String chatSupportedLanguages =
      '/api/v1/app/chat/supported-languages';

  // Nodal (QR onboarding) endpoints
  static const String nodalScan = '/api/v1/app/employee/nodal/scan';
  static const String nodalAssignment = '/api/v1/app/employee/nodal/assignment';

  // Food (MealFleet) — independent backend at
  // https://api.meal.mltcorporatesolutions.com (separate base URL, Bearer-only,
  // no X-Tenant-Id). Session lifecycle stays with the Fleet client (no refresh
  // or forced logout on MealFleet 401s).
  static const String foodBaseUrl =
      'https://api.meal.mltcorporatesolutions.com';
  static const String foodSession = '/api/v1/session';
  static const String foodPublishedMenus = '/api/v1/menus/published';
  static const String foodMenuAvailability = '/api/v1/menus/availability';
  static const String foodBookings = '/api/v1/bookings';
  static const String foodPaymentCheckout = '/api/v1/payments/checkout';
  static const String foodAccessStatus = '/api/v1/food-config/access-status';
  static const String foodDeliveryWindowsActive =
      '/api/v1/food-config/delivery-windows/active';

  static String foodBookingDetail(String bookingId) =>
      '/api/v1/bookings/${Uri.encodeComponent(bookingId)}';
  static String foodBookingTimeline(String bookingId) =>
      '/api/v1/bookings/${Uri.encodeComponent(bookingId)}/timeline';
  static String foodBookingRefunds(String bookingId) =>
      '/api/v1/bookings/${Uri.encodeComponent(bookingId)}/refunds';
  static String foodBookingCancel(String bookingId) =>
      '/api/v1/bookings/${Uri.encodeComponent(bookingId)}/cancel';
  static String foodBookingPayments(String bookingId) =>
      '/api/v1/bookings/${Uri.encodeComponent(bookingId)}/payments';
  static String foodPayment(String paymentId) =>
      '/api/v1/payments/${Uri.encodeComponent(paymentId)}';
  static String foodPaymentReconcile(String paymentId) =>
      '/api/v1/payments/${Uri.encodeComponent(paymentId)}/reconcile';
  static String foodRefundReconcile(String refundId) =>
      '/api/v1/refunds/${Uri.encodeComponent(refundId)}/reconcile';
  static String foodPaymentReturnUrl(String paymentId) =>
      '$foodBaseUrl/payment/return?payment_id=${Uri.encodeComponent(paymentId)}';
  static String foodBookingCancellationRequests(String bookingId) =>
      '/api/v1/bookings/${Uri.encodeComponent(bookingId)}/cancellation-requests';
  static String foodBookingCollection(String bookingId) =>
      '/api/v1/bookings/${Uri.encodeComponent(bookingId)}/collection';
}
