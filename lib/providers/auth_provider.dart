import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/user_model.dart';
import '../services/alert_service.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../services/notification_service.dart';
import '../services/session_events.dart';
import '../services/session_store.dart';

class AuthProvider with ChangeNotifier {
  final AuthService _authService;
  final AlertService _alertService;
  User? _user;

  AuthProvider({AuthService? authService, AlertService? alertService})
    : _authService = authService ?? AuthService(),
      _alertService = alertService ?? AlertService();

  bool _isLoading = false;
  String? _error;
  String? _passwordSetToken;
  String? _pendingPasswordResetTenantId;
  String? _pendingPasswordResetEmail;

  // OTP multi-tenant flow
  List<Map<String, dynamic>>? _availableTenants;
  String? _preAuthToken;
  bool _needsTenantSelection = false;

  User? get user => _user;
  bool get isLoading => _isLoading;
  String? get error => _error;
  String? get passwordSetToken => _passwordSetToken;
  bool get hasPendingPasswordReset =>
      (_passwordSetToken ?? '').isNotEmpty &&
      (_pendingPasswordResetTenantId ?? '').isNotEmpty &&
      (_pendingPasswordResetEmail ?? '').isNotEmpty;
  String? get pendingPasswordResetTenantId => _pendingPasswordResetTenantId;
  String? get pendingPasswordResetEmail => _pendingPasswordResetEmail;
  List<Map<String, dynamic>>? get availableTenants => _availableTenants;
  bool get needsTenantSelection => _needsTenantSelection;

  bool _beginOperation() {
    if (_isLoading) return false;
    _isLoading = true;
    _error = null;
    notifyListeners();
    return true;
  }

  void _finishOperation() {
    _isLoading = false;
    notifyListeners();
  }

  Future<void> _registerPushToken() async {
    try {
      await NotificationService().registerToken().timeout(
        const Duration(seconds: 5),
      );
    } catch (_) {
      // Push registration is best effort and must never block login.
    }
  }

  /// Clears all in-memory auth state without touching persisted preferences.
  void clearLocalSession() {
    _user = null;
    _error = null;
    _isLoading = false;
    _passwordSetToken = null;
    _pendingPasswordResetTenantId = null;
    _pendingPasswordResetEmail = null;
    _availableTenants = null;
    _preAuthToken = null;
    _needsTenantSelection = false;
    notifyListeners();
  }

  Future<bool> login(String tenantId, String username, String password) async {
    if (!_beginOperation()) return false;
    try {
      final result = await _authService.login(tenantId, username, password);
      if (result['success'] == true && result['user'] is User) {
        _user = result['user'] as User;
        _error = null;
        _availableTenants = null;
        _preAuthToken = null;
        _needsTenantSelection = false;
        await _registerPushToken();
        return true;
      }
      _error =
          result['error']?.toString() ?? 'Unable to log in. Please try again.';
      return false;
    } catch (_) {
      _error = 'Unable to log in. Please try again.';
      return false;
    } finally {
      _finishOperation();
    }
  }

  // ---------------- Forgot password flow ----------------

  /// Step 1: request a reset OTP for {tenantId, email}.
  Future<bool> forgotPassword(String tenantId, String email) async {
    if (!_beginOperation()) return false;
    try {
      final result = await _authService.forgotPassword(tenantId, email);
      if (result['success'] == true) return true;
      _error = result['error']?.toString() ?? 'Failed to send reset OTP';
      return false;
    } catch (_) {
      _error = 'Something went wrong. Please try again.';
      return false;
    } finally {
      _finishOperation();
    }
  }

  /// Step 2: verify the reset OTP. The returned session is held only for the
  /// password-update step and is marked as not fully logged in.
  Future<bool> verifyForgotPassword(
    String tenantId,
    String email,
    String otp,
  ) async {
    if (!_beginOperation()) return false;
    try {
      final result = await _authService.verifyForgotPassword(
        tenantId,
        email,
        otp,
      );
      if (result['success'] == true && result['user'] is User) {
        _user = result['user'] as User;
        _passwordSetToken = result['password_set_token']?.toString();
        _pendingPasswordResetTenantId = tenantId;
        _pendingPasswordResetEmail = email;
        return true;
      }
      _error = result['error']?.toString() ?? 'Invalid OTP';
      return false;
    } catch (_) {
      _error = 'Something went wrong. Please try again.';
      return false;
    } finally {
      _finishOperation();
    }
  }

  /// Step 3: set the new password. On success the user is fully logged in;
  /// registers the push token like a normal login.
  Future<bool> setNewPassword(
    String newPassword,
    String confirmPassword,
  ) async {
    if (_passwordSetToken == null) {
      _error = 'Your reset session expired. Please start again.';
      notifyListeners();
      return false;
    }
    if (!_beginOperation()) return false;
    try {
      final result = await _authService.setNewPassword(
        passwordSetToken: _passwordSetToken!,
        newPassword: newPassword,
        confirmPassword: confirmPassword,
      );
      if (result['success'] == true) {
        _passwordSetToken = null;
        _pendingPasswordResetTenantId = null;
        _pendingPasswordResetEmail = null;
        await _registerPushToken();
        return true;
      }
      _error = result['error']?.toString() ?? 'Failed to set password';
      return false;
    } catch (_) {
      _error = 'Something went wrong. Please try again.';
      return false;
    } finally {
      _finishOperation();
    }
  }

  /// Tenants the employee can switch to. The current tenant is always excluded.
  Future<List<Map<String, dynamic>>> getSwitchableTenants() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('available_tenants');
    if (raw == null || raw.isEmpty) return [];
    final currentTenantId =
        _user?.tenantId ?? prefs.getString('tenant_id') ?? '';
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .where((tenant) {
            final tenantId = (tenant['tenant_id'] ?? tenant['id'] ?? '')
                .toString();
            return tenantId.isNotEmpty && tenantId != currentTenantId;
          })
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// POST /auth/employee/switch-tenant — swaps session to another tenant
  /// without re-authentication. Service persists new tokens + tenant config.
  Future<bool> switchTenant(String tenantId) async {
    if (!_beginOperation()) return false;
    try {
      try {
        await NotificationService().unregisterToken().timeout(
          const Duration(seconds: 5),
        );
      } catch (_) {
        // Best effort: continue switching even if old-token cleanup fails.
      }
      final result = await _authService.switchTenant(tenantId);
      if (result['success'] == true && result['user'] is User) {
        _user = result['user'] as User;
        _error = null;
        _availableTenants = null;
        _preAuthToken = null;
        _needsTenantSelection = false;
        await _registerPushToken();
        return true;
      }
      _error =
          result['error']?.toString() ??
          'Failed to switch organization. Please try again.';
      return false;
    } catch (_) {
      _error = 'Failed to switch organization. Please try again.';
      return false;
    } finally {
      _finishOperation();
    }
  }

  Future<void> logout() async {
    // Optimistically clear local state first so the UI is immediately signed
    // out even if network cleanup is slow or unavailable.
    clearLocalSession();
    try {
      await NotificationService().unregisterToken().timeout(
        const Duration(seconds: 5),
      );
    } catch (_) {
      // Push cleanup is best effort and must never block logout.
    }
    await _authService.logout();
    await SessionEvents.notifySessionCleared();
  }

  Future<bool> checkLoginStatus() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool('password_change_required') == true) {
        final pendingReset = await SessionStore.readPendingPasswordReset();
        final accessToken = await SessionStore.readAccessToken();
        if (pendingReset != null && accessToken != null) {
          _passwordSetToken = pendingReset['password_set_token'];
          _pendingPasswordResetTenantId = pendingReset['tenant_id'];
          _pendingPasswordResetEmail = pendingReset['email'];
          return false;
        }
        await _authService.logout();
        clearLocalSession();
        return false;
      }

      final token = await SessionStore.readAccessToken();
      final tenantId = prefs.getString('tenant_id');
      final employeeId = prefs.getString('employee_id');
      final parsedEmployeeId = int.tryParse(employeeId ?? '');

      if (token == null ||
          token.isEmpty ||
          tenantId == null ||
          tenantId.isEmpty ||
          parsedEmployeeId == null ||
          parsedEmployeeId <= 0) {
        return false;
      }

      // Proactively refresh an expired access token. A network/server failure
      // keeps the session; only a rejected refresh token logs the user out.
      final expiresAt = int.tryParse(
        await SessionStore.readTokenExpiresAt() ?? '',
      );
      if (expiresAt != null &&
          DateTime.now().millisecondsSinceEpoch >= expiresAt - 60000) {
        try {
          await ApiService.refreshAccessToken();
        } on RefreshRejectedException {
          await _authService.logout();
          clearLocalSession();
          return false;
        } catch (_) {
          // Keep the existing session; the next API call can retry.
        }
      }

      final name = prefs.getString('name');
      final email = prefs.getString('email');
      final phone = prefs.getString('phone');
      final address = prefs.getString('address');
      final tenantName = prefs.getString('tenant_name');

      Map<String, dynamic>? rawEmployeeData;
      final raw = prefs.getString('raw_employee_data');
      if (raw != null) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            rawEmployeeData = Map<String, dynamic>.from(decoded);
          }
        } catch (_) {}
      }

      final savedLat = double.tryParse(prefs.getString('latitude') ?? '');
      final savedLng = double.tryParse(prefs.getString('longitude') ?? '');
      final latitude = savedLat ?? _toDouble(rawEmployeeData?['latitude']);
      final longitude = savedLng ?? _toDouble(rawEmployeeData?['longitude']);

      _user = User(
        employeeId: parsedEmployeeId,
        tenantId: tenantId,
        gender: prefs.getString('gender'),
        name: name,
        email: email,
        phone: phone,
        address: address,
        tenantName: tenantName,
        latitude: latitude,
        longitude: longitude,
        rawEmployeeData: rawEmployeeData,
      );
      notifyListeners();
      return true;
    } catch (_) {
      // A malformed or partially-written session is not a valid login.
      clearLocalSession();
      return false;
    }
  }

  static double? _toDouble(dynamic value) {
    if (value == null) return null;
    return double.tryParse(value.toString());
  }

  Future<Map<String, dynamic>> triggerGenericSOS({int? bookingId}) async {
    final result = await _alertService.triggerSOSAlert(
      bookingId: bookingId,
      notes: bookingId != null
          ? 'Emergency triggered during booking #$bookingId'
          : 'Emergency triggered from App',
    );
    return result;
  }

  Future<bool> sendOtp(String phoneNumber) async {
    if (!_beginOperation()) return false;
    try {
      final result = await _authService.sendOtp(phoneNumber);
      if (result['success'] == true) return true;
      _error = result['error']?.toString() ?? 'Unable to send OTP';
      return false;
    } catch (_) {
      _error = 'Unable to send OTP. Please try again.';
      return false;
    } finally {
      _finishOperation();
    }
  }

  Future<bool> verifyOtp(String phoneNumber, String otp) async {
    if (!_beginOperation()) return false;
    _needsTenantSelection = false;
    _availableTenants = null;
    _preAuthToken = null;

    try {
      final verifyResult = await _authService.verifyOtp(phoneNumber, otp);
      if (verifyResult['success'] != true) {
        _error = verifyResult['error']?.toString() ?? 'Invalid OTP';
        return false;
      }

      final data = verifyResult['data'];
      if (data is! Map) {
        _error = 'Invalid response from server. Please try again.';
        return false;
      }

      final preAuthToken = data['pre_auth_token']?.toString();
      final rawTenants = data['available_tenants'];
      final availableTenants = rawTenants is List
          ? rawTenants
                .whereType<Map>()
                .map((tenant) => Map<String, dynamic>.from(tenant))
                .toList()
          : <Map<String, dynamic>>[];

      if (preAuthToken == null || preAuthToken.isEmpty) {
        _error = 'Invalid response from server. Please try again.';
        return false;
      }
      if (availableTenants.isEmpty) {
        _error = 'No tenants found for this user.';
        return false;
      }

      // Multiple tenants — store and let UI choose.
      if (availableTenants.length > 1) {
        _availableTenants = availableTenants;
        _preAuthToken = preAuthToken;
        _needsTenantSelection = true;
        return false;
      }

      // Single tenant — auto-select.
      final firstTenant = availableTenants.first;
      final tenantId = firstTenant['tenant_id']?.toString();
      if (tenantId == null || tenantId.isEmpty) {
        _error = 'Invalid tenant data received.';
        return false;
      }

      final loginResult = await _authService.selectTenant(
        preAuthToken,
        tenantId,
      );
      if (loginResult['success'] == true && loginResult['user'] is User) {
        _user = loginResult['user'] as User;
        _error = null;
        _needsTenantSelection = false;
        _availableTenants = null;
        _preAuthToken = null;
        await _registerPushToken();
        return true;
      }

      _error =
          loginResult['error']?.toString() ??
          'Failed to select organization. Please try again.';
      _needsTenantSelection = false;
      _availableTenants = null;
      _preAuthToken = null;
      return false;
    } catch (_) {
      _error = 'Something went wrong. Please try again.';
      return false;
    } finally {
      _finishOperation();
    }
  }

  Future<bool> selectOtpTenant(String tenantId) async {
    final preAuthToken = _preAuthToken;
    if (preAuthToken == null || preAuthToken.isEmpty) {
      _error = 'Session expired. Please restart login.';
      notifyListeners();
      return false;
    }
    if (!_beginOperation()) return false;

    try {
      final loginResult = await _authService.selectTenant(
        preAuthToken,
        tenantId,
      );
      if (loginResult['success'] == true && loginResult['user'] is User) {
        _user = loginResult['user'] as User;
        _error = null;
        _needsTenantSelection = false;
        _availableTenants = null;
        _preAuthToken = null;
        await _registerPushToken();
        return true;
      }

      // Keep the pre-auth session on a transient failure so the employee can
      // retry selecting an organization instead of restarting the whole login.
      _error =
          loginResult['error']?.toString() ??
          'Failed to select organization. Please try again.';
      return false;
    } catch (_) {
      _error = 'Something went wrong. Please try again.';
      return false;
    } finally {
      _finishOperation();
    }
  }
}
