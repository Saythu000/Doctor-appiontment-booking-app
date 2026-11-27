import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:phia_flutter/core/theme/app_theme.dart';
import 'package:phia_flutter/features/booking/data/booking_repository.dart';
import 'package:phia_flutter/features/booking/presentation/booking_viewmodel.dart';
import 'package:phia_flutter/features/consultation/presentation/consultation_call_screen.dart';
import 'package:phia_flutter/features/consultation/presentation/widgets/call_controls.dart';
import 'package:phia_flutter/features/consultation/presentation/widgets/call_header.dart';
import 'package:provider/provider.dart';

import '../booking/booking_viewmodel_failures_test.dart'
    show FakeHealthRepository, FakeProfileRepository;

class _TestBookingRepository extends BookingRepository {
  @override
  Future<Map<String, dynamic>?> getConsultationByAppointment(
      dynamic fhirAppointmentId) async {
    return {
      'status': 'WAITING',
      'room_id': 'room_123',
    };
  }
}

class _TestRoom extends Room {
  @override
  Future<void> connect(
    String url,
    String token, {
    ConnectOptions? connectOptions,
    RoomOptions? roomOptions,
    FastConnectOptions? fastConnectOptions,
  }) async {}

  @override
  Future<void> disconnect() async {}
}

Widget _wrap(Widget child) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider(
        create: (_) => BookingViewModel(
          bookingRepository: _TestBookingRepository(),
          healthRepository: FakeHealthRepository(),
          profileRepository: FakeProfileRepository(),
        ),
      ),
    ],
    child: MaterialApp(
      theme: AppTheme.light,
      home: child,
    ),
  );
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('CallHeader Widget Tests', () {
    testWidgets('renders doctor name, specialty, patient name and elapsed timer',
        (tester) async {
      var leaveTapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CallHeader(
              doctorName: 'Dr. Sarah Jenkins',
              specialty: 'Cardiologist',
              patientName: 'Jane Doe',
              elapsedSeconds: 125, // 02:05
              onLeavePressed: () => leaveTapped = true,
            ),
          ),
        ),
      );

      expect(find.text('Dr. Sarah Jenkins'), findsOneWidget);
      expect(find.text('Cardiologist • Patient: Jane Doe'), findsOneWidget);
      expect(find.text('02:05'), findsOneWidget);
      expect(find.text('LIVE'), findsOneWidget);

      await tester.tap(find.byType(IconButton));
      await tester.pump();
      expect(leaveTapped, isTrue);
    });

    testWidgets('shows RECONNECTING badge when isReconnecting is true',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CallHeader(
              doctorName: 'Dr. Sarah Jenkins',
              specialty: 'Cardiologist',
              patientName: 'Jane Doe',
              elapsedSeconds: 10,
              isReconnecting: true,
              onLeavePressed: () {},
            ),
          ),
        ),
      );

      expect(find.text('RECONNECTING'), findsOneWidget);
      expect(find.text('LIVE'), findsNothing);
    });
  });

  group('CallControls Widget Tests', () {
    testWidgets('renders all controls and triggers callbacks correctly',
        (tester) async {
      var micToggled = false;
      var cameraToggled = false;
      var speakerToggled = false;
      var transcriptToggled = false;
      var leaveTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CallControls(
              isMicMuted: false,
              isCameraOff: true,
              isSpeakerOn: true,
              onToggleMic: () => micToggled = true,
              onToggleCamera: () => cameraToggled = true,
              onToggleSpeaker: () => speakerToggled = true,
              onToggleTranscript: () => transcriptToggled = true,
              onLeave: () => leaveTapped = true,
            ),
          ),
        ),
      );

      // Verify labels
      expect(find.text('Mute'), findsOneWidget);
      expect(find.text('Start Video'), findsOneWidget);
      expect(find.text('Speaker'), findsOneWidget);
      expect(find.text('Transcript'), findsOneWidget);
      expect(find.text('Leave'), findsOneWidget);

      // Tap mic
      await tester.tap(find.text('Mute'));
      await tester.pump();
      expect(micToggled, isTrue);

      // Tap camera
      await tester.tap(find.text('Start Video'));
      await tester.pump();
      expect(cameraToggled, isTrue);

      // Tap speaker
      await tester.tap(find.text('Speaker'));
      await tester.pump();
      expect(speakerToggled, isTrue);

      // Tap transcript
      await tester.tap(find.text('Transcript'));
      await tester.pump();
      expect(transcriptToggled, isTrue);

      // Tap leave
      await tester.tap(find.text('Leave'));
      await tester.pump();
      expect(leaveTapped, isTrue);
    });

    testWidgets('shows Flip camera button when camera is on', (tester) async {
      var flipTapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CallControls(
              isMicMuted: false,
              isCameraOff: false, // Camera is ON
              isSpeakerOn: true,
              onToggleMic: () {},
              onToggleCamera: () {},
              onSwitchCamera: () => flipTapped = true,
              onToggleSpeaker: () {},
              onLeave: () {},
            ),
          ),
        ),
      );

      expect(find.text('Stop Video'), findsOneWidget);
      expect(find.text('Flip'), findsOneWidget);

      await tester.tap(find.text('Flip'));
      await tester.pump();
      expect(flipTapped, isTrue);
    });
  });

  group('ConsultationCallScreen Flow Tests', () {
    testWidgets('renders screen structure with doctor info and leave dialog',
        (tester) async {
      const args = ConsultationCallArgs(
        appointment: {'id': '70019', 'status': 'booked'},
        roomId: 'room_123',
        livekitUrl: 'wss://test.livekit.cloud',
        token: 'test_token',
        doctorName: 'Dr. Sarah Jenkins',
        specialty: 'Cardiologist',
        patientName: 'Jane Doe',
      );

      _TestRoom? testRoom;
      await tester.runAsync(() async {
        testRoom = _TestRoom();
      });

      await tester.pumpWidget(
        _wrap(
          ConsultationCallScreen(
            args: args,
            pollInterval: Duration.zero,
            customRoom: testRoom,
          ),
        ),
      );

      // Initial connecting state
      expect(find.text('Connecting to consultation room...'), findsOneWidget);
      expect(find.text('Dr. Sarah Jenkins'), findsAtLeast(1));

      // Leave icon in header
      final leaveIcon = find.byTooltip('Leave consultation');
      expect(leaveIcon, findsOneWidget);

      await tester.tap(leaveIcon);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Verify leave confirmation dialog (guide §5)
      expect(find.text('Leave consultation?'), findsOneWidget);
      expect(
        find.text(
          'Are you sure you want to leave the consultation? You can rejoin at any time while the appointment is confirmed.',
        ),
        findsOneWidget,
      );
      expect(find.text('Stay in Call'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Leave'), findsOneWidget);

      // Tap Stay in Call
      await tester.tap(find.text('Stay in Call'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Leave consultation?'), findsNothing);

      // Unmount widget and dispose testRoom cleanly
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await testRoom?.dispose();
      });
      await tester.pump();
    });
  });
}
