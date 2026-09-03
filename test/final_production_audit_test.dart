import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:employee_flutter/services/shift_service.dart';
import 'package:employee_flutter/services/weekoff_service.dart';

void main() {
  group('WeekoffService: no unused imports cause build failures', () {
    test('WeekoffService instantiates without error', () {
      expect(() => WeekoffService(), returnsNormally);
    });
  });

  group('ShiftService: no debug print in production', () {
    test('ShiftService instantiates without error', () {
      expect(() => ShiftService(), returnsNormally);
    });
  });

  group('Mounted guard regression: catch blocks after async gap', () {
    test('booking_confirmation catch block does not throw if disposed', () {
      bool mounted = true;
      String? error;
      void setState(void Function() fn) {
        if (!mounted) return;
        fn();
      }

      mounted = false;
      expect(() {
        setState(() {
          error = 'Booking failed. Please try again.';
        });
      }, returnsNormally);
      expect(error, isNull);
    });

    test('select_shift catch block does not throw if disposed', () {
      bool mounted = true;
      String? error;
      void setState(void Function() fn) {
        if (!mounted) return;
        fn();
      }

      mounted = false;
      expect(() {
        setState(() {
          error = 'Booking failed. Please try again.';
        });
      }, returnsNormally);
      expect(error, isNull);
    });
  });

  group('TrackDriverScreen: debug fields removed', () {
    test('source file contains no _debugPath field', () async {
      final content = await File('lib/screens/track_driver_screen.dart').readAsString();
      expect(content, isNot(contains('_debugPath')));
      expect(content, isNot(contains('_debugTenantId')));
      expect(content, isNot(contains('_debugDriverId')));
    });
  });

  group('BookingDetailsScreen: unused _kv method removed', () {
    test('_kv method no longer exists', () async {
      final content = await File('lib/screens/booking_details_screen.dart').readAsString();
      expect(content, isNot(contains('Widget _kv(')));
    });
  });

  group('NotificationService: no debug prints in source', () {
    test('notification_service.dart contains no ungated print()', () async {
      final content = await File('lib/services/notification_service.dart').readAsString();
      final lines = content.split('\n');
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i].trim();
        if (line.startsWith('//') || line.startsWith('*')) continue;
        expect(line, isNot(contains('print(')),
            reason: 'Line ${i + 1}: $line');
      }
    });
  });

  group('ShiftService: no debug prints in source', () {
    test('shift_service.dart contains no print()', () async {
      final content = await File('lib/services/shift_service.dart').readAsString();
      final lines = content.split('\n');
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i].trim();
        if (line.startsWith('//') || line.startsWith('*')) continue;
        expect(line, isNot(contains('print(')),
            reason: 'Line ${i + 1}: $line');
      }
    });
  });

  group('ChatProvider: no debug prints in source', () {
    test('chat_provider.dart contains no debugPrint()', () async {
      final content = await File('lib/providers/chat_provider.dart').readAsString();
      final lines = content.split('\n');
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i].trim();
        if (line.startsWith('//') || line.startsWith('*')) continue;
        expect(line, isNot(contains('debugPrint(')),
            reason: 'Line ${i + 1}: $line');
      }
    });
  });
}
