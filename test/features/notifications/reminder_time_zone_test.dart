import 'package:flutter_test/flutter_test.dart';
import 'package:phia_flutter/features/notifications/data/notification_service.dart';
import 'package:timezone/timezone.dart' as tz;

// QA DG-NOTIF-001-R: the phone reported "Asia/Calcutta", the app's zone data
// did not contain it, the app fell back to UTC, and a 09:45 reminder was
// scheduled for 15:15 local time.
void main() {
  setUpAll(NotificationService.initTimeZoneData);

  const india = Duration(hours: 5, minutes: 30);

  tz.TZDateTime nineFortyFive(tz.Location zone) => tz.TZDateTime(zone, 2026, 12, 4, 9, 45);

  test('legacy name Asia/Calcutta resolves to India time', () {
    final zone = NotificationService.resolveLocation('Asia/Calcutta', Duration.zero);
    expect(nineFortyFive(zone).timeZoneOffset, india);
    // 09:45 IST is 04:15 UTC, not 09:45 UTC (= 15:15 IST).
    expect(nineFortyFive(zone).toUtc().hour, 4);
    expect(nineFortyFive(zone).toUtc().minute, 15);
  });

  test('current name Asia/Kolkata resolves to India time', () {
    final zone = NotificationService.resolveLocation('Asia/Kolkata', Duration.zero);
    expect(nineFortyFive(zone).timeZoneOffset, india);
  });

  test('unknown or missing name uses the phone offset, never UTC', () {
    for (final name in ['Not/AZone', '', null]) {
      final zone = NotificationService.resolveLocation(name, india);
      expect(nineFortyFive(zone).timeZoneOffset, india, reason: 'name: $name');
    }
  });
}
