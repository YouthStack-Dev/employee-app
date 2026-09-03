import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:employee_flutter/models/booking_model.dart';
import 'package:employee_flutter/providers/booking_provider.dart';
import 'package:employee_flutter/services/booking_service.dart';

class FakeBookingService extends BookingService {
  final List<Completer<Map<String, dynamic>>> pending = [];
  int fetchCalls = 0;
  final List<String?> requestedStartDates = [];

  @override
  Future<Map<String, dynamic>> fetchBookings({
    required int employeeId,
    String? startDate,
    String? endDate,
  }) {
    fetchCalls++;
    requestedStartDates.add(startDate);
    final completer = Completer<Map<String, dynamic>>();
    pending.add(completer);
    return completer.future;
  }
}

Booking _booking(int id, {int? employeeId = 7, String? date}) {
  return Booking.fromJson({
    'booking_id': id,
    'employee_id': employeeId,
    'status': 'Scheduled',
    'booking_date': date,
  });
}

void main() {
  group('BookingProvider.fetchBookings', () {
    test('rapid date change: latest request wins, stale response dropped',
        () async {
      final service = FakeBookingService();
      final provider = BookingProvider(bookingService: service);

      final first = provider.fetchBookings(
        7,
        startDate: '2026-09-01',
        endDate: '2026-09-01',
        type: BookingType.history,
      );
      final second = provider.fetchBookings(
        7,
        startDate: '2026-09-02',
        endDate: '2026-09-02',
        type: BookingType.history,
      );

      expect(provider.isLoadingHistory, isTrue);

      service.pending[1].complete({
        'success': true,
        'data': <Booking>[_booking(2, date: '2026-09-02')],
      });
      await second;

      expect(provider.historyBookings.single.date, '2026-09-02');
      expect(provider.isLoadingHistory, isFalse);

      service.pending[0].complete({
        'success': true,
        'data': <Booking>[_booking(1, date: '2026-09-01')],
      });
      await first;

      expect(provider.historyBookings.single.date, '2026-09-02',
          reason: 'stale response must not overwrite newer data');
      expect(provider.historyError, isNull);
      expect(provider.isLoadingHistory, isFalse);
    });

    test('stale error response does not clobber newer success', () async {
      final service = FakeBookingService();
      final provider = BookingProvider(bookingService: service);

      final first = provider.fetchBookings(
        7,
        startDate: '2026-09-01',
        endDate: '2026-09-01',
        type: BookingType.history,
      );
      final second = provider.fetchBookings(
        7,
        startDate: '2026-09-02',
        endDate: '2026-09-02',
        type: BookingType.history,
      );

      service.pending[1].complete({
        'success': true,
        'data': <Booking>[_booking(2, date: '2026-09-02')],
      });
      await second;

      service.pending[0].complete({
        'success': false,
        'error': 'No internet connection',
      });
      await first;

      expect(provider.historyError, isNull);
      expect(provider.historyBookings.single.date, '2026-09-02');
      expect(provider.isLoadingHistory, isFalse);
    });

    test('API error stops loading and sets historyError', () async {
      final service = FakeBookingService();
      final provider = BookingProvider(bookingService: service);

      final fetch = provider.fetchBookings(
        7,
        startDate: '2026-09-01',
        endDate: '2026-09-01',
        type: BookingType.history,
      );
      expect(provider.isLoadingHistory, isTrue);

      service.pending[0].complete({
        'success': false,
        'error': 'Request timed out. Please try again.',
      });
      await fetch;

      expect(provider.isLoadingHistory, isFalse);
      expect(provider.historyError, 'Request timed out. Please try again.');
      expect(provider.homeError, isNull);
    });

    test('unexpected exception stops loading and sets error', () async {
      final service = FakeBookingService();
      final provider = BookingProvider(bookingService: service);

      final fetch = provider.fetchBookings(
        7,
        startDate: '2026-09-01',
        endDate: '2026-09-01',
        type: BookingType.history,
      );
      service.pending[0].completeError(Exception('socket broke'));
      await fetch;

      expect(provider.isLoadingHistory, isFalse);
      expect(provider.historyError, isNotNull);
    });

    test('home and history loading flags are independent', () async {
      final service = FakeBookingService();
      final provider = BookingProvider(bookingService: service);

      final home = provider.fetchBookings(7, type: BookingType.home);
      final history = provider.fetchBookings(
        7,
        startDate: '2026-09-01',
        endDate: '2026-09-01',
        type: BookingType.history,
      );

      expect(provider.isLoadingHome, isTrue);
      expect(provider.isLoadingHistory, isTrue);

      service.pending[1].complete({'success': true, 'data': <Booking>[]});
      await history;

      expect(provider.isLoadingHistory, isFalse);
      expect(provider.isLoadingHome, isTrue,
          reason: 'history completion must not stop home loading');

      service.pending[0].complete({'success': true, 'data': <Booking>[]});
      await home;
      expect(provider.isLoadingHome, isFalse);
      expect(provider.isLoading, isFalse);
    });

    test('bookings for other employees are filtered out', () async {
      final service = FakeBookingService();
      final provider = BookingProvider(bookingService: service);

      final fetch = provider.fetchBookings(
        7,
        startDate: '2026-09-01',
        endDate: '2026-09-01',
        type: BookingType.history,
      );
      service.pending[0].complete({
        'success': true,
        'data': <Booking>[
          _booking(1, employeeId: 999),
          _booking(2, employeeId: 7),
          _booking(3, employeeId: null),
        ],
      });
      await fetch;

      expect(provider.historyBookings.map((b) => b.id), [2, 3]);
    });

    test('null / malformed data shapes never crash and stop loading',
        () async {
      final service = FakeBookingService();
      final provider = BookingProvider(bookingService: service);

      final f1 = provider.fetchBookings(7, type: BookingType.history);
      service.pending[0].complete({'success': true, 'data': null});
      await f1;
      expect(provider.historyBookings, isEmpty);
      expect(provider.isLoadingHistory, isFalse);

      final f2 = provider.fetchBookings(7, type: BookingType.history);
      service.pending[1].complete({
        'success': true,
        'data': {'items': 'not-a-list'},
      });
      await f2;
      expect(provider.historyBookings, isEmpty);
      expect(provider.isLoadingHistory, isFalse);
    });

    test('raw map payloads are parsed via Booking.fromJson', () async {
      final service = FakeBookingService();
      final provider = BookingProvider(bookingService: service);

      final fetch = provider.fetchBookings(7, type: BookingType.history);
      service.pending[0].complete({
        'success': true,
        'data': [
          {'booking_id': 10, 'employee_id': 7, 'status': 'Completed'},
        ],
      });
      await fetch;

      expect(provider.historyBookings.single.id, 10);
      expect(provider.historyBookings.single.status, 'Completed');
    });
  });
}
