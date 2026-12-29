/// Authenticated food session returned by `GET /api/v1/session`.
///
/// The response is an open object whose documented fields include identity
/// (`user_id`, `user_type`, `tenant_id`, `employee_id`, `office_id`,
/// `food_vendor_id`), `roles` and `permissions`. Every typed field stays
/// nullable (no client-side defaults) and the full raw payload is retained in
/// [raw] so unknown/undocumented fields are never lost.
class FoodSession {
  final String? userId;
  final String? userType;
  final String? tenantId;
  final String? employeeId;
  final String? role;
  final String? officeId;
  final String? foodVendorId;
  final List<String> roles;
  final List<String> permissions;
  final Map<String, dynamic> raw;

  const FoodSession({
    this.userId,
    this.userType,
    this.tenantId,
    this.employeeId,
    this.role,
    this.officeId,
    this.foodVendorId,
    this.roles = const <String>[],
    this.permissions = const <String>[],
    this.raw = const <String, dynamic>{},
  });

  factory FoodSession.fromJson(Map<String, dynamic> json) {
    final rawRoles = json['roles'];
    final rawPermissions = json['permissions'];
    return FoodSession(
      userId: json['user_id']?.toString(),
      userType: json['user_type']?.toString(),
      tenantId: json['tenant_id']?.toString(),
      employeeId: json['employee_id']?.toString(),
      role: json['role']?.toString(),
      officeId: json['office_id']?.toString(),
      foodVendorId: json['food_vendor_id']?.toString(),
      roles: rawRoles is List
          ? rawRoles.map((r) => r.toString()).toList(growable: false)
          : const <String>[],
      permissions: rawPermissions is List
          ? rawPermissions.map((p) => p.toString()).toList(growable: false)
          : const <String>[],
      raw: Map<String, dynamic>.from(json),
    );
  }

  /// True when the session explicitly grants [permission].
  bool hasPermission(String permission) => permissions.contains(permission);

  /// Booking creation right — the web gate for showing Food Booking.
  bool get canCreate => hasPermission('food_booking.create');

  bool get canRead => hasPermission('food_booking.read');

  bool get canCancel => hasPermission('food_booking.cancel');

  bool get canCreatePayment => hasPermission('food_payment.create');

  bool get canReadPayment => hasPermission('food_payment.read');

  bool get canReconcilePayment => hasPermission('food_payment.reconcile');

  FoodSession copyWith({
    String? userId,
    String? userType,
    String? tenantId,
    String? employeeId,
    String? role,
    String? officeId,
    String? foodVendorId,
    List<String>? roles,
    List<String>? permissions,
    Map<String, dynamic>? raw,
  }) {
    return FoodSession(
      userId: userId ?? this.userId,
      userType: userType ?? this.userType,
      tenantId: tenantId ?? this.tenantId,
      employeeId: employeeId ?? this.employeeId,
      role: role ?? this.role,
      officeId: officeId ?? this.officeId,
      foodVendorId: foodVendorId ?? this.foodVendorId,
      roles: roles ?? this.roles,
      permissions: permissions ?? this.permissions,
      raw: raw ?? this.raw,
    );
  }
}
