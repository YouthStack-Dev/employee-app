import 'package:flutter/material.dart';
import '../models/booking_model.dart';
import '../services/booking_service.dart';

enum BookingType { home, history }

class BookingProvider with ChangeNotifier {
  BookingProvider({BookingService? bookingService})
    : _bookingService = bookingService ?? BookingService();

  final BookingService _bookingService;
  int _requestGeneration = 0;
  int _sessionGeneration = 0;
  int _activeMutations = 0;
  final Map<BookingType, int> _latestFetchGenerationByType =
      <BookingType, int>{};
  final Map<BookingType, bool> _loadingByType = <BookingType, bool>{
    BookingType.home: false,
    BookingType.history: false,
  };
  final Map<BookingType, String?> _errorByType = <BookingType, String?>{};

  List<Booking> _homeBookings = [];
  List<Booking> _historyBookings = [];
  String? _mutationError;

  List<Booking> get homeBookings => _homeBookings;
  List<Booking> get historyBookings => _historyBookings;

  /// Compatibility getters for screens that show the upcoming-bookings state.
  bool get isLoading => isLoadingFor(BookingType.home) || _isMutationLoading;
  String? get error => errorFor(BookingType.home) ?? _mutationError;

  bool get _isMutationLoading => _activeMutations > 0;

  bool isLoadingFor(BookingType type) => _loadingByType[type] ?? false;
  String? errorFor(BookingType type) => _errorByType[type];

  bool get isRefreshingHome =>
      isLoadingFor(BookingType.home) && _homeBookings.isNotEmpty;
  bool get isRefreshingHistory =>
      isLoadingFor(BookingType.history) && _historyBookings.isNotEmpty;

  /// Clears all booking data and invalidates in-flight requests. Called on
  /// logout, forced session expiry and tenant switches.
  void clearSessionState() {
    _sessionGeneration++;
    _requestGeneration++;
    _activeMutations = 0;
    _latestFetchGenerationByType.clear();
    _loadingByType[BookingType.home] = false;
    _loadingByType[BookingType.history] = false;
    _errorByType.clear();
    _homeBookings = [];
    _historyBookings = [];
    _mutationError = null;
    notifyListeners();
  }

  void clearErrorFor(BookingType type) {
    if (_errorByType[type] == null) return;
    _errorByType[type] = null;
    notifyListeners();
  }

  Future<Map<String, dynamic>> cancelBooking(
    int bookingId, {
    String? reason,
  }) async {
    final sessionGeneration = _sessionGeneration;
    _activeMutations++;
    _mutationError = null;
    notifyListeners();

    try {
      final result = await _bookingService.cancelBooking(
        bookingId,
        reason: reason,
      );
      if (sessionGeneration != _sessionGeneration) return result;

      if (result['success'] == true) {
        // Update status locally instead of removing, as per user request.
        _updateBookingStatusLocally(bookingId, 'Cancelled');
        _mutationError = null;
      } else {
        _mutationError =
            result['error']?.toString() ??
            'Unable to cancel your booking. Please try again.';
      }
      return result;
    } catch (_) {
      const message = 'Unable to cancel your booking. Please try again.';
      if (sessionGeneration == _sessionGeneration) _mutationError = message;
      return {'success': false, 'error': message};
    } finally {
      if (sessionGeneration == _sessionGeneration && _activeMutations > 0) {
        _activeMutations--;
      }
      notifyListeners();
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

  Future<void> fetchBookings(
    int employeeId, {
    String? startDate,
    String? endDate,
    BookingType type = BookingType.home,
  }) async {
    final sessionGeneration = _sessionGeneration;
    final generation = ++_requestGeneration;
    _latestFetchGenerationByType[type] = generation;

    // Keep previously loaded rides visible while refreshing. Only the first
    // load for a type needs skeleton placeholders.
    _loadingByType[type] = true;
    _errorByType[type] = null;
    notifyListeners();

    try {
      final result = await _bookingService.fetchBookings(
        employeeId: employeeId,
        startDate: startDate,
        endDate: endDate,
      );
      if (sessionGeneration != _sessionGeneration ||
          _latestFetchGenerationByType[type] != generation) {
        return;
      }

      if (result['success'] == true) {
        final rawData = result['data'];
        var fetched = <Booking>[];
        if (rawData is List<Booking>) {
          fetched = List<Booking>.from(rawData);
        } else if (rawData is List) {
          fetched = List<Booking>.from(rawData.whereType<Booking>());
        }

        if (type == BookingType.home) {
          _homeBookings = fetched;
        } else {
          _historyBookings = fetched;
        }
        _errorByType[type] = null;
      } else {
        // A failed refresh keeps the last successful result on screen and
        // exposes the error only for the type that failed.
        _errorByType[type] =
            result['error']?.toString() ??
            'Unable to load your bookings. Please try again.';
      }
    } catch (_) {
      if (sessionGeneration == _sessionGeneration &&
          _latestFetchGenerationByType[type] == generation) {
        _errorByType[type] = 'Unable to load your bookings. Please try again.';
      }
    } finally {
      if (sessionGeneration == _sessionGeneration &&
          _latestFetchGenerationByType[type] == generation) {
        _loadingByType[type] = false;
        notifyListeners();
      }
    }
  }
}
