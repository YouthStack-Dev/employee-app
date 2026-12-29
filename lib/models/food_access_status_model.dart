/// Effective Food access decision returned by `GET /api/v1/food-config/access-status`.
class FoodAccessStatus {
  final bool? allowed;
  final String? code;
  final String? message;
  final String? officeId;
  final bool? tenantEnabled;
  final bool? officeEnabled;
  final bool? employeeAccessConfigured;
  final bool? employeeAccessEnabled;

  const FoodAccessStatus({
    this.allowed,
    this.code,
    this.message,
    this.officeId,
    this.tenantEnabled,
    this.officeEnabled,
    this.employeeAccessConfigured,
    this.employeeAccessEnabled,
  });

  factory FoodAccessStatus.fromJson(Map<String, dynamic> json) {
    return FoodAccessStatus(
      allowed: json['allowed'] is bool ? json['allowed'] as bool : null,
      code: json['code']?.toString(),
      message: json['message']?.toString(),
      officeId: json['office_id']?.toString(),
      tenantEnabled: json['tenant_enabled'] is bool
          ? json['tenant_enabled'] as bool
          : null,
      officeEnabled: json['office_enabled'] is bool
          ? json['office_enabled'] as bool
          : null,
      employeeAccessConfigured: json['employee_access_configured'] is bool
          ? json['employee_access_configured'] as bool
          : null,
      employeeAccessEnabled: json['employee_access_enabled'] is bool
          ? json['employee_access_enabled'] as bool
          : null,
    );
  }

  bool get isAllowed => allowed == true;
}
