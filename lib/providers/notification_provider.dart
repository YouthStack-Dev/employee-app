import 'package:flutter/material.dart';
import '../models/notification_model.dart';
import '../services/notification_service.dart';

class NotificationProvider with ChangeNotifier {
  NotificationProvider({NotificationService? service})
    : _service = service ?? NotificationService();

  final NotificationService _service;
  int _sessionGeneration = 0;
  int _requestGeneration = 0;
  int _latestRequest = 0;

  List<NotificationModel> _notifications = [];
  bool _isLoading = false;
  String? _error;
  bool _hasMore = true;
  int _currentPage = 1;

  List<NotificationModel> get notifications => _notifications;
  bool get isLoading => _isLoading;
  String? get error => _error;
  bool get hasMore => _hasMore;

  void clearSessionState() {
    _sessionGeneration++;
    _requestGeneration++;
    _latestRequest = _requestGeneration;
    _notifications = [];
    _isLoading = false;
    _error = null;
    _hasMore = true;
    _currentPage = 1;
    notifyListeners();
  }

  Future<void> fetchNotifications({bool refresh = false}) async {
    if (_isLoading && !refresh) return;
    final sessionGeneration = _sessionGeneration;
    final requestGeneration = ++_requestGeneration;
    _latestRequest = requestGeneration;

    if (refresh) {
      _currentPage = 1;
      _hasMore = true;
    }
    if (!_hasMore) return;

    final page = _currentPage;
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final result = await _service.getNotifications(page: page, pageSize: 20);
      if (sessionGeneration != _sessionGeneration ||
          _latestRequest != requestGeneration) {
        return;
      }

      if (result['success'] == true) {
        final fetched = result['data'] is List<NotificationModel>
            ? List<NotificationModel>.from(
                result['data'] as List<NotificationModel>,
              )
            : <NotificationModel>[];
        if (refresh) {
          _notifications = fetched;
        } else {
          final existingIds = _notifications.map((n) => n.id).toSet();
          _notifications.addAll(fetched.where((n) => existingIds.add(n.id)));
        }
        if (fetched.isEmpty) {
          _hasMore = false;
        } else {
          _currentPage = page + 1;
        }
        _error = null;
      } else {
        _error =
            result['error']?.toString() ??
            'Unable to load notifications. Please try again.';
      }
    } catch (_) {
      if (sessionGeneration == _sessionGeneration &&
          _latestRequest == requestGeneration) {
        _error = 'Unable to load notifications. Please try again.';
      }
    } finally {
      if (sessionGeneration == _sessionGeneration &&
          _latestRequest == requestGeneration) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  Future<bool> clearAllNotifications() async {
    if (_isLoading) return false;
    final sessionGeneration = _sessionGeneration;
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final result = await _service.clearNotifications();
      if (sessionGeneration != _sessionGeneration) return false;
      if (result['success'] == true) {
        _notifications.clear();
        _hasMore = false;
        _currentPage = 1;
        _error = null;
        return true;
      }
      _error =
          result['error']?.toString() ??
          'Unable to clear notifications. Please try again.';
      return false;
    } catch (_) {
      if (sessionGeneration == _sessionGeneration) {
        _error = 'Unable to clear notifications. Please try again.';
      }
      return false;
    } finally {
      if (sessionGeneration == _sessionGeneration) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }
}
