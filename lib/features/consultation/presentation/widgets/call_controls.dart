import 'package:flutter/material.dart';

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
  final VoidCallback onToggleMic;
  final VoidCallback onToggleCamera;
  final VoidCallback? onSwitchCamera;
  final VoidCallback onToggleSpeaker;
  final VoidCallback? onToggleTranscript;
  final VoidCallback onLeave;

  static const Color _tealActive = Color(0xFF14B8A6);
  static const Color _redDanger = Color(0xFFE5484D);

  const CallControls({
    super.key,
    required this.isMicMuted,
    required this.isCameraOff,
    required this.isSpeakerOn,
    this.isTranscriptOpen = false,
    required this.onToggleMic,
    required this.onToggleCamera,
    this.onSwitchCamera,
    required this.onToggleSpeaker,
    this.onToggleTranscript,
    required this.onLeave,
  });

  Widget _buildCircleButton({
    required Widget icon,
    required String label,
    required VoidCallback? onTap,
    Color? backgroundColor,
    Color? foregroundColor,
    bool isActive = false,
  }) {
    final bg = backgroundColor ??
        (isActive
            ? _tealActive
            : Colors.white.withValues(alpha: 0.18));
    final fg = foregroundColor ?? (isActive ? Colors.white : Colors.white);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Material(
              color: bg,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: SizedBox(
                width: 50,
                height: 50,
                child: Center(
                  child: IconTheme(
                    data: IconThemeData(color: fg, size: 24),
                    child: icon,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.85),
                fontSize: 11,
                fontWeight: FontWeight.w500,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 28),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            Colors.black.withValues(alpha: 0.9),
            Colors.black.withValues(alpha: 0.6),
            Colors.transparent,
          ],
        ),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Mic Toggle
              _buildCircleButton(
                icon: Icon(isMicMuted ? Icons.mic_off_rounded : Icons.mic_rounded),
                label: isMicMuted ? 'Unmute' : 'Mute',
                onTap: onToggleMic,
                backgroundColor: isMicMuted ? _redDanger.withValues(alpha: 0.85) : null,
              ),
              const SizedBox(width: 14),

              // Camera Toggle
              _buildCircleButton(
                icon: Icon(isCameraOff ? Icons.videocam_off_rounded : Icons.videocam_rounded),
                label: isCameraOff ? 'Start Video' : 'Stop Video',
                onTap: onToggleCamera,
                backgroundColor: isCameraOff ? Colors.white.withValues(alpha: 0.18) : _tealActive,
              ),
              const SizedBox(width: 14),

              // Switch Camera (only visible if camera is on)
              if (!isCameraOff && onSwitchCamera != null) ...[
                _buildCircleButton(
                  icon: const Icon(Icons.flip_camera_ios_rounded),
                  label: 'Flip',
                  onTap: onSwitchCamera,
                ),
                const SizedBox(width: 14),
              ],

              // Speaker / Earpiece Toggle
              _buildCircleButton(
                icon: Icon(isSpeakerOn ? Icons.volume_up_rounded : Icons.phone_in_talk_rounded),
                label: isSpeakerOn ? 'Speaker' : 'Earpiece',
                onTap: onToggleSpeaker,
                isActive: isSpeakerOn,
              ),
              const SizedBox(width: 14),

              // Transcript toggle (if livekitAgentUrl is configured)
              if (onToggleTranscript != null) ...[
                _buildCircleButton(
                  icon: const Icon(Icons.subtitles_rounded),
                  label: 'Transcript',
                  onTap: onToggleTranscript,
                  isActive: isTranscriptOpen,
                ),
                const SizedBox(width: 14),
              ],

              // Red Leave button
              _buildCircleButton(
                icon: const Icon(Icons.call_end_rounded),
                label: 'Leave',
                onTap: onLeave,
                backgroundColor: _redDanger,
                foregroundColor: Colors.white,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
