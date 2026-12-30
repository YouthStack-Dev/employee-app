import 'package:flutter/material.dart';
import '../models/announcement_model.dart';
import '../services/announcement_service.dart';

class AnnouncementProvider with ChangeNotifier {
  AnnouncementProvider({AnnouncementService? service})
    : _service = service ?? AnnouncementService();

  final AnnouncementService _service;
  int _sessionGeneration = 0;
  int _requestGeneration = 0;
  int _latestInboxRequest = 0;

  List<Announcement> _inbox = [];
  bool _isLoading = false;
  String? _error;
  int _unreadCount = 0;

  List<Announcement> get inbox => _inbox;
  bool get isLoading => _isLoading;
  String? get error => _error;
  int get unreadCount => _unreadCount;

  void clearSessionState() {
    _sessionGeneration++;
    _requestGeneration++;
    _latestInboxRequest = _requestGeneration;
    _inbox = [];
    _isLoading = false;
    _error = null;
    _unreadCount = 0;
    notifyListeners();
  }

  Future<void> fetchInbox({bool refresh = false}) async {
    if (_isLoading && !refresh) return;
    final sessionGeneration = _sessionGeneration;
    final requestGeneration = ++_requestGeneration;
    _latestInboxRequest = requestGeneration;
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final result = await _service.getInbox();
      if (sessionGeneration != _sessionGeneration ||
          _latestInboxRequest != requestGeneration) {
        return;
      }
      if (result['success'] == true && result['data'] is List<Announcement>) {
        _inbox = List<Announcement>.from(result['data'] as List<Announcement>);
        _calculateUnreadCount();
      } else {
        _error =
            result['error']?.toString() ??
            'Unable to load announcements. Please try again.';
      }
    } catch (_) {
      if (sessionGeneration == _sessionGeneration &&
          _latestInboxRequest == requestGeneration) {
        _error = 'Unable to load announcements. Please try again.';
      }
    } finally {
      if (sessionGeneration == _sessionGeneration &&
          _latestInboxRequest == requestGeneration) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  void _calculateUnreadCount() {
    _unreadCount = _inbox.where((a) => a.deliveryStatus != 'read').length;
  }

  Future<void> markAsRead(int announcementId) async {
    final index = _inbox.indexWhere((a) => a.announcementId == announcementId);
    if (index == -1) return;

    final originalAnnouncement = _inbox[index];
    if (originalAnnouncement.deliveryStatus == 'read') return;
    final sessionGeneration = _sessionGeneration;

    _inbox[index] = Announcement(
      announcementId: originalAnnouncement.announcementId,
      title: originalAnnouncement.title,
      body: originalAnnouncement.body,
      contentType: originalAnnouncement.contentType,
      mediaUrl: originalAnnouncement.mediaUrl,
      mediaFilename: originalAnnouncement.mediaFilename,
      publishedAt: originalAnnouncement.publishedAt,
      deliveryStatus: 'read',
      readAt: DateTime.now(),
      recipientId: originalAnnouncement.recipientId,
    );
    _calculateUnreadCount();
    notifyListeners();

    try {
      final result = await _service.markAsRead(announcementId);
      if (sessionGeneration != _sessionGeneration) return;
      if (result['success'] != true) {
        _rollbackMarkAsRead(announcementId, originalAnnouncement);
        _error = result['error']?.toString() ?? 'Unable to mark as read.';
        notifyListeners();
      }
    } catch (_) {
      if (sessionGeneration == _sessionGeneration) {
        _rollbackMarkAsRead(announcementId, originalAnnouncement);
        _error = 'Unable to mark as read. Please try again.';
        notifyListeners();
      }
    }
  }

  void _rollbackMarkAsRead(int announcementId, Announcement original) {
    final currentIndex = _inbox.indexWhere(
      (a) => a.announcementId == announcementId,
    );
    if (currentIndex != -1) _inbox[currentIndex] = original;
    _calculateUnreadCount();
  }
}
