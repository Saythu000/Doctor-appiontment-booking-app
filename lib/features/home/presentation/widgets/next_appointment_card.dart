import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:phia_flutter/app/app_routes.dart';
import 'package:phia_flutter/core/theme/app_tokens.dart';
import 'package:phia_flutter/core/theme/theme_extensions.dart';
import 'package:phia_flutter/core/widgets/app_button.dart';
import 'package:phia_flutter/core/widgets/app_card.dart';
import 'package:phia_flutter/core/widgets/status_badge.dart';
import 'package:phia_flutter/features/booking/domain/appointment_status.dart';
import 'package:phia_flutter/features/booking/presentation/booking_viewmodel.dart';
import 'package:phia_flutter/features/home/presentation/widgets/doctor_avatar.dart';
import 'package:provider/provider.dart';

/// How long a visit stays on Home after it starts. The app has no end time
/// for appointments, so a 30-minute consultation is assumed.
const Duration kVisitWindow = Duration(minutes: 30);

/// The nearest visit that is still upcoming or happening now, or null.
Map<String, dynamic>? findNextAppointment(List<Map<String, dynamic>> appointments, {DateTime? now}) {
  final at = now ?? DateTime.now();
  Map<String, dynamic>? next;
  DateTime? nextStart;
  for (final appt in appointments) {
    final status = (appt['status']?.toString() ?? '').toLowerCase();
    if (const {'fulfilled', 'noshow', 'cancelled', 'canceled'}.contains(status)) continue;
    final start = DateTime.tryParse(appt['start_time']?.toString() ?? '')?.toLocal();
    if (start == null || !start.add(kVisitWindow).isAfter(at)) continue;
    if (nextStart == null || start.isBefore(nextStart)) {
      next = appt;
      nextStart = start;
    }
  }
  return next;
}

/// Null-safe view of one appointment row.
class _Visit {
  final String id;
  final String name;
  final String role;
  final String image;
  final DateTime? start;
  final String status;

  _Visit(Map<String, dynamic> a)
      : id = a['id']?.toString() ?? '',
        name = (a['practitioner_name']?.toString().trim().isNotEmpty ?? false)
            ? a['practitioner_name'].toString().trim()
            : 'Your doctor',
        role = a['practitioner_role']?.toString().trim() ?? '',
        image = a['practitioner_image']?.toString() ?? '',
        start = DateTime.tryParse(a['start_time']?.toString() ?? '')?.toLocal(),
        status = a['status']?.toString().toLowerCase() ?? 'pending';

  String get when => start == null ? 'Time not available' : DateFormat('EEE, d MMM · h:mm a').format(start!);
  String get type => 'Telemedicine visit';
  bool get isNow {
    final s = start;
    if (s == null) return false;
    final n = DateTime.now();
    return !n.isBefore(s) && n.isBefore(s.add(kVisitWindow));
  }
}

/// Home's hero card: the next visit, or a clear way to book one.
class NextAppointmentCard extends StatelessWidget {
  final Map<String, dynamic>? appointment;
  final VoidCallback onBook;

  const NextAppointmentCard({super.key, required this.appointment, required this.onBook});

  @override
  Widget build(BuildContext context) {
    final appt = appointment;
    if (appt == null) return _EmptyVisitCard(onBook: onBook);

    final colors = context.colors;
    final v = _Visit(appt);
    final style = AppointmentStatusStyle.of(v.status);

    return AppCard(
      onTap: () => showAppointmentDetails(context, appt),
      semanticLabel: 'Next visit with ${v.name}, ${v.when}, ${style.label}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  v.isNow ? 'Happening now' : 'Next visit',
                  style: context.text.labelLarge!.copyWith(color: colors.primary),
                ),
              ),
              StatusBadge(label: style.label, tone: style.tone),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              DoctorAvatar(name: v.name, imageUrl: v.image),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(v.name, style: context.text.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
                    if (v.role.isNotEmpty)
                      Text(
                        v.role,
                        style: context.text.bodySmall!.copyWith(color: colors.textSecondary),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          _InfoLine(icon: Icons.event_rounded, text: v.when),
          const SizedBox(height: AppSpacing.xs),
          _InfoLine(
            icon: Icons.videocam_outlined,
            text: v.type,
          ),
          const SizedBox(height: AppSpacing.lg),
          AppButton.secondary(
            label: 'View details',
            onPressed: () => showAppointmentDetails(context, appt),
          ),
        ],
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  final IconData icon;
  final String text;
  const _InfoLine({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Row(
      children: [
        Icon(icon, size: AppSizes.iconSm, color: colors.textSecondary),
        const SizedBox(width: AppSpacing.sm),
        Expanded(child: Text(text, style: context.text.bodyMedium!.copyWith(color: colors.textSecondary))),
      ],
    );
  }
}

class _EmptyVisitCard extends StatelessWidget {
  final VoidCallback onBook;
  const _EmptyVisitCard({required this.onBook});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: colors.primaryContainer, borderRadius: AppRadius.mdAll),
                child: Icon(Icons.event_available_rounded, color: colors.onPrimaryContainer),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(header: true, child: Text('No upcoming visits', style: context.text.titleMedium)),
                    Text(
                      'See a verified doctor via video consultation.',
                      style: context.text.bodySmall!.copyWith(color: colors.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          AppButton(label: 'Book a doctor', icon: Icons.search_rounded, onPressed: onBook),
        ],
      ),
    );
  }
}

/// Navigate to the full appointment detail screen.
Future<void> showAppointmentDetails(BuildContext context, Map<String, dynamic> appt) async {
  await context.push(AppRoutes.appointmentDetail, extra: appt);
  if (context.mounted) {
    context.read<BookingViewModel>().fetchAppointments();
  }
}

