/// Authenticated food session returned by `GET /api/v1/session`.
///
/// The OpenAPI spec declares this response as an open object
/// (`additionalProperties: true`) — its real shape is undocumented. Every
/// typed field is therefore nullable (no client-side defaults), and the full
/// raw payload is retained in [raw] so nothing is lost until the contract is
/// confirmed by a live probe.
class FoodSession {
  final String? tenantId;
  final String? employeeId;
  final String? role;
  final String? officeId;
  final Map<String, dynamic> raw;

  const FoodSession({
    this.tenantId,
    this.employeeId,
    this.role,
    this.officeId,
    this.raw = const <String, dynamic>{},
  });

  factory FoodSession.fromJson(Map<String, dynamic> json) {
    return FoodSession(
      tenantId: json['tenant_id']?.toString(),
      employeeId: json['employee_id']?.toString(),
      role: json['role']?.toString(),
      officeId: json['office_id']?.toString(),
      raw: Map<String, dynamic>.from(json),
    );
  }

  FoodSession copyWith({
    String? tenantId,
    String? employeeId,
    String? role,
    String? officeId,
    Map<String, dynamic>? raw,
  }) {
    return FoodSession(
      tenantId: tenantId ?? this.tenantId,
      employeeId: employeeId ?? this.employeeId,
      role: role ?? this.role,
      officeId: officeId ?? this.officeId,
      raw: raw ?? this.raw,
    );
  }
}
