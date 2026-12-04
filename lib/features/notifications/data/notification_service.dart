import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:phia_flutter/core/data/local/health_repository.dart';
// latest_all, not latest: many Indian phones report the legacy zone name
// "Asia/Calcutta", which only the full database contains. With latest.dart the
// lookup failed, the app fell back to UTC and a 09:45 reminder fired at 15:15.
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

class NotificationService {
  static final NotificationService instance = NotificationService._init();
  final FlutterLocalNotificationsPlugin _localNotifications = FlutterLocalNotificationsPlugin();

  bool _isInitialized = false;

  NotificationService._init();

  Future<void> init() async {
    if (_isInitialized) return;

    // 1. Initialize Timezones
    initTimeZoneData();
    String? timeZoneName;
    try {
      timeZoneName = await FlutterTimezone.getLocalTimezone();
    } catch (_) {}
    tz.setLocalLocation(resolveLocation(timeZoneName, DateTime.now().timeZoneOffset));

    // 2. Configure Android & iOS Initialization Settings
    const AndroidInitializationSettings androidSettings =
        AndroidInitializationSettings('@mipmap/launcher_icon');

    const DarwinInitializationSettings iosSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    const InitializationSettings initSettings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );

    // 3. Initialize Plugin
    await _localNotifications.initialize(
      initSettings,
      onDidReceiveNotificationResponse: (NotificationResponse response) {
        if (kDebugMode) {
          print('[NotificationService] Notification clicked: ${response.payload}');
        }
      },
    );

    _isInitialized = true;
    if (kDebugMode) {
      print('[NotificationService] Successfully initialized.');
    }
  }

  /// Requests the notification permission. Call it from a screen, in context,
  /// never before the first frame.
  ///
  /// Exact alarms are NOT requested here: on Android 12+ that opens a system
  /// Settings page, and on Android 14 the permission is denied by default.
  /// The reminder editor offers it with an "Allow" button instead (see
  /// [requestExactAlarms]); until then reminders use inexact delivery.
  Future<bool> requestPermissions() async {
    final status = await Permission.notification.request();
    return status.isGranted;
  }

  /// Exact delivery when the OS allows it, otherwise inexact (may arrive a few
  /// minutes late). Scheduling with exact mode when it is not allowed throws
  /// `exact_alarms_not_permitted` on Android 14+.
  Future<AndroidScheduleMode> _scheduleMode() async {
    return await canScheduleExactAlarms()
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;
  }

  /// True when Android lets the app fire reminders at the exact minute.
  /// Without it, Android may deliver a reminder up to about an hour late.
  Future<bool> canScheduleExactAlarms() async {
    try {
      final android = _localNotifications.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (android == null) return true; // Not Android: nothing to ask.
      return await android.canScheduleExactNotifications() ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Opens Android's "Alarms & reminders" page for this app. Only call this
  /// when the user asked for it (e.g. tapped "Allow"). Returns whether exact
  /// alarms are allowed afterwards.
  Future<bool> requestExactAlarms() async {
    try {
      final android = _localNotifications.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (android == null) return true;
      await android.requestExactAlarmsPermission();
    } catch (_) {}
    return canScheduleExactAlarms();
  }

  /// Loads the time zone database the app ships with.
  @visibleForTesting
  static void initTimeZoneData() => tz.initializeTimeZones();

  /// The zone reminders are scheduled in. [name] is the phone's zone name
  /// (e.g. the legacy "Asia/Calcutta"). If it is missing or unknown, a fixed
  /// zone with the phone's current offset is used, never UTC: UTC shifted
  /// every reminder by the whole offset (09:45 fired at 15:15 in India).
  @visibleForTesting
  static tz.Location resolveLocation(String? name, Duration deviceOffset) {
    if (name != null && name.isNotEmpty) {
      try {
        return tz.getLocation(name);
      } catch (_) {
        if (kDebugMode) {
          print('[NotificationService] Unknown time zone, using the device offset');
        }
      }
    }
    return _fixedOffsetLocation(deviceOffset);
  }

  /// A zone with a fixed UTC offset, used when the phone's zone name is unknown.
  static tz.Location _fixedOffsetLocation(Duration offset) {
    return tz.Location('Device', [tz.minTime], [0], [
      tz.TimeZone(offset.inMilliseconds, isDst: false, abbreviation: 'LOCAL'),
    ]);
  }

  /// Helper to get next instance of a specific time
  tz.TZDateTime _nextInstanceOfTime(int hour, int minute) {
    final tz.TZDateTime now = tz.TZDateTime.now(tz.local);
    tz.TZDateTime scheduledDate = tz.TZDateTime(tz.local, now.year, now.month, now.day, hour, minute);
    if (scheduledDate.isBefore(now)) {
      scheduledDate = scheduledDate.add(const Duration(days: 1));
    }
    return scheduledDate;
  }

  /// Helper to get next instance of a weekday at a specific time
  tz.TZDateTime _nextInstanceOfWeekdayAndTime(int weekday, int hour, int minute) {
    tz.TZDateTime scheduledDate = _nextInstanceOfTime(hour, minute);
    while (scheduledDate.weekday != weekday) {
      scheduledDate = scheduledDate.add(const Duration(days: 1));
    }
    return scheduledDate;
  }

  /// Build channel details for Android
  NotificationDetails _buildChannelDetails({
    required String channelId,
    required String channelName,
    required String channelDesc,
    Importance importance = Importance.max,
    Priority priority = Priority.high,
  }) {
    final AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
      channelId,
      channelName,
      channelDescription: channelDesc,
      importance: importance,
      priority: priority,
      styleInformation: const BigTextStyleInformation(''),
    );

    const DarwinNotificationDetails iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );

    return NotificationDetails(android: androidDetails, iOS: iosDetails);
  }

  /// Show an immediate high-priority alert (congratulatory, warnings, etc.)
  Future<void> showImmediateNotification({
    required int id,
    required String title,
    required String body,
    String channelId = 'immediate_alerts',
    String channelName = 'Immediate Alerts',
    String channelDesc = 'Critical vitals alerts and congratulations',
    String type = 'WARNING',
  }) async {
    final details = _buildChannelDetails(
      channelId: channelId,
      channelName: channelName,
      channelDesc: channelDesc,
    );

    await _localNotifications.show(id, title, body, details);

    // Save alert to SQLite DB for in-app notification log
    try {
      final repository = HealthRepository();
      await repository.saveInAppNotification({
        'id': DateTime.now().millisecondsSinceEpoch.toString(),
        'title': title,
        'body': body,
        'type': type,
        'timestamp': DateTime.now().toIso8601String(),
        'is_read': 0,
      });
    } catch (e) {
      if (kDebugMode) {
        print('[NotificationService] Failed to log immediate notification to SQLite: $e');
      }
    }
  }

  /// Trigger a phone system notification for critical vitals warnings
  Future<void> showVitalsAlert({
    required String title,
    required String body,
  }) async {
    final int notifId = DateTime.now().millisecondsSinceEpoch % 100000;
    await showImmediateNotification(
      id: notifId,
      title: title,
      body: body,
      channelId: 'vitals_warnings',
      channelName: 'Vitals Warnings',
      channelDesc: 'Alerts for abnormal vital signs outside healthy thresholds',
      type: 'VITALS_WARNING',
    );
  }

  /// Trigger a phone system notification when appointment status changes (booked, cancelled, rescheduled)
  Future<void> showAppointmentStatusAlert({
    required String title,
    required String body,
  }) async {
    final int notifId = DateTime.now().millisecondsSinceEpoch % 100000;
    await showImmediateNotification(
      id: notifId,
      title: title,
      body: body,
      channelId: 'appointment_status',
      channelName: 'Appointment Status Updates',
      channelDesc: 'Real-time notifications when appointments are confirmed, cancelled, or rescheduled',
      type: 'APPOINTMENT_STATUS',
    );
  }

  /// Schedule a one-off notification for a specific future date and time (e.g. Appointment)
  Future<void> scheduleOneOffNotification({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledDateTime,
  }) async {
    final details = _buildChannelDetails(
      channelId: 'appointments',
      channelName: 'Appointments',
      channelDesc: 'Appointment check-in alerts',
    );

    final tz.TZDateTime tzTime = tz.TZDateTime.from(scheduledDateTime, tz.local);
    if (tzTime.isBefore(tz.TZDateTime.now(tz.local))) {
      // Don't schedule past dates
      return;
    }

    await _localNotifications.zonedSchedule(
      id,
      title,
      body,
      tzTime,
      details,
      androidScheduleMode: await _scheduleMode(),
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
    );
  }

  /// Schedule 3 sequential reminders (1 hour, 30 min, 10 min) before an appointment
  Future<void> scheduleAppointmentReminders({
    required String appointmentId,
    required String doctorName,
    required String specialty,
    required DateTime appointmentTime,
    bool isVirtual = true,
  }) async {
    final int baseId = appointmentId.hashCode.abs() % 100000;
    final now = DateTime.now();

    final reminders = [
      {
        'id': baseId + 101,
        'offsetMinutes': 60,
        'title': 'Upcoming Consultation (1 Hour)',
        'body': 'Your appointment with $doctorName ($specialty) begins in 1 hour.',
      },
      {
        'id': baseId + 102,
        'offsetMinutes': 30,
        'title': 'Consultation in 30 Minutes',
        'body': 'Reminder: Your appointment with $doctorName starts in 30 minutes.',
      },
      {
        'id': baseId + 103,
        'offsetMinutes': 10,
        'title': 'Consultation in 10 Minutes',
        'body': 'Get ready! Your video consultation with $doctorName starts in 10 minutes.',
      },
    ];

    for (final rem in reminders) {
      final scheduledTime = appointmentTime.subtract(Duration(minutes: rem['offsetMinutes'] as int));
      if (scheduledTime.isAfter(now)) {
        await scheduleOneOffNotification(
          id: rem['id'] as int,
          title: rem['title'] as String,
          body: rem['body'] as String,
          scheduledDateTime: scheduledTime,
        );
        if (kDebugMode) {
          print('[NotificationService] Scheduled reminder (${rem['offsetMinutes']}m before) for $doctorName at $scheduledTime (id: ${rem['id']})');
        }
      } else {
        if (kDebugMode) {
          print('[NotificationService] Skipped reminder (${rem['offsetMinutes']}m before) as $scheduledTime is in the past.');
        }
      }
    }
  }

  /// Cancel all 3 appointment reminders
  Future<void> cancelAppointmentReminders(String appointmentId) async {
    final int baseId = appointmentId.hashCode.abs() % 100000;
    await cancelNotification(baseId + 101);
    await cancelNotification(baseId + 102);
    await cancelNotification(baseId + 103);
  }

  /// Schedule daily or weekly medication / vitals check alarms
  Future<void> scheduleReminderNotifications({
    required String reminderId,
    required String title,
    required String type,
    required String timeStr, // Format: "HH:mm"
    required String daysStr, // Format: "Sun,Mon..." or "Daily"
  }) async {
    // Clear every alarm this reminder had before. Otherwise editing a reminder
    // (e.g. Daily -> Mon, or Mon -> Tue) leaves the old alarms firing.
    await cancelReminderNotifications(reminderId);

    // Parse time
    final parts = timeStr.split(':');
    final int hour = int.parse(parts[0]);
    final int minute = int.parse(parts[1]);

    // Unique numeric ID base from reminderId hash
    final int idBase = reminderId.hashCode.abs() % 100000;

    final details = _buildChannelDetails(
      channelId: 'reminders',
      channelName: 'Reminders',
      channelDesc: 'Medication and Vitals check-in alarms',
    );

    if (daysStr.trim().toLowerCase() == 'daily') {
      // Schedule daily recurring
      final scheduledDate = _nextInstanceOfTime(hour, minute);
      await _localNotifications.zonedSchedule(
        idBase,
        '$type Reminder',
        title,
        scheduledDate,
        details,
        androidScheduleMode: await _scheduleMode(),
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        matchDateTimeComponents: DateTimeComponents.time,
      );
    } else {
      // Schedule for specific days weekly
      final days = daysStr.split(',');
      for (final day in days) {
        final weekday = _mapDayToWeekday(day);
        final scheduledDate = _nextInstanceOfWeekdayAndTime(weekday, hour, minute);
        
        // Create unique ID for each day of the week reminder
        final int finalId = idBase + weekday;

        await _localNotifications.zonedSchedule(
          finalId,
          '$type Reminder',
          title,
          scheduledDate,
          details,
          androidScheduleMode: await _scheduleMode(),
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
          matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
        );
      }
    }
  }

  /// Cancel all scheduled alarms for a specific reminder
  Future<void> cancelReminderNotifications(String reminderId) async {
    final int idBase = reminderId.hashCode.abs() % 100000;
    // Cancel the daily ID
    await _localNotifications.cancel(idBase);
    
    // Cancel all possible weekly weekday IDs (1-7)
    for (int weekday = 1; weekday <= 7; weekday++) {
      await _localNotifications.cancel(idBase + weekday);
    }
  }

  /// Cancel a single notification by exact ID
  Future<void> cancelNotification(int id) async {
    await _localNotifications.cancel(id);
  }

  /// Cancel all notifications
  Future<void> cancelAll() async {
    await _localNotifications.cancelAll();
  }

  static const int kConsultationNotificationId = 999901;

  /// Start Android 14 foreground service (microphone, optionally camera) and show ongoing notification (guide §5)
  Future<void> showConsultationInProgressNotification({
    required String doctorName,
    bool includeCamera = false,
  }) async {
    const androidDetails = AndroidNotificationDetails(
      'consultation_calls',
      'Consultation In Progress',
      channelDescription: 'Ongoing audio/video consultation with your doctor',
      importance: Importance.low,
      priority: Priority.low,
      ongoing: true,
      autoCancel: false,
      usesChronometer: true,
    );
    const notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: DarwinNotificationDetails(
        presentAlert: false,
        presentBadge: false,
        presentSound: false,
      ),
    );

    final androidPlugin = _localNotifications
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin != null) {
      try {
        final types = <AndroidServiceForegroundType>{
          AndroidServiceForegroundType.foregroundServiceTypeMicrophone,
          if (includeCamera) AndroidServiceForegroundType.foregroundServiceTypeCamera,
        };
        await androidPlugin.startForegroundService(
          kConsultationNotificationId,
          'Consultation in progress',
          'Speaking with $doctorName',
          notificationDetails: androidDetails,
          payload: 'consultation_active',
          foregroundServiceTypes: types,
        );
        return;
      } catch (e) {
        debugPrint('[NotificationService] Foreground service start fallback: $e');
      }
    }

    await _localNotifications.show(
      kConsultationNotificationId,
      'Consultation in progress',
      'Speaking with $doctorName',
      notificationDetails,
      payload: 'consultation_active',
    );
  }

  /// Stop Android foreground service and dismiss the consultation notification
  Future<void> dismissConsultationInProgressNotification() async {
    final androidPlugin = _localNotifications
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin != null) {
      try {
        await androidPlugin.stopForegroundService();
      } catch (_) {}
    }
    await _localNotifications.cancel(kConsultationNotificationId);
  }

  int _mapDayToWeekday(String dayStr) {
    switch (dayStr.trim().toLowerCase()) {
      case 'mon':
        return DateTime.monday;
      case 'tue':
        return DateTime.tuesday;
      case 'wed':
        return DateTime.wednesday;
      case 'thu':
        return DateTime.thursday;
      case 'fri':
        return DateTime.friday;
      case 'sat':
        return DateTime.saturday;
      case 'sun':
        return DateTime.sunday;
      default:
        return DateTime.monday;
    }
  }
}
