import 'package:phia_flutter/core/theme/app_colors.dart';

/// How an appointment status is shown to the patient.
///
/// Every screen uses this one mapping so the same appointment never reads
/// "CONFIRMED" in one place and "BOOKED" or "Cancelled" in another.
class AppointmentStatusStyle {
  final String label;
  final String description;
  /// Colour family; the theme turns it into readable light/dark colours.
  final StatusTone tone;
  /// Whether the patient can join the consultation meeting.
  final bool canJoin;
  /// True for entered-in-error appointments which should be hidden from UI.
  final bool isHidden;

  const AppointmentStatusStyle({
    required this.label,
    required this.description,
    required this.tone,
    this.canJoin = false,
    this.isHidden = false,
  });

  /// Optional join window: minutes before start time that joining is permitted.
  /// Null by default (disabled: patient can join any time while status is booked/confirmed).
  static const int? joinWindowMinutesBeforeStart = null;

  /// Whether joining the meeting is currently permitted for this status and start time.
  static bool canJoinMeeting(String? status, {DateTime? startTime, DateTime? now}) {
    final s = (status ?? '').toLowerCase().trim();
    final isJoinable = s == 'booked' || s == 'confirmed' || s == 'arrived' || s == 'checked-in';
    if (!isJoinable) return false;

    if (joinWindowMinutesBeforeStart != null && startTime != null) {
      final windowStart = startTime.subtract(Duration(minutes: joinWindowMinutesBeforeStart!));
      final currentTime = now ?? DateTime.now();
      if (currentTime.isBefore(windowStart)) return false;
    }
    return true;
  }

  /// [status] is the raw or normalized status from server/BookingViewModel.
  /// [isPast] is true once the appointment time has gone by: a past "booked"
  /// visit is not claimed as completed, because only the server can say it took place.
  factory AppointmentStatusStyle.of(
    String? status, {
    bool isPast = false,
    DateTime? startTime,
    DateTime? now,
  }) {
    final raw = (status ?? '').toLowerCase().trim();

    if (raw == 'entered-in-error') {
      return const AppointmentStatusStyle(
        label: 'Entered in error',
        description: 'Entered in error',
        tone: StatusTone.neutral,
        isHidden: true,
      );
    }

    switch (raw) {
      case 'fulfilled':
      case 'completed':
        return const AppointmentStatusStyle(
          label: 'Consultation completed',
          description: 'Consultation completed',
          tone: StatusTone.neutral,
        );
      case 'noshow':
      case 'no-show':
        return const AppointmentStatusStyle(
          label: 'Missed',
          description: 'This consultation was missed',
          tone: StatusTone.neutral,
        );
      case 'cancelled':
      case 'canceled':
        return const AppointmentStatusStyle(
          label: 'Cancelled',
          description: 'This consultation was cancelled',
          tone: StatusTone.danger,
        );
    }

    if (isPast) {
      return const AppointmentStatusStyle(
        label: 'Past',
        description: 'The appointment time has passed',
        tone: StatusTone.neutral,
      );
    }

    switch (raw) {
      case 'booked':
      case 'confirmed':
      case 'arrived':
      case 'checked-in':
        final joinable = canJoinMeeting(raw, startTime: startTime, now: now);
        return AppointmentStatusStyle(
          label: 'Confirmed',
          description: 'Confirmed by the doctor',
          tone: StatusTone.success,
          canJoin: joinable,
        );
      case 'rescheduled':
        return const AppointmentStatusStyle(
          label: 'Rescheduled',
          description: 'Moved to a new time',
          tone: StatusTone.accent,
        );
      case 'pending':
      case 'proposed':
      case 'waitlist':
      default:
        return const AppointmentStatusStyle(
          label: 'Waiting for the doctor to confirm',
          description: 'Waiting for the doctor to confirm',
          tone: StatusTone.warning,
        );
    }
  }
}
