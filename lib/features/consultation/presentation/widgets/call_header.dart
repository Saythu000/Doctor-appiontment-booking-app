import 'package:flutter/material.dart';
import 'package:phia_flutter/core/theme/app_tokens.dart';
import 'package:phia_flutter/core/theme/theme_extensions.dart';

/// Top overlay bar for the video consultation screen (guide §5.1).
///
/// Displays:
/// - Back / leave chevron
/// - Live indicator pill (red dot + LIVE)
/// - Elapsed consultation timer (mm:ss)
/// - Doctor name and specialty
/// - Patient display name
class CallHeader extends StatelessWidget {
  final String doctorName;
  final String specialty;
  final String patientName;
  final int elapsedSeconds;
  final bool isReconnecting;
  final bool isVideoOverlay;
  final VoidCallback onLeavePressed;

  const CallHeader({
    super.key,
    required this.doctorName,
    required this.specialty,
    required this.patientName,
    required this.elapsedSeconds,
    this.isReconnecting = false,
    this.isVideoOverlay = false,
    required this.onLeavePressed,
  });

  String _formatElapsed(int totalSeconds) {
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    return '$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    final primaryTextColor = isVideoOverlay ? Colors.white : colors.textPrimary;
    final secondaryTextColor =
        isVideoOverlay ? Colors.white.withValues(alpha: 0.85) : colors.textSecondary;
    final pillBg =
        isVideoOverlay ? Colors.black.withValues(alpha: 0.5) : colors.surfaceMuted;
    final pillBorder =
        isVideoOverlay ? Colors.white.withValues(alpha: 0.2) : colors.border;
    final backBg =
        isVideoOverlay ? Colors.white.withValues(alpha: 0.16) : colors.surfaceMuted;

    final liveColor =
        isReconnecting ? colors.warning.foreground : colors.danger.foreground;

    return Container(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.md),
      decoration: isVideoOverlay
          ? BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.8),
                  Colors.black.withValues(alpha: 0.4),
                  Colors.transparent,
                ],
              ),
            )
          : BoxDecoration(
              color: colors.surface,
              border: Border(bottom: BorderSide(color: colors.border)),
            ),
      child: SafeArea(
        bottom: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                // Leave button
                IconButton(
                  onPressed: onLeavePressed,
                  icon: Icon(
                    Icons.arrow_back_ios_new_rounded,
                    color: primaryTextColor,
                    size: 18,
                  ),
                  tooltip: 'Leave consultation',
                  style: IconButton.styleFrom(
                    backgroundColor: backBg,
                    padding: const EdgeInsets.all(8),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                // Live indicator badge
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: liveColor,
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        isReconnecting ? 'RECONNECTING' : 'LIVE',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                // Elapsed call timer
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: pillBg,
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                    border: Border.all(color: pillBorder),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.timer_outlined, color: secondaryTextColor, size: 14),
                      const SizedBox(width: 5),
                      Text(
                        _formatElapsed(elapsedSeconds),
                        style: context.text.labelMedium!.copyWith(
                          color: primaryTextColor,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            // Doctor and patient info
            Text(
              doctorName,
              style: context.text.titleMedium!.copyWith(color: primaryTextColor),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            Text(
              '$specialty • Patient: $patientName',
              style: context.text.bodySmall!.copyWith(color: secondaryTextColor),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}
