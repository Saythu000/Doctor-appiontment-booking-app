import 'package:flutter/material.dart';
import 'package:phia_flutter/core/theme/app_tokens.dart';
import 'package:phia_flutter/core/theme/theme_extensions.dart';

/// Bottom action bar dock for the consultation call screen (guide §5.1).
///
/// Features:
/// - Mic mute/unmute
/// - Camera on/off
/// - Camera flip (front/rear)
/// - Loudspeaker/earpiece audio routing
/// - Live Transcript toggle (hidden if transcriber agent URL is unconfigured)
/// - Destructive red Leave call button
class CallControls extends StatelessWidget {
  final bool isMicMuted;
  final bool isCameraOff;
  final bool isSpeakerOn;
  final bool isTranscriptOpen;
  final bool isVideoOverlay;
  final VoidCallback onToggleMic;
  final VoidCallback onToggleCamera;
  final VoidCallback? onSwitchCamera;
  final VoidCallback onToggleSpeaker;
  final VoidCallback? onToggleTranscript;
  final VoidCallback onLeave;

  const CallControls({
    super.key,
    required this.isMicMuted,
    required this.isCameraOff,
    required this.isSpeakerOn,
    this.isTranscriptOpen = false,
    this.isVideoOverlay = false,
    required this.onToggleMic,
    required this.onToggleCamera,
    this.onSwitchCamera,
    required this.onToggleSpeaker,
    this.onToggleTranscript,
    required this.onLeave,
  });

  Widget _buildCircleButton(
    BuildContext context, {
    required Widget icon,
    required String label,
    required VoidCallback? onTap,
    Color? backgroundColor,
    Color? foregroundColor,
    bool isActive = false,
  }) {
    final colors = context.colors;

    final defaultBg =
        isVideoOverlay ? Colors.white.withValues(alpha: 0.18) : colors.surfaceMuted;
    final defaultFg = isVideoOverlay ? Colors.white : colors.textPrimary;
    final labelColor = isVideoOverlay
        ? Colors.white.withValues(alpha: 0.9)
        : (isActive ? colors.primary : colors.textSecondary);

    final bg = backgroundColor ?? (isActive ? colors.primary : defaultBg);
    final fg = foregroundColor ?? (isActive ? colors.onPrimary : defaultFg);

    return Expanded(
      child: Semantics(
        button: true,
        label: label,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Material(
                  color: bg,
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: Center(
                      child: IconTheme(
                        data: IconThemeData(color: fg, size: 22),
                        child: icon,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  label,
                  style: context.text.labelSmall!.copyWith(
                    color: labelColor,
                    fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Container(
      padding: const EdgeInsets.fromLTRB(AppSpacing.sm, AppSpacing.md, AppSpacing.sm, AppSpacing.md),
      decoration: isVideoOverlay
          ? BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.88),
                  Colors.black.withValues(alpha: 0.55),
                  Colors.transparent,
                ],
              ),
            )
          : BoxDecoration(
              color: colors.surface,
              border: Border(top: BorderSide(color: colors.border)),
            ),
      child: SafeArea(
        top: false,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            // Mic Toggle
            _buildCircleButton(
              context,
              icon: Icon(isMicMuted ? Icons.mic_off_rounded : Icons.mic_rounded),
              label: isMicMuted ? 'Unmute' : 'Mute',
              onTap: onToggleMic,
              backgroundColor: isMicMuted ? colors.danger.foreground : null,
              foregroundColor: isMicMuted ? Colors.white : null,
            ),

            // Camera Toggle
            _buildCircleButton(
              context,
              icon: Icon(isCameraOff ? Icons.videocam_off_rounded : Icons.videocam_rounded),
              label: isCameraOff ? 'Start Video' : 'Stop Video',
              onTap: onToggleCamera,
              isActive: !isCameraOff,
            ),

            // Switch Camera (only visible if camera is on)
            if (!isCameraOff && onSwitchCamera != null)
              _buildCircleButton(
                context,
                icon: const Icon(Icons.flip_camera_ios_rounded),
                label: 'Flip',
                onTap: onSwitchCamera,
              ),

            // Speaker / Earpiece Toggle
            _buildCircleButton(
              context,
              icon: Icon(isSpeakerOn ? Icons.volume_up_rounded : Icons.phone_in_talk_rounded),
              label: isSpeakerOn ? 'Speaker' : 'Earpiece',
              onTap: onToggleSpeaker,
              isActive: isSpeakerOn,
            ),

            // Transcript toggle (if livekitAgentUrl is configured)
            if (onToggleTranscript != null)
              _buildCircleButton(
                context,
                icon: const Icon(Icons.subtitles_rounded),
                label: 'Transcript',
                onTap: onToggleTranscript,
                isActive: isTranscriptOpen,
              ),

            // Red Leave button
            _buildCircleButton(
              context,
              icon: const Icon(Icons.call_end_rounded),
              label: 'Leave',
              onTap: onLeave,
              backgroundColor: colors.danger.foreground,
              foregroundColor: Colors.white,
            ),
          ],
        ),
      ),
    );
  }
}
