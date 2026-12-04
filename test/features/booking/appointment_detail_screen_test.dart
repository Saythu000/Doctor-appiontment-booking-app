import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:phia_flutter/core/theme/app_theme.dart';
import 'package:phia_flutter/features/booking/data/booking_repository.dart';
import 'package:phia_flutter/features/booking/presentation/appointment_detail_screen.dart';
import 'package:phia_flutter/features/booking/presentation/booking_viewmodel.dart';
import 'package:provider/provider.dart';

import '../booking/booking_viewmodel_failures_test.dart' show FakeHealthRepository, FakeProfileRepository;

class _TestBookingRepository extends BookingRepository {
  final Map<String, dynamic>? appointmentDetailToReturn;
  final Map<String, dynamic>? consultationToReturn;

  _TestBookingRepository({
    this.appointmentDetailToReturn,
    this.consultationToReturn,
  });

  @override
  Future<Map<String, dynamic>?> getAppointmentDetail(String appointmentId) async {
    return appointmentDetailToReturn;
  }

  @override
  Future<Map<String, dynamic>?> getConsultationByAppointment(dynamic fhirAppointmentId) async {
    return consultationToReturn;
  }

  @override
  Future<List<Map<String, dynamic>>> getUserAppointments({required String userId, required String orgId}) async {
    return [];
  }
}

Widget _wrap(Widget child, {BookingRepository? repo}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider(
        create: (_) => BookingViewModel(
          bookingRepository: repo ?? _TestBookingRepository(),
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

  testWidgets('renders booked appointment with JOIN MEETING button and Telemedicine badge', (tester) async {
    final futureTime = DateTime.now().add(const Duration(days: 2)).toUtc().toIso8601String();
    final appt = {
      'id': '70019',
      'practitioner_name': 'Dr. Asha Venkataraman',
      'practitioner_role': 'Cardiology',
      'start_time': futureTime,
      'status': 'booked',
    };

    await tester.pumpWidget(_wrap(AppointmentDetailScreen(
      appointment: appt,
      pollInterval: Duration.zero,
    )));
    await tester.pumpAndSettle();

    expect(find.text('Dr. Asha Venkataraman'), findsOneWidget);
    expect(find.text('Cardiology'), findsOneWidget);
    expect(find.text('Telemedicine'), findsOneWidget);
    expect(find.text('Confirmed'), findsOneWidget);
    expect(find.text('JOIN MEETING'), findsOneWidget);
    expect(find.text('Reschedule visit'), findsOneWidget);
    expect(find.text('Cancel visit'), findsOneWidget);
  });

  testWidgets('renders pending appointment without JOIN MEETING button and shows waiting message', (tester) async {
    final futureTime = DateTime.now().add(const Duration(days: 3)).toUtc().toIso8601String();
    final appt = {
      'id': '70020',
      'practitioner_name': 'Dr. Rajesh Kumar',
      'practitioner_role': 'General Physician',
      'start_time': futureTime,
      'status': 'pending',
    };

    await tester.pumpWidget(_wrap(AppointmentDetailScreen(
      appointment: appt,
      pollInterval: Duration.zero,
    )));
    await tester.pumpAndSettle();

    expect(find.text('Dr. Rajesh Kumar'), findsOneWidget);
    expect(find.text('Waiting for the doctor to confirm'), findsWidgets);
    expect(find.text('JOIN MEETING'), findsNothing);
  });

  // QA DG-UI-005: after the refresh the screen holds the server record, which
  // uses `start` (not `start_time`) and the FHIR placeholder appointment type.
  testWidgets('server record: no placeholder type, and cancel dialog shows the date', (tester) async {
    final start = DateTime(2030, 12, 4, 10);
    final serverRecord = {
      'id': '70021',
      'status': 'pending',
      'start': start.toUtc().toIso8601String(),
      'appointment_type_display': 'Routine appointment - default if not valued',
      'participant': [
        {'reference_type': 'Practitioner', 'actor': 'Practitioner/30001', 'reference_display': 'Dr. Doctor 1'},
      ],
    };

    await tester.pumpWidget(_wrap(
      AppointmentDetailScreen(
        appointment: {
          'id': '70021',
          'practitioner_name': 'Dr. Doctor 1',
          'start_time': start.toUtc().toIso8601String(),
          'status': 'pending',
        },
        pollInterval: Duration.zero,
      ),
      repo: _TestBookingRepository(appointmentDetailToReturn: serverRecord),
    ));
    await tester.pumpAndSettle();

    expect(find.textContaining('default if not valued'), findsNothing);

    await tester.ensureVisible(find.text('Cancel visit'));
    await tester.tap(find.text('Cancel visit'));
    await tester.pumpAndSettle();
    expect(find.textContaining('on --'), findsNothing);
    expect(find.textContaining('Dec 4, 2030'), findsOneWidget);
  });

  testWidgets('renders SOAP note when consultation record exists', (tester) async {
    final pastTime = DateTime.now().subtract(const Duration(days: 1)).toUtc().toIso8601String();
    final appt = {
      'id': '70021',
      'practitioner_name': 'Dr. Sunita Rao',
      'start_time': pastTime,
      'status': 'fulfilled',
    };

    final consultation = {
      'id': 12,
      'fhir_appointment_id': 70021,
      'status': 'COMPLETED',
      'published_at': '2026-05-01T09:45:00Z',
      'full_report': {
        'soap_report': {
          'soap': {
            'subjective': 'Patient reports mild fatigue.',
            'objective': 'BP 120/80 mmHg.',
            'assessment': 'Normal recovery.',
            'plan': 'Continue current medication and hydrate well.',
            'summary': 'Routine follow-up normal.',
          },
        },
      },
    };

    final repo = _TestBookingRepository(
      appointmentDetailToReturn: appt,
      consultationToReturn: consultation,
    );

    await tester.pumpWidget(_wrap(
      AppointmentDetailScreen(
        appointment: appt,
        pollInterval: Duration.zero,
      ),
      repo: repo,
    ));
    await tester.pumpAndSettle();

    expect(find.text("Doctor's Note (SOAP)"), findsOneWidget);
    expect(find.text('Reviewed by your doctor'), findsOneWidget);
    expect(find.text('Patient reports mild fatigue.'), findsOneWidget);
    expect(find.text('BP 120/80 mmHg.'), findsOneWidget);
    expect(find.text('Normal recovery.'), findsOneWidget);
    expect(find.text('Continue current medication and hydrate well.'), findsOneWidget);
  });

  testWidgets('renders Pending doctor review when published_at is null', (tester) async {
    final appt = {
      'id': '70022',
      'practitioner_name': 'Dr. Sunita Rao',
      'status': 'fulfilled',
    };

    final consultation = {
      'id': 13,
      'fhir_appointment_id': 70022,
      'status': 'COMPLETED',
      'published_at': null,
      'full_report': {
        'soap_report': {
          'soap': {
            'subjective': 'Draft note subjective.',
            'unknown_key_should_be_ignored': 'Ignored text',
          },
        },
      },
    };

    final repo = _TestBookingRepository(
      appointmentDetailToReturn: appt,
      consultationToReturn: consultation,
    );

    await tester.pumpWidget(_wrap(
      AppointmentDetailScreen(
        appointment: appt,
        pollInterval: Duration.zero,
      ),
      repo: repo,
    ));
    await tester.pumpAndSettle();

    expect(find.text('Pending doctor review'), findsOneWidget);
    expect(find.text('Draft note subjective.'), findsOneWidget);
    expect(find.text('Ignored text'), findsNothing);
  });

  testWidgets('renders placeholder when no SOAP note exists', (tester) async {
    final appt = {
      'id': '70023',
      'practitioner_name': 'Dr. Sunita Rao',
      'status': 'booked',
    };

    final repo = _TestBookingRepository(
      appointmentDetailToReturn: appt,
    );

    await tester.pumpWidget(_wrap(
      AppointmentDetailScreen(
        appointment: appt,
        pollInterval: Duration.zero,
      ),
      repo: repo,
    ));
    await tester.pumpAndSettle();

    expect(
      find.text("Your doctor's note will appear here after the consultation."),
      findsOneWidget,
    );
  });

  testWidgets('formats nested Map and List SOAP sections cleanly without raw braces', (tester) async {
    final appt = {
      'id': '70024',
      'practitioner_name': 'Dr. Doctor 1',
      'status': 'fulfilled',
    };

    final consultation = {
      'id': 14,
      'fhir_appointment_id': 70024,
      'status': 'COMPLETED',
      'published_at': '2026-12-01T11:47:00Z',
      'full_report': {
        'soap_report': {
          'soap': {
            'subjective': {
              'chief_complaint': 'Mild headache',
              'associated_symptoms': <dynamic>[],
            },
            'objective': {
              'observations': ['Alert and oriented', 'Normal speech'],
            },
          },
        },
      },
    };

    final repo = _TestBookingRepository(
      appointmentDetailToReturn: appt,
      consultationToReturn: consultation,
    );

    await tester.pumpWidget(_wrap(
      AppointmentDetailScreen(
        appointment: appt,
        pollInterval: Duration.zero,
      ),
      repo: repo,
    ));
    await tester.pumpAndSettle();

    expect(find.textContaining('Chief Complaint: Mild headache'), findsOneWidget);
    expect(find.textContaining('Observations:\n• Alert and oriented\n• Normal speech'), findsOneWidget);
    expect(find.textContaining('{'), findsNothing);
  });
}
