import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:employee_flutter/constants/api_constants.dart';
import 'package:employee_flutter/models/shift_model.dart';
import 'package:employee_flutter/services/api_service.dart';
import 'package:employee_flutter/services/shift_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ResponseSpec {
  _ResponseSpec(this.body, {this.statusCode = 200});

  final Map<String, dynamic> body;
  final int statusCode;
}

class _QueueAdapter implements HttpClientAdapter {
  _QueueAdapter(this._responses);

  final List<_ResponseSpec> _responses;
  final List<String> capturedUris = <String>[];
  int callCount = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    capturedUris.add(options.uri.toString());
    final index = callCount < _responses.length ? callCount : _responses.length - 1;
    final spec = _responses[index];
    callCount++;
    return ResponseBody.fromString(
      jsonEncode(spec.body),
      spec.statusCode,
      headers: {
        'content-type': ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _FakeApiService extends ApiService {
  _FakeApiService(this._fakeDio);

  final Dio _fakeDio;

  @override
  Dio get dio => _fakeDio;
}

ShiftService _serviceWith(_QueueAdapter adapter) {
  final dio = Dio(BaseOptions(baseUrl: ApiConstants.baseUrl))
    ..httpClientAdapter = adapter;
  return ShiftService(apiService: _FakeApiService(dio));
}

Shift _shift(int id, String logType, {String pickupType = 'Pickup'}) {
  return Shift(
    shiftId: id,
    shiftCode: 'S$id',
    logType: logType,
    pickupType: pickupType,
  );
}

Map<String, dynamic> _page(List<Shift> shifts, {int? total}) {
  return {
    'success': true,
    'data': {
      'total': total,
      'items': shifts
          .map((s) => {
                'shift_id': s.shiftId,
                'shift_code': s.shiftCode,
                'log_type': s.logType,
                'pickup_type': s.pickupType,
              })
          .toList(),
    },
  };
}

List<int> _ids(List<dynamic> shifts) =>
    shifts.map((s) => (s as Shift).shiftId!).toList();

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'tenant_id': 'TENANT001'});
  });

  test(
    'fetches all pages when total exceeds one hundred and preserves query parameters',
    () async {
      final firstPage = List<Shift>.generate(
        100,
        (i) => _shift(i + 1, i.isEven ? 'IN' : 'OUT'),
      );
      final secondPage = List<Shift>.generate(
        50,
        (i) => _shift(i + 101, i.isEven ? 'IN' : 'OUT'),
      );
      final adapter = _QueueAdapter([
        _ResponseSpec(_page(firstPage, total: 150)),
        _ResponseSpec(_page(secondPage, total: 150)),
      ]);

      final result = await _serviceWith(adapter).fetchShifts();

      expect(result['success'], isTrue);
      expect(adapter.callCount, 2);
      expect(
        adapter.capturedUris[0],
        contains('skip=0&limit=500&is_active=true&tenant_id=TENANT001'),
      );
      expect(
        adapter.capturedUris[1],
        contains('skip=100&limit=500&is_active=true&tenant_id=TENANT001'),
      );

      final all = result['shifts']['all'] as List<dynamic>;
      final inShifts = result['shifts']['in'] as List<dynamic>;
      final outShifts = result['shifts']['out'] as List<dynamic>;
      expect(all.length, 150);
      expect(inShifts.length, 75);
      expect(outShifts.length, 75);
      expect(_ids(all).first, isA<int>());
      expect(_ids(all).last, 150);
    },
  );

  test('stops after a short page when total is missing', () async {
    final adapter = _QueueAdapter([
      _ResponseSpec(_page([
        _shift(1, 'IN'),
        _shift(2, 'OUT'),
      ])),
    ]);

    final result = await _serviceWith(adapter).fetchShifts();

    expect(result['success'], isTrue);
    expect(adapter.callCount, 1);
    expect((result['shifts']['all'] as List<dynamic>).length, 2);
  });

  test('returns empty lists when the first page is empty', () async {
    final adapter = _QueueAdapter([
      _ResponseSpec(_page(<Shift>[], total: 0)),
    ]);

    final result = await _serviceWith(adapter).fetchShifts();

    expect(result['success'], isTrue);
    expect(adapter.callCount, 1);
    expect(result['shifts']['all'], isEmpty);
    expect(result['shifts']['in'], isEmpty);
    expect(result['shifts']['out'], isEmpty);
  });

  test('deduplicates shifts by integer shift id across pages', () async {
    final adapter = _QueueAdapter([
      _ResponseSpec(_page([_shift(1, 'IN')], total: 3)),
      _ResponseSpec(_page([
        _shift(1, 'IN'),
        _shift(2, 'OUT'),
      ], total: 3)),
    ]);

    final result = await _serviceWith(adapter).fetchShifts();

    expect(result['success'], isTrue);
    expect(adapter.callCount, 2);
    expect(adapter.capturedUris[1], contains('skip=1&limit=500'));
    expect(_ids(result['shifts']['all'] as List<dynamic>), [1, 2]);
  });

  test('returns failure without partial shifts when a later page fails', () async {
    final adapter = _QueueAdapter([
      _ResponseSpec(_page([_shift(1, 'IN')], total: 3)),
      _ResponseSpec(<String, dynamic>{}, statusCode: 500),
    ]);

    final result = await _serviceWith(adapter).fetchShifts();

    expect(result['success'], isFalse);
    expect(result['error'], isA<String>());
    expect((result['error'] as String).isNotEmpty, isTrue);
    expect(result.containsKey('shifts'), isFalse);
    expect(adapter.callCount, 2);
  });
}
