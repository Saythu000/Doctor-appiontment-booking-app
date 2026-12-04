import 'package:flutter/foundation.dart';
import 'package:phia_flutter/core/data/local/health_repository.dart';
import 'package:phia_flutter/features/notifications/data/notification_service.dart';

class SettingsViewModel extends ChangeNotifier {
  final HealthRepository healthRepository;

  /// Stored values: 'kg' or 'lbs'.
  String weightUnit = 'kg';

  /// Stored values: 'cm' or 'in.' (shown to the user as feet and inches).
  String heightUnit = 'cm';
  String? lastCloudSyncTime;

  List<Map<String, dynamic>> remindersList = [];
  List<Map<String, dynamic>> inAppNotificationsList = [];
  Map<String, Map<String, double>> vitalsThresholds = {
    for (final e in kDefaultVitalsThresholds.entries) e.key: Map<String, double>.from(e.value),
  };

  SettingsViewModel({required this.healthRepository}) {
    loadAppSettings();
  }

  Future<void> loadAppSettings() async {
    weightUnit = await healthRepository.getSetting('weightUnit') ?? 'kg';
    heightUnit = await healthRepository.getSetting('heightUnit') ?? 'cm';
    lastCloudSyncTime = await healthRepository.getSetting('lastCloudSyncTime');

    // Load reminders
    remindersList = await healthRepository.getReminders();

    // Load thresholds
    final dbThresholds = await healthRepository.getVitalsThresholds();
    dbThresholds.forEach((key, val) {
      vitalsThresholds[key] = val;
    });

    // Load in-app notifications
    inAppNotificationsList = await healthRepository.getInAppNotifications();

    // Show settings even if rescheduling below fails.
    notifyListeners();

    await rescheduleAllReminders();
  }

  /// Re-creates every reminder's alarms, e.g. after the time zone data was
  /// fixed or exact alarms were allowed. One bad reminder must not stop the
  /// others from being scheduled.
  Future<void> rescheduleAllReminders() async {
    for (final r in remindersList) {
      try {
        await _applyReminderSchedule(r);
      } catch (e) {
        if (kDebugMode) {
          print('[SettingsViewModel] Failed to schedule reminder ${r['id']}: $e');
        }
      }
    }
  }

  Future<void> _applyReminderSchedule(Map<String, dynamic> r) async {
    final id = r['id'] as String;
    final isActive = (r['is_active'] as int) == 1;
    if (isActive) {
      await NotificationService.instance.scheduleReminderNotifications(
        reminderId: id,
        title: r['title'] as String,
        type: r['type'] as String,
        timeStr: r['time'] as String,
        daysStr: r['days'] as String,
      );
    } else {
      await NotificationService.instance.cancelReminderNotifications(id);
    }
  }

  /// Clears the signed-out user's reminders, thresholds and alerts from memory.
  /// (The database rows and OS notifications are wiped by AuthViewModel.)
  void resetState() {
    remindersList = [];
    inAppNotificationsList = [];
    vitalsThresholds = {
      for (final e in kDefaultVitalsThresholds.entries) e.key: Map<String, double>.from(e.value),
    };
    notifyListeners();
  }

  // --- Units ---------------------------------------------------------------
  // Health data is always stored in kg and cm; these only change what the
  // user sees and types.

  bool get usesPounds => weightUnit == 'lbs';
  bool get usesFeetInches => heightUnit != 'cm';

  String formatWeight(double kg) => UnitFormat.weight(kg, pounds: usesPounds);
  String formatHeight(double cm) => UnitFormat.height(cm, feetInches: usesFeetInches);

  Future<void> saveSetting(String key, String value) async {
    await healthRepository.saveSetting(key, value);
    if (key == 'weightUnit') weightUnit = value;
    if (key == 'heightUnit') heightUnit = value;
    notifyListeners();
  }

  Future<void> saveReminder(Map<String, dynamic> reminder) async {
    await healthRepository.saveReminder(reminder);
    remindersList = await healthRepository.getReminders();

    final id = reminder['id'] as String;
    final isActive = (reminder['is_active'] as int) == 1;

    if (isActive) {
      await NotificationService.instance.scheduleReminderNotifications(
        reminderId: id,
        title: reminder['title'] as String,
        type: reminder['type'] as String,
        timeStr: reminder['time'] as String,
        daysStr: reminder['days'] as String,
      );
    } else {
      await NotificationService.instance.cancelReminderNotifications(id);
    }

    notifyListeners();
  }

  Future<void> toggleReminder(String id, bool isActive) async {
    final reminderMap = remindersList.firstWhere((r) => r['id'] == id);
    final updated = Map<String, dynamic>.from(reminderMap);
    updated['is_active'] = isActive ? 1 : 0;

    await healthRepository.saveReminder(updated);
    remindersList = await healthRepository.getReminders();

    if (isActive) {
      await NotificationService.instance.scheduleReminderNotifications(
        reminderId: id,
        title: updated['title'] as String,
        type: updated['type'] as String,
        timeStr: updated['time'] as String,
        daysStr: updated['days'] as String,
      );
    } else {
      await NotificationService.instance.cancelReminderNotifications(id);
    }

    notifyListeners();
  }

  Future<void> deleteReminder(String id) async {
    // Drop it from the list first so a swiped-away Dismissible is not rebuilt.
    remindersList = remindersList.where((r) => r['id'] != id).toList();
    notifyListeners();
    await healthRepository.deleteReminder(id);
    remindersList = await healthRepository.getReminders();
    await NotificationService.instance.cancelReminderNotifications(id);
    notifyListeners();
  }

  Future<void> saveThreshold(String metric, double minVal, double maxVal) async {
    await healthRepository.saveVitalThreshold(metric, minVal, maxVal);
    vitalsThresholds[metric] = {'min': minVal, 'max': maxVal};
    notifyListeners();
  }

  // --- In-App Notifications State Handlers ---
  Future<void> fetchInAppNotifications() async {
    inAppNotificationsList = await healthRepository.getInAppNotifications();
    notifyListeners();
  }

  Future<void> addInAppNotification(String title, String body, String type) async {
    final notification = {
      'id': DateTime.now().millisecondsSinceEpoch.toString(),
      'title': title,
      'body': body,
      'type': type,
      'timestamp': DateTime.now().toIso8601String(),
      'is_read': 0,
    };
    await healthRepository.saveInAppNotification(notification);
    await fetchInAppNotifications();
  }

  Future<void> markNotificationAsRead(String id) async {
    await healthRepository.markNotificationAsRead(id);
    await fetchInAppNotifications();
  }

  Future<void> deleteInAppNotification(String id) async {
    // Remove from the list first: a swiped-away Dismissible must not come back
    // in a rebuild while the database delete is still running.
    inAppNotificationsList = inAppNotificationsList.where((n) => n['id'] != id).toList();
    notifyListeners();
    await healthRepository.deleteInAppNotification(id);
    await fetchInAppNotifications();
  }

  Future<void> clearAllInAppNotifications() async {
    await healthRepository.clearAllInAppNotifications();
    await fetchInAppNotifications();
  }
}

/// Unit conversion and display helpers (pure functions, easy to test).
abstract final class UnitFormat {
  static const double kgPerPound = 0.45359237;
  static const double cmPerInch = 2.54;

  static double kgToPounds(double kg) => kg / kgPerPound;
  static double poundsToKg(double lb) => lb * kgPerPound;

  /// Whole feet and remaining inches (0-11) for a height in cm.
  static (int feet, int inches) cmToFeetInches(double cm) {
    final totalInches = (cm / cmPerInch).round();
    return (totalInches ~/ 12, totalInches % 12);
  }

  static double feetInchesToCm(int feet, int inches) => (feet * 12 + inches) * cmPerInch;

  /// "72.5 kg" / "159.8 lb", or "--" when unknown.
  static String weight(double kg, {required bool pounds}) {
    if (kg <= 0) return '--';
    return pounds ? '${kgToPounds(kg).toStringAsFixed(1)} lb' : '${kg.toStringAsFixed(1)} kg';
  }

  /// "175 cm" / "5 ft 9 in", or "--" when unknown.
  static String height(double cm, {required bool feetInches}) {
    if (cm <= 0) return '--';
    if (!feetInches) return '${cm.toStringAsFixed(0)} cm';
    final (ft, inch) = cmToFeetInches(cm);
    return '$ft ft $inch in';
  }
}
