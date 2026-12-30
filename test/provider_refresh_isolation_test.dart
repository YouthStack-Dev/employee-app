import 'dart:async';

import 'package:employee_flutter/models/announcement_model.dart';
import 'package:employee_flutter/models/booking_model.dart';
import 'package:employee_flutter/providers/announcement_provider.dart';
import 'package:employee_flutter/providers/booking_provider.dart';
import 'package:employee_flutter/services/announcement_service.dart';
import 'package:employee_flutter/services/booking_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeBookingService extends BookingService {
  final List<Future<Map<String, dynamic>> Function()> _responses = [];

  void enqueue(Future<Map<String, dynamic>> Function() response) {
    _responses.add(response);
  }

  @override
  Future<Map<String, dynamic>> fetchBookings({
    required int employeeId,
    String? startDate,
    String? endDate,
  }) {
    return _responses.removeAt(0)();
  }
}

class _FakeAnnouncementService extends AnnouncementService {
  final List<Future<Map<String, dynamic>> Function()> _inboxResponses = [];
  final List<Future<Map<String, dynamic>> Function()> _markReadResponses = [];

  void enqueueInbox(Future<Map<String, dynamic>> Function() response) {
    _inboxResponses.add(response);
  }

  void enqueueMarkAsRead(Future<Map<String, dynamic>> Function() response) {
    _markReadResponses.add(response);
  }

  @override
  Future<Map<String, dynamic>> getInbox({
    bool unreadOnly = false,
    int page = 1,
    int pageSize = 20,
  }) {
    return _inboxResponses.removeAt(0)();
  }

  @override
  Future<Map<String, dynamic>> markAsRead(int announcementId) {
    return _markReadResponses.removeAt(0)();
  }
}

Booking _booking(int id) => Booking(
  id: id,
  status: 'Request',
  date: '2026-12-30',
  logType: 'Login',
);

Announcement _announcement(int id, {String status = 'pending'}) => Announcement(
  announcementId: id,
  title: 'Announcement $id',
  contentType: 'text',
  deliveryStatus: status,
  recipientId: 1,
);

void main() {
  group('BookingProvider refresh isolation', () {
    test('failed refresh keeps previous home rides and flags only home',
        () async {
      final service = _FakeBookingService();
      final provider = BookingProvider(bookingService: service);

      service.enqueue(
        () async => {
          'success': true,
          'data': [_booking(1)],
        },
      );
      await provider.fetchBookings(1, type: BookingType.home);
      expect(provider.homeBookings.map((b) => b.id), [1]);
      expect(provider.errorFor(BookingType.home), isNull);

      final gate = Completer<Map<String, dynamic>>();
      service.enqueue(() => gate.future);
      final refresh = provider.fetchBookings(1, type: BookingType.home);

      expect(provider.homeBookings.map((b) => b.id), [1]);
      expect(provider.isLoadingFor(BookingType.home), isTrue);
      expect(provider.isRefreshingHome, isTrue);
      expect(provider.errorFor(BookingType.home), isNull);

      gate.complete({'success': false, 'error': 'Unable to refresh rides'});
      await refresh;

      expect(provider.homeBookings.map((b) => b.id), [1]);
      expect(provider.isLoadingFor(BookingType.home), isFalse);
      expect(provider.isRefreshingHome, isFalse);
      expect(provider.errorFor(BookingType.home), 'Unable to refresh rides');
      expect(provider.errorFor(BookingType.history), isNull);
    });

    test('home and history loading and errors are isolated', () async {
      final service = _FakeBookingService();
      final provider = BookingProvider(bookingService: service);

      service.enqueue(
        () async => {
          'success': true,
          'data': [_booking(1)],
        },
      );
      await provider.fetchBookings(1, type: BookingType.home);

      service.enqueue(
        () async => {'success': false, 'error': 'History failed to load'},
      );
      await provider.fetchBookings(1, type: BookingType.history);

      expect(provider.homeBookings.map((b) => b.id), [1]);
      expect(provider.historyBookings, isEmpty);
      expect(provider.errorFor(BookingType.home), isNull);
      expect(provider.errorFor(BookingType.history), 'History failed to load');

      service.enqueue(
        () async => {
          'success': true,
          'data': [_booking(2)],
        },
      );
      await provider.fetchBookings(1, type: BookingType.history);

      expect(provider.historyBookings.map((b) => b.id), [2]);
      expect(provider.errorFor(BookingType.history), isNull);
      expect(provider.homeBookings.map((b) => b.id), [1]);
    });

    test('stale home response cannot overwrite a newer refresh', () async {
      final service = _FakeBookingService();
      final provider = BookingProvider(bookingService: service);

      final firstGate = Completer<Map<String, dynamic>>();
      final secondGate = Completer<Map<String, dynamic>>();
      service.enqueue(() => firstGate.future);
      service.enqueue(() => secondGate.future);

      final first = provider.fetchBookings(1, type: BookingType.home);
      final second = provider.fetchBookings(1, type: BookingType.home);

      secondGate.complete({
        'success': true,
        'data': [_booking(2)],
      });
      await second;
      expect(provider.homeBookings.map((b) => b.id), [2]);
      expect(provider.isLoadingFor(BookingType.home), isFalse);

      firstGate.complete({
        'success': true,
        'data': [_booking(1)],
      });
      await first;
      expect(provider.homeBookings.map((b) => b.id), [2]);
      expect(provider.isLoadingFor(BookingType.home), isFalse);
    });

    test('clearSessionState drops data and ignores an in-flight response',
        () async {
      final service = _FakeBookingService();
      final provider = BookingProvider(bookingService: service);

      service.enqueue(
        () async => {
          'success': true,
          'data': [_booking(1)],
        },
      );
      await provider.fetchBookings(1, type: BookingType.home);

      final gate = Completer<Map<String, dynamic>>();
      service.enqueue(() => gate.future);
      final refresh = provider.fetchBookings(1, type: BookingType.home);

      provider.clearSessionState();
      expect(provider.homeBookings, isEmpty);
      expect(provider.isLoadingFor(BookingType.home), isFalse);
      expect(provider.error, isNull);

      gate.complete({
        'success': true,
        'data': [_booking(2)],
      });
      await refresh;
      expect(provider.homeBookings, isEmpty);
      expect(provider.isLoadingFor(BookingType.home), isFalse);
    });
  });

  group('AnnouncementProvider refresh and mark-as-read', () {
    test('failed refresh keeps existing announcements visible', () async {
      final service = _FakeAnnouncementService();
      final provider = AnnouncementProvider(service: service);

      service.enqueueInbox(
        () async => {
          'success': true,
          'data': [_announcement(1), _announcement(2)],
        },
      );
      await provider.fetchInbox();
      expect(provider.inbox.map((a) => a.announcementId), [1, 2]);
      expect(provider.unreadCount, 2);

      service.enqueueInbox(
        () async => {'success': false, 'error': 'Unable to refresh'},
      );
      await provider.fetchInbox(refresh: true);

      expect(provider.inbox.map((a) => a.announcementId), [1, 2]);
      expect(provider.unreadCount, 2);
      expect(provider.error, 'Unable to refresh');
      expect(provider.isLoading, isFalse);

      service.enqueueInbox(
        () async => {
          'success': true,
          'data': [_announcement(2, status: 'read')],
        },
      );
      await provider.fetchInbox(refresh: true);

      expect(provider.inbox.map((a) => a.announcementId), [2]);
      expect(provider.unreadCount, 0);
      expect(provider.error, isNull);
    });

    test('failed mark-as-read rolls back the optimistic read state', () async {
      final service = _FakeAnnouncementService();
      final provider = AnnouncementProvider(service: service);

      service.enqueueInbox(
        () async => {
          'success': true,
          'data': [_announcement(1)],
        },
      );
      await provider.fetchInbox();
      expect(provider.unreadCount, 1);

      service.enqueueMarkAsRead(
        () async => {'success': false, 'error': 'Could not mark as read'},
      );
      await provider.markAsRead(1);

      expect(provider.inbox.single.deliveryStatus, 'pending');
      expect(provider.unreadCount, 1);
      expect(provider.error, 'Could not mark as read');
    });

    test('clearSessionState clears inbox and ignores in-flight fetch',
        () async {
      final service = _FakeAnnouncementService();
      final provider = AnnouncementProvider(service: service);

      final gate = Completer<Map<String, dynamic>>();
      service.enqueueInbox(() => gate.future);
      final fetch = provider.fetchInbox();
      expect(provider.isLoading, isTrue);

      provider.clearSessionState();
      expect(provider.inbox, isEmpty);
      expect(provider.unreadCount, 0);
      expect(provider.isLoading, isFalse);

      gate.complete({
        'success': true,
        'data': [_announcement(1)],
      });
      await fetch;

      expect(provider.inbox, isEmpty);
      expect(provider.unreadCount, 0);
      expect(provider.isLoading, isFalse);
    });
  });
}
