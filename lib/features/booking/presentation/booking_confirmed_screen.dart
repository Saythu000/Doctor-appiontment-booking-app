import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:phia_flutter/app/app_routes.dart';
import 'package:phia_flutter/core/theme/app_tokens.dart';
import 'package:phia_flutter/core/theme/theme_extensions.dart';
import 'package:phia_flutter/core/widgets/app_button.dart';
import 'package:phia_flutter/core/widgets/app_card.dart';
import 'package:phia_flutter/core/widgets/app_feedback.dart';
import 'package:phia_flutter/core/widgets/motion.dart';
import 'package:phia_flutter/features/booking/presentation/booking_viewmodel.dart';
import 'package:phia_flutter/features/booking/presentation/widgets/doctor_info.dart';
import 'package:phia_flutter/features/booking/presentation/widgets/success_check.dart';
import 'package:provider/provider.dart';

/// Shown only after the server confirmed the booking.
///
/// Implements:
/// - Telemedicine only visit type (Part 1).
/// - Consultation room creation failure alert banner with Retry (guide §3.1, Part 6).
class BookingConfirmedScreen extends StatefulWidget {
  const BookingConfirmedScreen({super.key});

  @override
  State<BookingConfirmedScreen> createState() => _BookingConfirmedScreenState();
}

class _BookingConfirmedScreenState extends State<BookingConfirmedScreen> {
  bool? _roomProvisioned;
  bool _isRetryingRoom = false;

  Future<void> _retryProvisionRoom(int appointmentId) async {
    if (_isRetryingRoom || appointmentId <= 0) return;
    setState(() => _isRetryingRoom = true);

    try {
      final vm = context.read<BookingViewModel>();
      final ok = await vm.provisionConsultationRoom(appointmentId);
      if (!mounted) return;

      if (ok) {
        setState(() {
          _roomProvisioned = true;
          _isRetryingRoom = false;
        });
        showAppMessage(
          context,
          'Consultation room created successfully!',
          type: FeedbackType.success,
        );
      } else {
        setState(() => _isRetryingRoom = false);
        showAppMessage(
          context,
          'Could not create consultation room. Please contact support.',
          type: FeedbackType.error,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isRetryingRoom = false);
        showAppMessage(
          context,
          'Could not create consultation room: $e',
          type: FeedbackType.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final extra = GoRouterState.of(context).extra;
    final args = extra is Map<String, dynamic> ? extra : const <String, dynamic>{};
    final name = honestName(args['practitionerName'] as String?);
    final role = honestRole(args['practitionerRole'] as String?);
    final date = (args['date'] as String?)?.trim() ?? '';
    final time = (args['time'] as String?)?.trim() ?? '';
    final intakeShared = args['intakeShared'] == true;

    final rawAptId = args['appointmentId'];
    final appointmentId = rawAptId is int
        ? rawAptId
        : int.tryParse(rawAptId?.toString() ?? '') ?? 0;

    _roomProvisioned ??= args['roomProvisioned'] != false;

    // This screen replaces the whole stack, so Android back would close the
    // app. Send the user home instead.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.go(AppRoutes.home);
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.xxl,
                    AppSpacing.lg,
                    AppSpacing.lg,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Center(child: SuccessCheck()),
                      const SizedBox(height: AppSpacing.xl),
                      FadeSlideIn(
                        delay: const Duration(milliseconds: 250),
                        child: Column(
                          children: [
                            Semantics(
                              header: true,
                              liveRegion: true,
                              child: Text(
                                'Your visit is booked',
                                textAlign: TextAlign.center,
                                style: context.text.headlineSmall,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            Text(
                              'You can see, move or cancel it in My appointments.',
                              textAlign: TextAlign.center,
                              style: context.text.bodyMedium!.copyWith(
                                color: context.colors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Room creation failure warning (guide §3.1, Part 6)
                      if (_roomProvisioned == false) ...[
                        const SizedBox(height: AppSpacing.lg),
                        FadeSlideIn(
                          delay: const Duration(milliseconds: 300),
                          child: Container(
                            padding: const EdgeInsets.all(AppSpacing.md),
                            decoration: BoxDecoration(
                              color: context.colors.danger.background,
                              borderRadius: BorderRadius.circular(AppRadius.lg),
                              border: Border.all(
                                color: context.colors.danger.foreground.withValues(alpha: 0.25),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      Icons.warning_amber_rounded,
                                      color: context.colors.danger.foreground,
                                      size: AppSizes.iconSm,
                                    ),
                                    const SizedBox(width: AppSpacing.xs),
                                    Expanded(
                                      child: Text(
                                        'Appointment booked but consultation room creation failed. Contact support.',
                                        style: context.text.bodyMedium!.copyWith(
                                          color: context.colors.danger.foreground,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: AppSpacing.sm),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: AppButton.secondary(
                                    label: 'Retry',
                                    icon: Icons.refresh_rounded,
                                    isLoading: _isRetryingRoom,
                                    expand: false,
                                    onPressed: appointmentId > 0
                                        ? () => _retryProvisionRoom(appointmentId)
                                        : null,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],

                      const SizedBox(height: AppSpacing.xl),
                      FadeSlideIn(
                        delay: const Duration(milliseconds: 350),
                        child: AppCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              DoctorHeader(name: name, role: role, avatarSize: 48),
                              const Divider(height: AppSpacing.xl),
                              SummaryRow(
                                icon: Icons.calendar_today_rounded,
                                label: 'Date',
                                value: date.isEmpty ? '--' : date,
                              ),
                              SummaryRow(
                                icon: Icons.schedule_rounded,
                                label: 'Time',
                                value: time.isEmpty ? '--' : time,
                              ),
                              const SummaryRow(
                                icon: Icons.videocam_rounded,
                                label: 'Visit type',
                                value: 'Telemedicine',
                              ),
                              if (intakeShared)
                                const SummaryRow(
                                  icon: Icons.assignment_turned_in_rounded,
                                  label: 'Symptom summary',
                                  value: 'Shared with your doctor',
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppButton(
                      label: 'View my appointments',
                      icon: Icons.event_note_rounded,
                      onPressed: () {
                        context.go(AppRoutes.home);
                        context.push(AppRoutes.appointments);
                      },
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    AppButton.secondary(
                      label: 'Go to Home',
                      onPressed: () => context.go(AppRoutes.home),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
