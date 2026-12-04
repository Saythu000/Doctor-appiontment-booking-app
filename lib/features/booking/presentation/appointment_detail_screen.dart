import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:phia_flutter/app/app_routes.dart';
import 'package:phia_flutter/core/theme/app_colors.dart';
import 'package:phia_flutter/core/theme/app_tokens.dart';
import 'package:phia_flutter/core/theme/theme_extensions.dart';
import 'package:phia_flutter/core/widgets/app_button.dart';
import 'package:phia_flutter/core/widgets/app_card.dart';
import 'package:phia_flutter/core/widgets/app_feedback.dart';
import 'package:phia_flutter/core/widgets/status_badge.dart';
import 'package:phia_flutter/features/booking/domain/appointment_status.dart';
import 'package:phia_flutter/features/booking/presentation/booking_viewmodel.dart';
import 'package:phia_flutter/features/booking/presentation/widgets/appointment_card.dart';
import 'package:phia_flutter/features/booking/presentation/widgets/doctor_info.dart' hide DoctorAvatar;
import 'package:phia_flutter/features/consultation/presentation/consultation_call_screen.dart';
import 'package:phia_flutter/features/home/presentation/widgets/doctor_avatar.dart';
import 'package:provider/provider.dart';

/// Helper to parse display fields from raw FHIR / local appointment maps
/// per mobile-online-consultation-guide.md §5.1.
class AppointmentDisplayHelper {
  static String extractDoctorName(Map<String, dynamic> appt) {
    // 1. Check participant[] for Practitioner reference_display
    final participants = appt['participant'];
    if (participants is List) {
      for (final p in participants) {
        if (p is Map) {
          final type = (p['reference_type'] ?? p['type'])?.toString().toLowerCase();
          final display = (p['reference_display'] ?? p['display'] ?? p['name'])?.toString().trim();
          if ((type == 'practitioner' || type == 'doctor') && display != null && display.isNotEmpty) {
            return honestName(display);
          }
        }
      }
    }
    // 2. Direct practitioner_name / doctor_name
    final direct = (appt['practitioner_name'] ?? appt['practitioner_display'] ?? appt['doctor_name'])?.toString().trim();
    if (direct != null && direct.isNotEmpty && direct.toLowerCase() != 'doctor') {
      return honestName(direct);
    }
    return 'Your doctor';
  }

  /// Appointment types that say nothing about the doctor. The server stores
  /// the FHIR default "Routine appointment - default if not valued" when no
  /// type is given; that text must never reach the patient.
  static bool _isPlaceholderType(String type) {
    final t = type.toLowerCase();
    return t.contains('default if not valued') ||
        const {'routine', 'routine appointment', 'virtual consultation', 'telemedicine', 'consultation'}
            .contains(t);
  }

  static String extractSpecialty(Map<String, dynamic> appt) {
    // 1. specialty[0].coding_display
    final specialtyList = appt['specialty'];
    if (specialtyList is List && specialtyList.isNotEmpty) {
      final first = specialtyList.first;
      if (first is Map) {
        final display = (first['coding_display'] ?? first['display'])?.toString().trim();
        if (display != null && display.isNotEmpty) return display;
      }
    }
    // 2. appointment_type_display
    final typeDisplay = appt['appointment_type_display']?.toString().trim();
    if (typeDisplay != null && typeDisplay.isNotEmpty && !_isPlaceholderType(typeDisplay)) {
      return typeDisplay;
    }
    // 3. practitioner_role
    final role = appt['practitioner_role']?.toString().trim();
    if (role != null && role.isNotEmpty) return honestRole(role);

    // 4. Fallback per guide §5.1
    return 'Consultation';
  }

  static String extractPatientName(Map<String, dynamic> appt) {
    final participants = appt['participant'];
    if (participants is List) {
      for (final p in participants) {
        if (p is Map) {
          final type = (p['reference_type'] ?? p['type'])?.toString().toLowerCase();
          final display = (p['reference_display'] ?? p['display'] ?? p['name'])?.toString().trim();
          if (type == 'patient' && display != null && display.isNotEmpty) {
            return display;
          }
        }
      }
    }
    final direct = (appt['patient_name'] ?? appt['patient_display'])?.toString().trim();
    if (direct != null && direct.isNotEmpty) return direct;
    return 'Patient';
  }
}

/// Dedicated Appointment Detail Screen for Telemedicine consultations.
///
/// Implements:
/// - Guide §2 & §5.1: Doctor name, specialty, date/time in local time, Telemedicine badge.
/// - Guide §2: Status mapping (Confirmed, Waiting for doctor to confirm, Consultation completed, Cancelled, Missed).
/// - Prominent JOIN MEETING button when status is booked / confirmed.
/// - Polling: Re-fetches GET /appointments/{id} on mount, on resume, and every 30s.
/// - Cancel & Reschedule actions.
/// - Post-consultation SOAP notes (Guide §8).
class AppointmentDetailScreen extends StatefulWidget {
  final Map<String, dynamic> appointment;
  final Duration pollInterval;

  /// Feature flag to toggle SOAP notes section visibility (Guide §8, Part 5).
  static const bool showSoapNotes = true;

  /// Feature flag to restrict SOAP note visibility to only published notes reviewed by doctor (Guide §8, Part 5).
  static const bool onlyShowPublishedNotes = false;

  const AppointmentDetailScreen({
    super.key,
    required this.appointment,
    this.pollInterval = const Duration(seconds: 30),
  });

  @override
  State<AppointmentDetailScreen> createState() => _AppointmentDetailScreenState();
}

class _AppointmentDetailScreenState extends State<AppointmentDetailScreen>
    with WidgetsBindingObserver {
  late Map<String, dynamic> _appointment;
  Map<String, dynamic>? _consultationRecord;
  Timer? _pollTimer;
  bool _isFetching = false;
  bool _isCancelling = false;
  bool _isJoining = false;

  @override
  void initState() {
    super.initState();
    _appointment = Map<String, dynamic>.from(widget.appointment);
    WidgetsBinding.instance.addObserver(this);
    _fetchDetail();
    if (widget.pollInterval > Duration.zero) {
      _pollTimer = Timer.periodic(widget.pollInterval, (_) {
        _fetchDetail();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _fetchDetail();
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  String get _appointmentId => _appointment['id']?.toString() ?? '';

  Future<void> _fetchDetail() async {
    final id = _appointmentId;
    if (id.isEmpty || _isFetching) return;
    _isFetching = true;

    final vm = context.read<BookingViewModel>();
    try {
      final updated = await vm.getAppointmentDetail(id);
      if (updated != null && mounted) {
        setState(() {
          _appointment = Map<String, dynamic>.from(updated);
        });
      }
    } catch (_) {
      // Offline or network hiccup; keep current state
    }

    try {
      final consult = await vm.getConsultationByAppointment(id);
      if (mounted) {
        setState(() {
          _consultationRecord = consult;
        });
      }
    } catch (_) {
      // Consultation not provisioned or offline
    } finally {
      _isFetching = false;
    }
  }

  Future<void> _handleJoinMeeting() async {
    if (_isJoining) return;
    final id = _appointmentId;
    if (id.isEmpty) return;

    // Step 1: Request microphone permission first with clear explanation (guide §5)
    final micStatus = await Permission.microphone.request();
    if (micStatus.isPermanentlyDenied) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Microphone Permission Required'),
          content: const Text(
            'DrGodly needs microphone access for the audio consultation with your doctor. Please enable microphone permission in your device settings.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                openAppSettings();
              },
              child: const Text('Open Settings'),
            ),
          ],
        ),
      );
      return;
    }

    if (!micStatus.isGranted) {
      if (!mounted) return;
      showAppMessage(
        context,
        'Microphone permission is required to join the consultation.',
      );
      return;
    }

    if (!mounted) return;
    setState(() => _isJoining = true);
    final vm = context.read<BookingViewModel>();

    try {
      // Step 2: Look up room via GET /api/consultation/get-by-appointment (guide §3.2)
      var consult = _consultationRecord ?? await vm.getConsultationByAppointment(id);
      String? roomId = consult?['room_id']?.toString();

      if (roomId == null || roomId.isEmpty) {
        // Offer retry: calls POST /api/consultation/create once and looks it up again (guide §3.1 & §3.2)
        if (!mounted) return;
        final shouldRetry = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Consultation Room'),
            content: const Text(
              'No virtual consultation room was provisioned for this appointment.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Retry'),
              ),
            ],
          ),
        );

        if (shouldRetry != true || !mounted) {
          setState(() => _isJoining = false);
          return;
        }

        await vm.provisionConsultationRoom(id);
        consult = await vm.getConsultationByAppointment(id);
        roomId = consult?['room_id']?.toString();
      }

      if (roomId == null || roomId.isEmpty) {
        if (!mounted) return;
        setState(() => _isJoining = false);
        showAppMessage(
          context,
          'No virtual consultation room was provisioned for this appointment. Please contact support.',
          type: FeedbackType.error,
        );
        return;
      }

      // Step 3: POST /api/livekit-token {roomId, name} (guide §4.1)
      final patientName = AppointmentDisplayHelper.extractPatientName(_appointment);
      final tokenData = await vm.getLiveKitToken(
        roomId: roomId,
        name: patientName,
      );
      final token = tokenData?['token']?.toString();
      if (token == null || token.isEmpty) {
        if (!mounted) return;
        setState(() => _isJoining = false);
        showAppMessage(
          context,
          "Can't connect to the consultation. LiveKit token request failed.",
          type: FeedbackType.error,
        );
        return;
      }

      // Step 4: GET /api/runtime-config -> livekitUrl (guide §4.2)
      final livekitUrl = await vm.getLiveKitServerUrl();
      if (livekitUrl == null || livekitUrl.isEmpty) {
        if (!mounted) return;
        setState(() => _isJoining = false);
        showAppMessage(
          context,
          "Can't connect to the consultation. LiveKit server URL is unavailable.",
          type: FeedbackType.error,
        );
        return;
      }

      if (!mounted) return;
      setState(() => _isJoining = false);

      // Step 5: Connect and open consultation call screen
      final docName = AppointmentDisplayHelper.extractDoctorName(_appointment);
      final specialty = _specialtyFor(vm);

      await context.push(
        AppRoutes.consultationCall,
        extra: ConsultationCallArgs(
          appointment: _appointment,
          roomId: roomId,
          livekitUrl: livekitUrl,
          token: token,
          doctorName: docName,
          specialty: specialty,
          patientName: patientName,
        ),
      );

      // Re-fetch detail after returning from call
      if (mounted) {
        _fetchDetail();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isJoining = false);
        showAppMessage(
          context,
          "Can't connect to the consultation: $e",
          type: FeedbackType.error,
        );
      }
    }
  }

  Future<void> _cancelAppointment() async {
    final id = _appointmentId;
    if (id.isEmpty || _isCancelling) return;

    final docName = AppointmentDisplayHelper.extractDoctorName(_appointment);
    final (date, time) = formatAppointmentTime(_startIso);
    final ok = await confirmAction(
      context,
      title: 'Cancel this visit?',
      message: 'Your visit with $docName on $date${time.isEmpty ? '' : ' at $time'} will be cancelled.',
      confirmLabel: 'Cancel visit',
      cancelLabel: 'Keep visit',
      destructive: true,
    );
    if (!ok || !mounted) return;

    setState(() => _isCancelling = true);
    final vm = context.read<BookingViewModel>();
    var success = true;
    try {
      await vm.cancelAppointment(id);
    } catch (_) {
      success = false;
    }
    if (!mounted) return;
    setState(() => _isCancelling = false);

    showAppMessage(
      context,
      success ? 'Your visit was cancelled.' : "Couldn't cancel your visit. Check your connection and try again.",
      type: success ? FeedbackType.success : FeedbackType.error,
    );

    if (success && mounted) {
      context.pop();
    }
  }

  Future<void> _rescheduleAppointment() async {
    final vm = context.read<BookingViewModel>();
    final specialist = await vm.resolveSpecialistForAppointment(_appointment);
    if (!mounted) return;

    final docName = AppointmentDisplayHelper.extractDoctorName(_appointment);
    if (specialist == null) {
      showAppMessage(
        context,
        "$docName isn't in the current doctor list, so this visit can't be moved in the app. "
        'Cancel it and book a new time instead.',
      );
      return;
    }

    await context.push(AppRoutes.bookingTime, extra: {
      'specialist': specialist,
      'name': docName,
      'role': _specialtyFor(vm),
      'imageUrl': _doctorImageFor(vm),
      'reschedule_appointment_id': _appointment['id'],
    });

    if (mounted) {
      _fetchDetail();
      vm.fetchAppointments();
    }
  }

  /// Start time from either shape: `start` (server record, newest after a
  /// refresh or reschedule) or `start_time` (saved row).
  String? get _startIso =>
      (_appointment['start'] ?? _appointment['start_time'])?.toString();

  /// The doctor's specialty, from the appointment or else from the doctor
  /// list (the server record often carries only a placeholder type).
  String _specialtyFor(BookingViewModel vm) {
    final fromAppt = AppointmentDisplayHelper.extractSpecialty(_appointment);
    if (fromAppt != 'Consultation') return fromAppt;
    final doctor = vm.findSpecialistForAppointment(_appointment);
    final fromList = doctor == null ? '' : doctorSpecialty(doctor);
    return fromList.isNotEmpty ? fromList : fromAppt;
  }

  String _doctorImageFor(BookingViewModel vm) {
    final saved = _appointment['practitioner_image']?.toString() ?? '';
    if (saved.isNotEmpty) return saved;
    return vm.findSpecialistForAppointment(_appointment)?.practitionerDetail?.photoUrl ?? '';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final bookingVm = context.watch<BookingViewModel>();
    final rawStatus = _appointment['status']?.toString();
    final start = DateTime.tryParse(_startIso ?? '')?.toLocal();

    final statusStyle = AppointmentStatusStyle.of(
      rawStatus,
      startTime: start,
    );

    // entered-in-error appointments must be hidden
    if (statusStyle.isHidden) {
      return Scaffold(
        appBar: AppBar(title: const Text('Appointment')),
        body: const Center(
          child: Text('This appointment is no longer available.'),
        ),
      );
    }

    final doctorName = AppointmentDisplayHelper.extractDoctorName(_appointment);
    final specialty = _specialtyFor(bookingVm);
    final doctorImage = _doctorImageFor(bookingVm);

    final dateFormatted = start == null
        ? 'Date not available'
        : DateFormat('EEEE, d MMMM yyyy').format(start);
    final timeFormatted = start == null
        ? ''
        : DateFormat('h:mm a').format(start);

    final isUpcoming = start == null || start.isAfter(DateTime.now().subtract(const Duration(minutes: 30)));
    final canModify = isUpcoming &&
        statusStyle.tone != StatusTone.danger &&
        statusStyle.label != 'Consultation completed' &&
        statusStyle.label != 'Missed';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Appointment details'),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _fetchDetail,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Doctor Card & Telemedicine Info
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          DoctorAvatar(name: doctorName, imageUrl: doctorImage, size: 60),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  doctorName,
                                  style: context.text.titleLarge,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: AppSpacing.xxs),
                                Text(
                                  specialty,
                                  style: context.text.bodyMedium!.copyWith(color: colors.textSecondary),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      Divider(color: colors.border, height: 1),
                      const SizedBox(height: AppSpacing.lg),
                      // Badges Row
                      Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          // Status Badge
                          StatusBadge(label: statusStyle.label, tone: statusStyle.tone),
                          // Telemedicine Badge
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
                            decoration: BoxDecoration(
                              color: colors.primaryContainer,
                              borderRadius: AppRadius.smAll,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.videocam_rounded, size: 14, color: colors.onPrimaryContainer),
                                const SizedBox(width: AppSpacing.xs),
                                Text(
                                  'Telemedicine',
                                  style: context.text.labelSmall!.copyWith(
                                    color: colors.onPrimaryContainer,
                                    letterSpacing: 0.4,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        statusStyle.description,
                        style: context.text.bodyMedium!.copyWith(color: colors.textSecondary),
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      // Time Info
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.calendar_today_rounded, size: AppSizes.iconSm, color: colors.primary),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(dateFormatted, style: context.text.bodyLarge),
                                if (timeFormatted.isNotEmpty) ...[
                                  const SizedBox(height: AppSpacing.xxs),
                                  Text(
                                    timeFormatted,
                                    style: context.text.titleMedium!.copyWith(color: colors.primary),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: AppSpacing.lg),

                // Join Meeting Action Button (Guide §2)
                if (statusStyle.canJoin) ...[
                  AppButton(
                    label: 'JOIN MEETING',
                    icon: Icons.videocam_rounded,
                    isLoading: _isJoining,
                    onPressed: _isJoining ? null : _handleJoinMeeting,
                  ),
                  const SizedBox(height: AppSpacing.lg),
                ] else if (statusStyle.label == 'Waiting for the doctor to confirm') ...[
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: colors.tone(StatusTone.warning).background,
                      borderRadius: AppRadius.mdAll,
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.hourglass_top_rounded, color: colors.tone(StatusTone.warning).foreground),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Text(
                            'Waiting for the doctor to confirm this consultation. The join button will appear once confirmed.',
                            style: context.text.bodySmall!.copyWith(
                              color: colors.tone(StatusTone.warning).foreground,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                ],

                // Post-consultation SOAP Note Section (Guide §8, Part 5)
                if (AppointmentDetailScreen.showSoapNotes) ...[
                  _SoapNoteSection(consultation: _consultationRecord),
                  const SizedBox(height: AppSpacing.lg),
                ],

                // Reschedule and Cancel buttons (if visit can still be modified)
                if (canModify) ...[
                  AppButton.secondary(
                    label: 'Reschedule visit',
                    icon: Icons.edit_calendar_rounded,
                    onPressed: _rescheduleAppointment,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  AppButton.text(
                    label: 'Cancel visit',
                    expand: true,
                    isLoading: _isCancelling,
                    onPressed: _cancelAppointment,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// SOAP Note presentation section per Guide §8.
class _SoapNoteSection extends StatelessWidget {
  final Map<String, dynamic>? consultation;

  const _SoapNoteSection({required this.consultation});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final c = consultation;

    if (c == null) {
      return AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.assignment_outlined, size: AppSizes.iconSm, color: colors.textSecondary),
                const SizedBox(width: AppSpacing.xs),
                Text("Doctor's Note (SOAP)", style: context.text.titleMedium),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              "Your doctor's note will appear here after the consultation.",
              style: context.text.bodyMedium!.copyWith(color: colors.textSecondary),
            ),
          ],
        ),
      );
    }

    final publishedAtStr = c['published_at']?.toString();
    final publishedAt = DateTime.tryParse(publishedAtStr ?? '')?.toLocal();
    final isPublished = publishedAt != null;

    final fullReport = c['full_report'] as Map<String, dynamic>?;
    final soapReport = fullReport?['soap_report'] as Map<String, dynamic>?;
    final soap = soapReport?['soap'] as Map<String, dynamic>? ?? c['soap_note'] as Map<String, dynamic>?;

    final subjective = _cleanText(soap?['subjective']);
    final objective = _cleanText(soap?['objective']);
    final assessment = _cleanText(soap?['assessment']);
    final plan = _cleanText(soap?['plan']);
    final summary = _cleanText(soap?['summary']);

    final hasContent = subjective.isNotEmpty ||
        objective.isNotEmpty ||
        assessment.isNotEmpty ||
        plan.isNotEmpty ||
        summary.isNotEmpty;

    final shouldShowContent = hasContent &&
        (!AppointmentDetailScreen.onlyShowPublishedNotes || isPublished);

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.assignment_outlined, size: AppSizes.iconSm, color: colors.primary),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text("Doctor's Note (SOAP)", style: context.text.titleMedium),
              ),
              StatusBadge(
                label: isPublished ? 'Reviewed by your doctor' : 'Pending doctor review',
                tone: isPublished ? StatusTone.success : StatusTone.warning,
              ),
            ],
          ),
          if (publishedAt != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Reviewed on ${DateFormat('d MMM yyyy, h:mm a').format(publishedAt)}',
              style: context.text.labelSmall!.copyWith(color: colors.textSecondary),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          if (!shouldShowContent)
            Text(
              "Your doctor's note will appear here after the consultation.",
              style: context.text.bodyMedium!.copyWith(color: colors.textSecondary),
            )
          else ...[
            if (summary.isNotEmpty) _SoapField(label: 'Summary', text: summary),
            if (subjective.isNotEmpty) _SoapField(label: 'Subjective', text: subjective),
            if (objective.isNotEmpty) _SoapField(label: 'Objective', text: objective),
            if (assessment.isNotEmpty) _SoapField(label: 'Assessment', text: assessment),
            if (plan.isNotEmpty) _SoapField(label: 'Plan', text: plan),
          ],
        ],
      ),
    );
  }

  String _cleanText(dynamic value) {
    if (value == null) return '';
    if (value is String) return value.trim();
    if (value is List) {
      final items = value
          .map(_cleanText)
          .where((s) => s.isNotEmpty)
          .toList();
      if (items.isEmpty) return '';
      return items.map((s) => '• $s').join('\n');
    }
    if (value is Map) {
      final lines = <String>[];
      for (final entry in value.entries) {
        final rawKey = entry.key.toString().trim();
        final formattedVal = _cleanText(entry.value);
        if (formattedVal.isEmpty) continue;
        final label = rawKey
            .replaceAll('_', ' ')
            .split(' ')
            .where((w) => w.isNotEmpty)
            .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
            .join(' ');
        if (formattedVal.contains('\n')) {
          lines.add('$label:\n$formattedVal');
        } else {
          lines.add('$label: $formattedVal');
        }
      }
      return lines.join('\n\n');
    }
    return value.toString().trim();
  }
}

class _SoapField extends StatelessWidget {
  final String label;
  final String text;

  const _SoapField({required this.label, required this.text});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: context.text.labelMedium!.copyWith(color: colors.primary)),
          const SizedBox(height: AppSpacing.xxs),
          Text(text, style: context.text.bodyMedium),
        ],
      ),
    );
  }
}
