import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../models/booking_model.dart';
import '../services/booking_service.dart';

enum BookingType { home, history }

class BookingProvider with ChangeNotifier {
  BookingProvider({BookingService? bookingService})
    : _bookingService = bookingService ?? BookingService();

  final BookingService _bookingService;
  int _requestGeneration = 0;
  final Set<int> _activeRequests = <int>{};
  final Map<BookingType, int> _latestFetchGenerationByType =
      <BookingType, int>{};

  List<Booking> _homeBookings = [];
  List<Booking> _historyBookings = [];

  bool _isLoading = false;
  String? _error;

  List<Booking> get homeBookings => _homeBookings;
  List<Booking> get historyBookings => _historyBookings;

  // Backward compatibility getter if needed, but better to force usage of specific lists
  // List<Booking> get bookings => _homeBookings;

  bool get isLoading => _isLoading;
  String? get error => _error;

  /// Clears all booking data and invalidates in-flight requests. Called on
  /// logout, forced session expiry and tenant switches.
  void clearSessionState() {
    _requestGeneration++;
    _activeRequests.clear();
    _latestFetchGenerationByType.clear();
    _homeBookings = [];
    _historyBookings = [];
    _isLoading = false;
    _error = null;
    notifyListeners();
  }

  int _beginRequest() {
    final int generation = ++_requestGeneration;
    _activeRequests.add(generation);
    _isLoading = true;
    return generation;
  }

  void _finishRequest(int generation) {
    _activeRequests.remove(generation);
    _isLoading = _activeRequests.isNotEmpty;
  }

  Future<Map<String, dynamic>> cancelBooking(
    int bookingId, {
    String? reason,
  }) async {
    final int generation = _beginRequest();
    notifyListeners();

    try {
      final result = await _bookingService.cancelBooking(
        bookingId,
        reason: reason,
      );

      if (result['success']) {
        // Update status locally instead of removing, as per user request
        _updateBookingStatusLocally(bookingId, 'Cancelled');
        _error = null;
      } else {
        _error = result['error'];
      }

      return result;
    } catch (e) {
      _error = 'Unexpected error: $e';
      return {'success': false, 'error': _error};
    } finally {
      _finishRequest(generation);
      notifyListeners();
    }
  }

  void _updateBookingStatusLocally(int id, String newStatus) {
    // Helper to update status in both lists if present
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

  Future<void> fetchBookings(
    int employeeId, {
    String? startDate,
    String? endDate,
    BookingType type = BookingType.home,
  }) async {
    final int generation = _beginRequest();
    _latestFetchGenerationByType[type] = generation;

    if (type == BookingType.home) {
      _homeBookings = [];
    }
    _error = null;
    notifyListeners();

    debugPrint(
      '🔵 PROVIDER: Calling fetchBookings for employeeId=$employeeId, type=$type',
    );
    try {
      final result = await _bookingService.fetchBookings(
        employeeId: employeeId,
        startDate: startDate,
        endDate: endDate,
      );
      final bool isLatest = _latestFetchGenerationByType[type] == generation;

      if (!isLatest) {
        return;
      }

      debugPrint(
        '🔵 PROVIDER: Result success=${result['success']}, error=${result['error']}',
      );

      if (result['success']) {
        final rawData = result['data'];
        debugPrint(
          '🔵 PROVIDER: rawData type=${rawData.runtimeType}, length=${rawData is List ? rawData.length : 'N/A'}',
        );
        List<Booking> fetched = [];

        if (rawData is List) {
          try {
            fetched = rawData.cast<Booking>();
          } catch (e) {
            debugPrint(
              '🔵 PROVIDER: cast<Booking> failed: $e, using List.from fallback',
            );
            // Fallback if cast fails
            fetched = List<Booking>.from(rawData);
          }
        }

        debugPrint(
          '🔵 PROVIDER: fetched ${fetched.length} bookings for type=$type',
        );
        if (fetched.isNotEmpty) {
          debugPrint(
            '🔵 PROVIDER: First booking id=${fetched[0].id}, status=${fetched[0].status}, date=${fetched[0].date}',
          );
        }

        if (type == BookingType.home) {
          _homeBookings = fetched;
          debugPrint(
            '🔵 PROVIDER: Set _homeBookings, now has ${_homeBookings.length} items',
          );
        } else {
          _historyBookings = fetched;
          debugPrint(
            '🔵 PROVIDER: Set _historyBookings, now has ${_historyBookings.length} items',
          );
        }
        _error = null;
      } else {
        if (type == BookingType.home) {
          _homeBookings = [];
        }
        _error = result['error'];
        debugPrint('🔵 PROVIDER: ERROR = $_error');
      }
    } finally {
      _finishRequest(generation);
      notifyListeners();
    }
  }
}
