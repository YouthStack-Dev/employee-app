import 'package:employee_flutter/utils/time_format.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

void main() {
  group('parseUtcTimestamp', () {
    test('treats a timezone-less timestamp as UTC', () {
      final parsed = parseUtcTimestamp('2026-12-09T06:47:00.275353');

      expect(parsed, DateTime.utc(2026, 12, 9, 6, 47, 0, 275, 353));
      expect(parsed!.isUtc, isTrue);
    });

    test('parses a timestamp ending in Z as UTC', () {
      final parsed = parseUtcTimestamp('2026-12-09T06:47:00.275353Z');

      expect(parsed, DateTime.utc(2026, 12, 9, 6, 47, 0, 275, 353));
      expect(parsed!.isUtc, isTrue);
    });

    test('respects a positive timezone offset', () {
      expect(
        parseUtcTimestamp('2026-12-09T12:17:00+05:30'),
        DateTime.utc(2026, 12, 9, 6, 47),
      );
    });

    test('respects a negative timezone offset', () {
      expect(
        parseUtcTimestamp('2026-12-09T01:47:00-05:00'),
        DateTime.utc(2026, 12, 9, 6, 47),
      );
    });

    test('supports an offset without a colon', () {
      expect(
        parseUtcTimestamp('2026-12-09T12:17:00+0530'),
        DateTime.utc(2026, 12, 9, 6, 47),
      );
    });

    test('returns null for null, empty, and invalid values', () {
      expect(parseUtcTimestamp(null), isNull);
      expect(parseUtcTimestamp(''), isNull);
      expect(parseUtcTimestamp('   '), isNull);
      expect(parseUtcTimestamp('not-a-date'), isNull);
    });

    test('preserves microseconds', () {
      final parsed = parseUtcTimestamp('2026-12-09T06:47:00.275353')!;

      expect(parsed.millisecond, 275);
      expect(parsed.microsecond, 353);
    });
  });

  group('formatNotificationTimestamp', () {
    test('formats using dd MMM yyyy, h:mm a', () {
      expect(
        formatNotificationTimestamp(DateTime(2026, 12, 9, 12, 17)),
        '09 Dec 2026, 12:17 PM',
      );
    });

    test('converts UTC input to the runtime device-local timezone', () {
      final local = DateTime.utc(2026, 12, 9, 6, 47, 0, 275, 353).toLocal();
      final expected = DateFormat('dd MMM yyyy, h:mm a').format(local);

      expect(
        formatNotificationTimestamp('2026-12-09T06:47:00.275353'),
        expected,
      );
    });

    test('returns an empty string for null, empty, and invalid values', () {
      expect(formatNotificationTimestamp(null), '');
      expect(formatNotificationTimestamp(''), '');
      expect(formatNotificationTimestamp('not-a-date'), '');
    });
  });
}
