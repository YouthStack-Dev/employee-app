import 'package:flutter/material.dart';
import '../models/booking_model.dart';
import '../services/booking_service.dart';

enum BookingType { home, history }

class BookingProvider with ChangeNotifier {
  final BookingService _bookingService;

  BookingProvider({BookingService? bookingService})
      : _bookingService = bookingService ?? BookingService();

  List<Booking> _homeBookings = [];
  List<Booking> _historyBookings = [];

  bool _isLoadingHome = false;
  bool _isLoadingHistory = false;
  String? _homeError;
  String? _historyError;

  int _homeFetchSeq = 0;
  int _historyFetchSeq = 0;

  List<Booking> get homeBookings => _homeBookings;
  List<Booking> get historyBookings => _historyBookings;

  bool get isLoading => _isLoadingHome || _isLoadingHistory;
  bool get isLoadingHome => _isLoadingHome;
  bool get isLoadingHistory => _isLoadingHistory;
  String? get homeError => _homeError;
  String? get historyError => _historyError;
  String? get error => _historyError ?? _homeError;

  Future<Map<String, dynamic>> cancelBooking(int bookingId, {String? reason}) async {
    _isLoadingHome = true;
    notifyListeners();

    try {
      final result = await _bookingService.cancelBooking(bookingId, reason: reason);

      if (result['success']) {
        _updateBookingStatusLocally(bookingId, 'Cancelled');
        _homeError = null;
      } else {
        _homeError = result['error'];
      }
      
      _isLoadingHome = false;
      notifyListeners();
      return result;
    } catch (e) {
      _isLoadingHome = false;
      _homeError = 'Something went wrong. Please try again.';
      notifyListeners();
      return {'success': false, 'error': _homeError};
    }
  }

  void _updateBookingStatusLocally(int id, String newStatus) {
    for (int i = 0; i < _homeBookings.length; i++) {
      if (_homeBookings[i].id == id) {
        _homeBookings[i] = _homeBookings[i].copyWith(status: newStatus);
      }
    }
    for (int i = 0; i < _historyBookings.length; i++) {
      if (_historyBookings[i].id == id) {
        _historyBookings[i] = _historyBookings[i].copyWith(status: newStatus);
      }
    }
  }
  
  bool _isStale(BookingType type, int seq) =>
      type == BookingType.home ? seq != _homeFetchSeq : seq != _historyFetchSeq;

  Future<void> fetchBookings(int employeeId, {String? startDate, String? endDate, BookingType type = BookingType.home}) async {
    final isHome = type == BookingType.home;
    final int seq = isHome ? ++_homeFetchSeq : ++_historyFetchSeq;

    if (isHome) {
      _isLoadingHome = true;
      _homeError = null;
    } else {
      _isLoadingHistory = true;
      _historyError = null;
    }
    notifyListeners();

    try {
      final result = await _bookingService.fetchBookings(employeeId: employeeId, startDate: startDate, endDate: endDate);

      // A newer request superseded this one — drop the stale result.
      if (_isStale(type, seq)) return;

      if (result['success']) {
        final rawData = result['data'];
        List<Booking> fetched = [];

        if (rawData is List<Booking>) {
          fetched = rawData;
        } else if (rawData is List) {
          fetched = rawData
              .whereType<Map<String, dynamic>>()
              .map(Booking.fromJson)
              .toList();
        }

        fetched = fetched
            .where((b) => b.employeeId == null || b.employeeId == employeeId)
            .toList();

        if (isHome) {
          _homeBookings = fetched;
        } else {
          _historyBookings = fetched;
        }
      } else {
        if (isHome) {
          _homeError = result['error'];
        } else {
          _historyError = result['error'];
        }
      }
    } catch (e) {
      if (_isStale(type, seq)) return;
      if (isHome) {
        _homeError = 'Failed to load bookings. Please try again.';
      } else {
        _historyError = 'Failed to load bookings. Please try again.';
      }
    } finally {
      if (!_isStale(type, seq)) {
        if (isHome) {
          _isLoadingHome = false;
        } else {
          _isLoadingHistory = false;
        }
        notifyListeners();
      }
    }
  }
}
