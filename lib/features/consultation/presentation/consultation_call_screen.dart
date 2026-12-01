import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:phia_flutter/core/config/api_constants.dart';
import 'package:phia_flutter/core/theme/app_tokens.dart';
import 'package:phia_flutter/core/theme/theme_extensions.dart';
import 'package:phia_flutter/core/widgets/app_button.dart';
import 'package:phia_flutter/core/widgets/app_feedback.dart';
import 'package:phia_flutter/features/booking/presentation/booking_viewmodel.dart';
import 'package:phia_flutter/features/consultation/data/transcript_service.dart';
import 'package:phia_flutter/features/consultation/presentation/widgets/call_controls.dart';
import 'package:phia_flutter/features/consultation/presentation/widgets/call_header.dart';
import 'package:phia_flutter/features/consultation/presentation/widgets/transcript_panel.dart';
import 'package:phia_flutter/features/home/presentation/widgets/doctor_avatar.dart';
import 'package:phia_flutter/features/notifications/data/notification_service.dart';
import 'package:provider/provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Navigation arguments passed when opening the consultation call room.
class ConsultationCallArgs {
  final Map<String, dynamic> appointment;
  final String roomId;
  final String livekitUrl;
  final String token;
  final String doctorName;
  final String specialty;
  final String patientName;
  final String? agentUrl;

  const ConsultationCallArgs({
    required this.appointment,
    required this.roomId,
    required this.livekitUrl,
    required this.token,
    required this.doctorName,
    required this.specialty,
    required this.patientName,
    this.agentUrl,
  });
}

/// Active LiveKit video consultation call screen.
///
/// Implements:
/// - Guide §3-§5: LiveKit WebRTC room connection with mic ON, camera OFF.
/// - Guide §5.1: Live indicator, doctor name & specialty, patient name, elapsed timer,
///   doctor video tile / initials avatar, small self tile, dock controls.
/// - Guide §5: Android foreground service notification, wake-lock, back-button interception.
/// - Guide §5.2: Leaving -> disconnect, notification dismissal, return to detail screen.
/// - Guide §7: Doctor disconnect grace period (30s) and status polling every 15s for COMPLETED.
class ConsultationCallScreen extends StatefulWidget {
  final ConsultationCallArgs args;
  final Duration pollInterval;
  final Room? customRoom;
  final TranscriptService? customTranscriptService;

  const ConsultationCallScreen({
    super.key,
    required this.args,
    this.pollInterval = const Duration(seconds: 15),
    this.customRoom,
    this.customTranscriptService,
  });

  @override
  State<ConsultationCallScreen> createState() => _ConsultationCallScreenState();
}

class _ConsultationCallScreenState extends State<ConsultationCallScreen> {
  late final Room _room;
  EventsListener<RoomEvent>? _listener;

  bool _isConnecting = true;
  bool _isConnected = false;
  bool _isReconnecting = false;
  String? _connectionError;

  bool _isMicMuted = false;
  bool _isCameraOff = true;
  bool _isFrontCamera = true;
  bool _isSpeakerOn = true;
  bool _isTranscriptOpen = false;

  int _elapsedSeconds = 0;
  Timer? _elapsedTimer;
  Timer? _pollTimer;
  Timer? _doctorGraceTimer;
  bool _doctorLeftRecently = false;
  int _doctorGraceSecondsLeft = 30;

  bool _isLeaving = false;

  String get _appointmentId =>
      widget.args.appointment['id']?.toString() ??
      widget.args.appointment['fhir_appointment_id']?.toString() ??
      '';

  @override
  void initState() {
    super.initState();
    _room = widget.customRoom ??
        Room(
          roomOptions: const RoomOptions(
            adaptiveStream: true,
            dynacast: true,
            defaultAudioPublishOptions: AudioPublishOptions(
              name: 'microphone',
            ),
          ),
        );
    _setupRoomEvents();
    _connectToRoom();
  }

  void _setupRoomEvents() {
    _listener = _room.createListener();

    _listener!
      ..on<RoomConnectedEvent>((_) {
        if (!mounted) return;
        setState(() {
          _isConnecting = false;
          _isConnected = true;
          _isReconnecting = false;
          _connectionError = null;
        });
        _startElapsedTimer();
        _enableCallSupport();
      })
      ..on<RoomReconnectingEvent>((_) {
        if (!mounted) return;
        setState(() => _isReconnecting = true);
      })
      ..on<RoomReconnectedEvent>((_) {
        if (!mounted) return;
        setState(() => _isReconnecting = false);
      })
      ..on<RoomDisconnectedEvent>((event) {
        if (!mounted || _isLeaving) return;
        setState(() {
          _isConnected = false;
          _isReconnecting = false;
          _connectionError = 'Disconnected from consultation room.';
        });
      })
      ..on<ParticipantConnectedEvent>((event) {
        if (!mounted) return;
        _doctorGraceTimer?.cancel();
        setState(() {
          _doctorLeftRecently = false;
        });
      })
      ..on<ParticipantDisconnectedEvent>((event) {
        if (!mounted) return;
        // Remote participant (doctor) disconnected
        setState(() {
          _doctorLeftRecently = true;
          _doctorGraceSecondsLeft = 30;
        });
        _doctorGraceTimer?.cancel();
        _doctorGraceTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
          if (!mounted) {
            timer.cancel();
            return;
          }
          if (_doctorGraceSecondsLeft <= 1) {
            timer.cancel();
            setState(() {
              _doctorGraceSecondsLeft = 0;
            });
          } else {
            setState(() {
              _doctorGraceSecondsLeft--;
            });
          }
        });
      })
      ..on<TrackSubscribedEvent>((_) {
        if (mounted) setState(() {});
      })
      ..on<TrackUnsubscribedEvent>((_) {
        if (mounted) setState(() {});
      })
      ..on<TrackMutedEvent>((_) {
        if (mounted) setState(() {});
      })
      ..on<TrackUnmutedEvent>((_) {
        if (mounted) setState(() {});
      });
  }

  Future<void> _connectToRoom() async {
    setState(() {
      _isConnecting = true;
      _connectionError = null;
    });

    try {
      // Connect to LiveKit server with short-lived token (guide §4 & §5)
      await _room.connect(
        widget.args.livekitUrl,
        widget.args.token,
      );

      // Web app defaults: mic ON, camera OFF (guide §5)
      try {
        await _room.localParticipant?.setMicrophoneEnabled(true);
      } catch (e) {
        if (kDebugMode) print('[Consultation] Error enabling mic on start: $e');
      }

      try {
        await _room.localParticipant?.setCameraEnabled(false);
      } catch (e) {
        if (kDebugMode) print('[Consultation] Error setting camera initial state: $e');
      }

      // Audio session & speakerphone (guide §5)
      try {
        await AudioManager.instance.setSpeakerOutputPreferred(true);
      } catch (e) {
        if (kDebugMode) print('[Consultation] Error setting speaker output: $e');
      }

      if (mounted) {
        setState(() {
          _isConnecting = false;
          _isConnected = true;
        });
        _startElapsedTimer();
        _enableCallSupport();
        _startPollingForCompletion();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isConnecting = false;
        _isConnected = false;
        _connectionError = 'Unable to connect to the consultation. Please check your network connection.';
      });
    }
  }

  void _startElapsedTimer() {
    _elapsedTimer?.cancel();
    _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _elapsedSeconds++);
      }
    });
  }

  Future<void> _enableCallSupport() async {
    try {
      await WakelockPlus.enable();
    } catch (_) {}

    try {
      await NotificationService.instance.showConsultationInProgressNotification(
        doctorName: widget.args.doctorName,
      );
    } catch (_) {}
  }

  void _startPollingForCompletion() {
    if (widget.pollInterval <= Duration.zero) return;
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(widget.pollInterval, (_) async {
      final id = _appointmentId;
      if (id.isEmpty || !mounted || _isLeaving) return;

      try {
        final vm = context.read<BookingViewModel>();
        final consult = await vm.getConsultationByAppointment(id);
        if (!mounted || _isLeaving) return;

        final status = consult?['status']?.toString().toUpperCase();
        if (status == 'COMPLETED') {
          // Guide §7: Doctor finished call and report was saved
          await _leaveAndPop('The consultation has ended');
        }
      } catch (_) {
        // Polling error; keep room connected
      }
    });
  }

  Future<void> _toggleMic() async {
    final nextMuted = !_isMicMuted;
    try {
      await _room.localParticipant?.setMicrophoneEnabled(!nextMuted);
      if (mounted) setState(() => _isMicMuted = nextMuted);
    } catch (e) {
      if (mounted) {
        showAppMessage(context, 'Could not toggle microphone: $e', type: FeedbackType.error);
      }
    }
  }

  Future<void> _toggleCamera() async {
    if (_isCameraOff) {
      // Guide §5: Request camera permission when turning camera ON
      final status = await Permission.camera.request();
      if (!status.isGranted) {
        if (!mounted) return;
        showAppMessage(
          context,
          'Camera permission is needed to share your video with your doctor.',
        );
        return;
      }

      try {
        await _room.localParticipant?.setCameraEnabled(true);
        if (mounted) setState(() => _isCameraOff = false);
      } catch (e) {
        if (mounted) {
          showAppMessage(context, 'Could not start camera: $e', type: FeedbackType.error);
        }
      }
    } else {
      try {
        await _room.localParticipant?.setCameraEnabled(false);
        if (mounted) setState(() => _isCameraOff = true);
      } catch (e) {
        if (mounted) {
          showAppMessage(context, 'Could not turn off camera: $e', type: FeedbackType.error);
        }
      }
    }
  }

  Future<void> _switchCamera() async {
    final localTrack = _room.localParticipant?.videoTrackPublications.firstOrNull?.track;
    if (localTrack is LocalVideoTrack) {
      try {
        final targetPosition = _isFrontCamera ? CameraPosition.back : CameraPosition.front;
        await localTrack.setCameraPosition(targetPosition);
        if (mounted) setState(() => _isFrontCamera = !_isFrontCamera);
      } catch (e) {
        if (mounted) {
          showAppMessage(context, 'Could not switch camera: $e', type: FeedbackType.error);
        }
      }
    }
  }

  Future<void> _toggleSpeaker() async {
    final nextSpeaker = !_isSpeakerOn;
    try {
      await AudioManager.instance.setSpeakerOutputPreferred(nextSpeaker);
      if (mounted) setState(() => _isSpeakerOn = nextSpeaker);
    } catch (e) {
      if (mounted) {
        showAppMessage(context, 'Could not change audio route: $e', type: FeedbackType.error);
      }
    }
  }

  void _toggleTranscript() {
    setState(() {
      _isTranscriptOpen = !_isTranscriptOpen;
    });
  }

  Future<void> _confirmAndLeave() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Leave consultation?'),
        content: const Text(
          'Are you sure you want to leave the consultation? You can rejoin at any time while the appointment is confirmed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Stay in Call'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: context.colors.danger.foreground,
            ),
            child: const Text('Leave'),
          ),
        ],
      ),
    );

    if (leave == true && mounted) {
      await _leaveAndPop('You have left the consultation');
    }
  }

  Future<void> _leaveAndPop([String? userMessage]) async {
    if (_isLeaving) return;
    _isLeaving = true;

    // Clean up timers
    _elapsedTimer?.cancel();
    _pollTimer?.cancel();
    _doctorGraceTimer?.cancel();

    // Clean up foreground service notification & wakelock
    try {
      await NotificationService.instance.dismissConsultationInProgressNotification();
    } catch (_) {}
    try {
      await WakelockPlus.disable();
    } catch (_) {}

    // Disconnect room
    try {
      await _room.disconnect();
      await _room.dispose();
    } catch (_) {}

    if (!mounted) return;

    if (userMessage != null && userMessage.isNotEmpty) {
      showAppMessage(context, userMessage);
    }

    context.pop();
  }

  @override
  void dispose() {
    _elapsedTimer?.cancel();
    _pollTimer?.cancel();
    _doctorGraceTimer?.cancel();
    _listener?.dispose();
    if (!_isLeaving) {
      NotificationService.instance.dismissConsultationInProgressNotification();
      WakelockPlus.disable();
      _room.disconnect();
      _room.dispose();
    }
    super.dispose();
  }

  Widget _buildConnectingView() {
    final colors = context.colors;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 48,
            height: 48,
            child: CircularProgressIndicator(
              color: colors.primary,
              strokeWidth: 3,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'Connecting to consultation room...',
            style: context.text.titleMedium!.copyWith(
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            widget.args.doctorName,
            style: context.text.bodyMedium!.copyWith(
              color: colors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorView() {
    final colors = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline_rounded,
              color: colors.danger.foreground,
              size: 56,
            ),
            const SizedBox(height: 16),
            Text(
              _connectionError ?? "Can't connect to the consultation",
              textAlign: TextAlign.center,
              style: context.text.titleMedium!.copyWith(
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AppButton.secondary(
                  label: 'Leave',
                  expand: false,
                  onPressed: () => context.pop(),
                ),
                const SizedBox(width: 12),
                AppButton(
                  label: 'Retry Join',
                  expand: false,
                  onPressed: _connectToRoom,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  VideoTrack? _activeRemoteVideoTrack() {
    final remoteParticipant = _room.remoteParticipants.values.firstOrNull;
    if (remoteParticipant == null) return null;
    for (final pub in remoteParticipant.videoTrackPublications) {
      if (!pub.muted && pub.track != null) {
        return pub.track as VideoTrack?;
      }
    }
    return null;
  }

  Widget _buildDoctorView() {
    final colors = context.colors;
    final remoteParticipant = _room.remoteParticipants.values.firstOrNull;
    final remoteVideoTrack = _activeRemoteVideoTrack();

    if (remoteVideoTrack != null) {
      return VideoTrackRenderer(
        remoteVideoTrack,
        fit: VideoViewFit.cover,
      );
    }

    // Doctor avatar card / Waiting banner (guide §5.1, Light & Dark theme-aware)
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(maxWidth: 380),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.xl,
          ),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(AppRadius.xl),
            border: Border.all(color: colors.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DoctorAvatar(
                name: widget.args.doctorName,
                size: 88,
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                widget.args.doctorName,
                textAlign: TextAlign.center,
                style: context.text.titleLarge!.copyWith(
                  color: colors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                widget.args.specialty,
                textAlign: TextAlign.center,
                style: context.text.bodyMedium!.copyWith(
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              // Status announcement pill
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: _doctorLeftRecently
                      ? colors.warning.background
                      : colors.surfaceMuted,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  border: Border.all(
                    color: _doctorLeftRecently
                        ? colors.warning.foreground.withValues(alpha: 0.3)
                        : colors.border,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_doctorLeftRecently) ...[
                      Icon(
                        Icons.warning_amber_rounded,
                        color: colors.warning.foreground,
                        size: 16,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          _doctorGraceSecondsLeft > 0
                              ? 'Doctor left. Waiting for reconnect ($_doctorGraceSecondsLeft s)...'
                              : 'The doctor has left the call',
                          style: context.text.labelMedium!.copyWith(
                            color: colors.warning.foreground,
                          ),
                        ),
                      ),
                    ] else if (remoteParticipant == null) ...[
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colors.primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Waiting for the doctor to join...',
                        style: context.text.labelMedium!.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    ] else ...[
                      Icon(
                        Icons.videocam_off_rounded,
                        color: colors.textSecondary,
                        size: 16,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        "Doctor's camera is off",
                        style: context.text.labelMedium!.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSelfPreview() {
    final colors = context.colors;
    VideoTrack? localVideoTrack;
    final localParticipant = _room.localParticipant;
    if (localParticipant != null) {
      for (final pub in localParticipant.videoTrackPublications) {
        if (!pub.muted && pub.track != null) {
          localVideoTrack = pub.track as VideoTrack?;
          break;
        }
      }
    }

    if (_isCameraOff || localVideoTrack == null) {
      return const SizedBox.shrink();
    }

    return Positioned(
      right: 16,
      top: 136,
      width: 100,
      height: 140,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceMuted,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: colors.borderStrong, width: 1.5),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.2),
                blurRadius: 10,
              ),
            ],
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              VideoTrackRenderer(
                localVideoTrack,
                fit: VideoViewFit.cover,
              ),
              Positioned(
                bottom: 6,
                left: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text(
                    'You',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final effectiveAgentUrl =
        widget.args.agentUrl ?? ApiConstants.livekitAgentUrl;
    final hasRemoteVideo = _isConnected && _activeRemoteVideoTrack() != null;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _confirmAndLeave();
      },
      child: Scaffold(
        backgroundColor: hasRemoteVideo ? Colors.black : colors.background,
        body: Stack(
          fit: StackFit.expand,
          children: [
            // Video / Avatar canvas
            if (_isConnecting)
              _buildConnectingView()
            else if (_connectionError != null)
              _buildErrorView()
            else ...[
              Positioned.fill(child: _buildDoctorView()),
              _buildSelfPreview(),
            ],

            // Top Header Bar
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: CallHeader(
                doctorName: widget.args.doctorName,
                specialty: widget.args.specialty,
                patientName: widget.args.patientName,
                elapsedSeconds: _elapsedSeconds,
                isReconnecting: _isReconnecting,
                isVideoOverlay: hasRemoteVideo,
                onLeavePressed: _confirmAndLeave,
              ),
            ),

            // Live Transcript Panel (guide §6)
            if (_isConnected && _isTranscriptOpen && effectiveAgentUrl.isNotEmpty)
              Positioned(
                bottom: 104,
                left: 12,
                right: 12,
                child: TranscriptPanel(
                  roomId: widget.args.roomId,
                  agentUrl: effectiveAgentUrl,
                  customService: widget.customTranscriptService,
                  onClose: () => setState(() => _isTranscriptOpen = false),
                ),
              ),

            // Bottom Controls Dock
            if (_isConnected)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: CallControls(
                  isMicMuted: _isMicMuted,
                  isCameraOff: _isCameraOff,
                  isSpeakerOn: _isSpeakerOn,
                  isTranscriptOpen: _isTranscriptOpen,
                  isVideoOverlay: hasRemoteVideo,
                  onToggleMic: _toggleMic,
                  onToggleCamera: _toggleCamera,
                  onSwitchCamera: _switchCamera,
                  onToggleSpeaker: _toggleSpeaker,
                  onToggleTranscript:
                      effectiveAgentUrl.isNotEmpty ? _toggleTranscript : null,
                  onLeave: _confirmAndLeave,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
