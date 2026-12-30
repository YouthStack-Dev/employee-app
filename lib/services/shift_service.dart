import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/api_constants.dart';
import '../constants/error_messages.dart';
import '../models/shift_model.dart';
import 'api_service.dart';

class ShiftService {
  final ApiService _apiService;

  ShiftService({ApiService? apiService})
    : _apiService = apiService ?? ApiService();

  Future<Map<String, dynamic>> fetchShifts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final tenantId = prefs.getString('tenant_id');

      if (tenantId == null) {
        return {'success': false, 'error': 'Tenant ID not found'};
      }

      const int pageSize = 500;
      const int maxPages = 100;
      final List<Shift> shifts = [];
      final Set<int> seenIds = <int>{};
      int skip = 0;
      int? total;

      for (int page = 0; page < maxPages; page++) {
        // Add query parameters as seen in RN
        final url =
            '${ApiConstants.shifts}/?skip=$skip&limit=$pageSize&is_active=true&tenant_id=$tenantId';

        debugPrint('Fetching shifts from: $url');
        final response = await _apiService.dio.get(url);

        if (response.statusCode != 200) {
          return {'success': false, 'error': 'Failed to fetch shifts'};
        }

        final data = response.data;
        final items = _extractItems(data);
        total ??= _extractTotal(data);

        if (items.isEmpty) break;

        int added = 0;
        for (final json in items) {
          final shift = Shift.fromJson(json as Map<String, dynamic>);
          final shiftId = shift.shiftId;
          if (shiftId != null) {
            if (!seenIds.add(shiftId)) continue;
          }
          shifts.add(shift);
          added++;
        }

        skip += items.length;

        if (total != null && skip >= total) break;
        if (total == null && items.length < pageSize) break;
        if (added == 0) break;
      }

      final inShifts = shifts.where((s) => s.logType == 'IN').toList();
      final outShifts = shifts.where((s) => s.logType == 'OUT').toList();

      return {
        'success': true,
        'shifts': {'in': inShifts, 'out': outShifts, 'all': shifts},
      };
    } on DioException catch (e) {
      return {
        'success': false,
        'error': ApiError.resolve(
          e,
          feature: 'shift',
          fallback: AppErrorMessages.shiftLoadFailed,
        ),
      };
    } catch (e) {
      return {'success': false, 'error': AppErrorMessages.shiftLoadFailed};
    }
  }

  List<dynamic> _extractItems(dynamic data) {
    if (data is List) return data;
    if (data is Map) {
      final innerData = data['data'];
      if (innerData is List) return innerData;
      if (innerData is Map) {
        if (innerData['items'] is List) {
          return innerData['items'] as List<dynamic>;
        }
        if (innerData['shifts'] is List) {
          return innerData['shifts'] as List<dynamic>;
        }
      }
      if (data['shifts'] is List) return data['shifts'] as List<dynamic>;
      if (data['items'] is List) return data['items'] as List<dynamic>;
    }
    return const <dynamic>[];
  }

  int? _extractTotal(dynamic data) {
    if (data is! Map) return null;
    final innerData = data['data'];
    if (innerData is Map) {
      final value = innerData['total'];
      if (value != null) return int.tryParse(value.toString());
    }
    final value = data['total'];
    if (value != null) return int.tryParse(value.toString());
    return null;
  }
}
