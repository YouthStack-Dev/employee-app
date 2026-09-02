import 'package:flutter/material.dart';
import '../models/booking_model.dart';
import '../services/booking_service.dart';

enum BookingType { home, history }

class BookingProvider with ChangeNotifier {
  final BookingService _bookingService = BookingService();
  
  List<Booking> _homeBookings = [];
  List<Booking> _historyBookings = [];
  int? _currentEmployeeId;
  
  bool _isLoadingHome = false;
  bool _isLoadingHistory = false;
  String? _error;

  List<Booking> get homeBookings => _homeBookings;
  List<Booking> get historyBookings => _historyBookings;

  bool get isLoading => _isLoadingHome || _isLoadingHistory;
  bool get isLoadingHome => _isLoadingHome;
  bool get isLoadingHistory => _isLoadingHistory;
  String? get error => _error;

  Future<Map<String, dynamic>> cancelBooking(int bookingId, {String? reason}) async {
    _isLoadingHome = true;
    notifyListeners();

    try {
      final result = await _bookingService.cancelBooking(bookingId, reason: reason);

      if (result['success']) {
        _updateBookingStatusLocally(bookingId, 'Cancelled');
        _error = null;
      } else {
        _error = result['error'];
      }
      
      _isLoadingHome = false;
      notifyListeners();
      return result;
    } catch (e) {
      _isLoadingHome = false;
      _error = 'Unexpected error: $e';
      notifyListeners();
      return {'success': false, 'error': _error};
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
  
  Future<void> fetchBookings(int employeeId, {String? startDate, String? endDate, BookingType type = BookingType.home}) async {
    if (type == BookingType.home) {
      _isLoadingHome = true;
    } else {
      _isLoadingHistory = true;
    }
    _error = null;
    _currentEmployeeId = employeeId;
    notifyListeners();

    try {
      final result = await _bookingService.fetchBookings(employeeId: employeeId, startDate: startDate, endDate: endDate);
      
      if (result['success']) {
        final rawData = result['data'];
        List<Booking> fetched = [];
        
        if (rawData is List) {
           try {
               fetched = rawData.cast<Booking>();
           } catch (e) {
               fetched = List<Booking>.from(rawData);
           }
        }

        if (_currentEmployeeId != null) {
          fetched = fetched.where((b) => b.employeeId == null || b.employeeId == _currentEmployeeId).toList();
        }
        
        if (type == BookingType.home) {
          _homeBookings = fetched;
        } else {
          _historyBookings = fetched;
        }
        _error = null;
      } else {
        _error = result['error'];
      }
    } catch (e) {
      _error = 'Failed to load bookings. Please try again.';
    } finally {
      if (type == BookingType.home) {
        _isLoadingHome = false;
      } else {
        _isLoadingHistory = false;
      }
      notifyListeners();
    }
  }
}
