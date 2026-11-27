import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:phia_flutter/core/theme/app_theme.dart';
import 'package:phia_flutter/features/booking/data/booking_repository.dart';
import 'package:phia_flutter/features/booking/presentation/booking_viewmodel.dart';
import 'package:phia_flutter/features/consultation/data/transcript_service.dart';
import 'package:phia_flutter/features/consultation/presentation/widgets/transcript_panel.dart';
import 'package:provider/provider.dart';

import '../booking/booking_viewmodel_failures_test.dart'
    show FakeHealthRepository, FakeProfileRepository;

class _FakeBookingRepository extends BookingRepository {
  var startTranscriberCalls = 0;
  var shouldSucceed = true;

  @override
  Future<List<Map<String, dynamic>>> getUserAppointments({
    required String userId,
    required String orgId,
  }) async {
    return [];
  }

  @override
  Future<bool> startTranscriber(String roomId) async {
    startTranscriberCalls++;
    return shouldSucceed;
  }
}

class _FakeTranscriptService extends TranscriptService {
  final _testController = StreamController<TranscriptLine>.broadcast();
  var connectCalls = 0;
  var disconnectCalls = 0;
  String? connectedRoomId;
  String? connectedAgentUrl;

  @override
  Stream<TranscriptLine> get stream => _testController.stream;

  @override
  Future<void> connect({
    required String agentUrl,
    required String roomId,
    dynamic customClient,
  }) async {
    connectCalls++;
    connectedAgentUrl = agentUrl;
    connectedRoomId = roomId;
  }

  @override
  Future<void> disconnect() async {
    disconnectCalls++;
  }

  void emitLine(TranscriptLine line) {
    _testController.add(line);
  }

  void emitError(dynamic error) {
    _testController.addError(error);
  }

  @override
  Future<void> dispose() async {
    await _testController.close();
  }
}

Widget _wrapWithVm({
  required Widget child,
  required BookingRepository repo,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider(
        create: (_) => BookingViewModel(
          bookingRepository: repo,
          healthRepository: FakeHealthRepository(),
          profileRepository: FakeProfileRepository(),
        ),
      ),
    ],
    child: MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('TranscriptLine Model Tests (guide §6.2)', () {
    test('parses full JSON and formats displayText and time', () {
      final line = TranscriptLine.fromJson({
        'text': 'Good morning, how are you feeling today?',
        'participantName': 'Dr. Sarah Jenkins',
        'timestamp': '2026-01-15T09:30:00.000Z',
      });

      expect(line.text, 'Good morning, how are you feeling today?');
      expect(line.participantName, 'Dr. Sarah Jenkins');
      expect(line.formattedTime.length, 5); // HH:mm
      expect(line.displayText, contains('Dr. Sarah Jenkins — Good morning, how are you feeling today?'));
      expect(line.displayText, startsWith('['));
    });

    test('falls back to Unknown when participantName is absent or empty', () {
      final lineNoName = TranscriptLine.fromJson({
        'text': 'Hello doctor',
        'timestamp': '2026-01-15T09:30:00.000Z',
      });
      expect(lineNoName.participantName, 'Unknown');
      expect(lineNoName.displayText, contains('Unknown — Hello doctor'));

      final lineEmptyName = TranscriptLine.fromJson({
        'text': 'Hello doctor',
        'participantName': '   ',
        'timestamp': '2026-01-15T09:30:00.000Z',
      });
      expect(lineEmptyName.participantName, 'Unknown');
    });

    test('handles invalid timestamp gracefully using local time fallback', () {
      final line = TranscriptLine.fromJson({
        'text': 'Test text',
        'participantName': 'Tester',
        'timestamp': 'not-a-date',
      });

      expect(line.formattedTime.length, 5);
      expect(line.text, 'Test text');
    });
  });

  group('TranscriptService.parseDataLine Tests (guide §6.2)', () {
    test('returns null for lines not starting with data:', () {
      expect(TranscriptService.parseDataLine(': keepalive'), isNull);
      expect(TranscriptService.parseDataLine('event: message'), isNull);
      expect(TranscriptService.parseDataLine('id: 123'), isNull);
      expect(TranscriptService.parseDataLine(''), isNull);
    });

    test('returns null for data lines without text or with empty text', () {
      expect(TranscriptService.parseDataLine('data: {}'), isNull);
      expect(TranscriptService.parseDataLine('data: {"text": ""}'), isNull);
      expect(TranscriptService.parseDataLine('data: {"text": "   "}'), isNull);
      expect(TranscriptService.parseDataLine('data: '), isNull);
    });

    test('parses valid SSE data: lines correctly', () {
      const sseLine =
          'data: {"text": "Can you tell me about the symptoms?", "participantName": "Dr. Sarah", "timestamp": "2026-01-15T09:30:00.000Z"}';
      final parsed = TranscriptService.parseDataLine(sseLine);
      expect(parsed, isNotNull);
      expect(parsed!.text, 'Can you tell me about the symptoms?');
      expect(parsed.participantName, 'Dr. Sarah');
    });

    test('handles malformed JSON without throwing', () {
      expect(TranscriptService.parseDataLine('data: {not valid json}'), isNull);
    });
  });

  group('TranscriptPanel Widget Tests (guide §6)', () {
    testWidgets('triggers startTranscriber and connects to stream on mount',
        (tester) async {
      final fakeRepo = _FakeBookingRepository();
      final fakeService = _FakeTranscriptService();
      var closeTapped = false;

      await tester.pumpWidget(
        _wrapWithVm(
          repo: fakeRepo,
          child: TranscriptPanel(
            roomId: 'room_123',
            agentUrl: 'https://agents.drgodly.com',
            customService: fakeService,
            onClose: () => closeTapped = true,
          ),
        ),
      );

      // Verify start-transcriber was called
      expect(fakeRepo.startTranscriberCalls, 1);
      expect(fakeService.connectCalls, 1);
      expect(fakeService.connectedRoomId, 'room_123');
      expect(fakeService.connectedAgentUrl, 'https://agents.drgodly.com');

      // Header shows "Live Transcript"
      expect(find.text('Live Transcript'), findsOneWidget);

      // Close button
      await tester.tap(find.byTooltip('Close transcript'));
      await tester.pump();
      expect(closeTapped, isTrue);

      await fakeService.dispose();
    });

    testWidgets('shows "Waiting for speech…" while stream is empty',
        (tester) async {
      final fakeRepo = _FakeBookingRepository();
      final fakeService = _FakeTranscriptService();

      await tester.pumpWidget(
        _wrapWithVm(
          repo: fakeRepo,
          child: TranscriptPanel(
            roomId: 'room_123',
            agentUrl: 'https://agents.drgodly.com',
            customService: fakeService,
            onClose: () {},
          ),
        ),
      );

      await tester.pump();

      // Guide §6.2 exact phrase
      expect(find.text('Waiting for speech…'), findsOneWidget);

      await fakeService.dispose();
    });

    testWidgets('renders incoming lines as "[HH:mm] Name — text"',
        (tester) async {
      final fakeRepo = _FakeBookingRepository();
      final fakeService = _FakeTranscriptService();

      await tester.pumpWidget(
        _wrapWithVm(
          repo: fakeRepo,
          child: TranscriptPanel(
            roomId: 'room_123',
            agentUrl: 'https://agents.drgodly.com',
            customService: fakeService,
            onClose: () {},
          ),
        ),
      );
      await tester.pump();

      // Emit two transcript lines
      fakeService.emitLine(
        TranscriptLine.fromJson({
          'text': 'Hello, how can I help you today?',
          'participantName': 'Dr. Sarah',
          'timestamp': '2026-01-15T09:30:00.000Z',
        }),
      );
      await tester.pump();

      fakeService.emitLine(
        TranscriptLine.fromJson({
          'text': 'I have a mild fever since yesterday.',
          'participantName': 'Jane Doe',
          'timestamp': '2026-01-15T09:31:00.000Z',
        }),
      );
      await tester.pump();

      // Verify line elements are present
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is SelectableText &&
              (w.textSpan?.toPlainText().contains(
                        'Dr. Sarah — Hello, how can I help you today?',
                      ) ??
                  false),
        ),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is SelectableText &&
              (w.textSpan?.toPlainText().contains(
                        'Jane Doe — I have a mild fever since yesterday.',
                      ) ??
                  false),
        ),
        findsOneWidget,
      );

      await fakeService.dispose();
    });

    testWidgets('displays "Transcript stream disconnected" with Retry button on error',
        (tester) async {
      final fakeRepo = _FakeBookingRepository();
      final fakeService = _FakeTranscriptService();

      await tester.pumpWidget(
        _wrapWithVm(
          repo: fakeRepo,
          child: TranscriptPanel(
            roomId: 'room_123',
            agentUrl: 'https://agents.drgodly.com',
            customService: fakeService,
            onClose: () {},
          ),
        ),
      );
      await tester.pump();

      // Emit error
      fakeService.emitError(Exception('Network drop'));
      await tester.pump();

      // Guide §6.2 exact phrase
      expect(find.text('Transcript stream disconnected'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Retry'), findsOneWidget);

      // Tap Retry
      await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
      await tester.pump();

      // Should attempt re-running start-transcriber and connect
      expect(fakeRepo.startTranscriberCalls, 2);
      expect(fakeService.connectCalls, 2);

      await fakeService.dispose();
    });
  });
}
