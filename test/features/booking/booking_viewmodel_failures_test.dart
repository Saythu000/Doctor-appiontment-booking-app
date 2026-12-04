import 'package:flutter_test/flutter_test.dart';
import 'package:phia_flutter/core/data/local/health_repository.dart';
import 'package:phia_flutter/features/booking/data/booking_repository.dart';
import 'package:phia_flutter/features/booking/domain/booking_models.dart';
import 'package:phia_flutter/features/booking/presentation/booking_viewmodel.dart';
import 'package:phia_flutter/features/profile/data/profile_repository.dart';
import 'package:phia_flutter/features/profile/domain/patient_profile.dart';

/// In-memory stand-in for the sqflite-backed repository.
class FakeHealthRepository implements HealthRepository {
  final Map<String, String> settings = {'iam_user_id': 'user-1', 'iam_org_id': 'org-1'};
  final List<Map<String, dynamic>> appointments = [];
  int clearCalls = 0;
  final List<String> deleted = [];

  @override
  Future<String?> getSetting(String key) async => settings[key];
  @override
  Future<void> saveSetting(String key, String value) async => settings[key] = value;
  @override
  Future<String?> getProfileValue(String key) async => null;
  @override
  Future<void> saveProfileValue(String key, String value) async {}
  @override
  Future<List<Map<String, dynamic>>> getAppointments() async => List.of(appointments);
  @override
  Future<void> saveAppointment(Map<String, dynamic> appt) async => appointments.add(appt);
  @override
  Future<void> deleteAppointment(String id) async {
    deleted.add(id);
    appointments.removeWhere((a) => a['id'] == id);
  }

  @override
  Future<void> clearLocalAppointments() async {
    clearCalls++;
    appointments.clear();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Server that is unreachable for every call.
class OfflineBookingRepository extends BookingRepository {
  @override
  Future<List<Map<String, dynamic>>> getUserAppointments({
    required String userId,
    required String orgId,
  }) async =>
      throw Exception('offline');

  @override
  Future<void> cancelAppointmentServer(String appointmentId) async =>
      throw Exception('offline');

  @override
  Future<List<PractitionerRoleBooking>> getActivePractitionerRoles({String? orgId}) async => [];

  @override
  Future<List<BookingSlot>> getAvailableSlots({
    required int practitionerRoleId,
    required String dateString,
    String? orgId,
  }) async =>
      throw Exception('offline');
}

class FakeProfileRepository implements ProfileRepository {
  @override
  Future<PlainPatient?> getMyProfile({String? userId, String? orgId}) async {
    return PlainPatient(
      id: 1,
      active: true,
      name: [PlainPatientName(givenName: 'John', familyName: 'Doe')],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PractitionerRoleBooking _doctor(int id, String name) => PractitionerRoleBooking(
      id: id,
      active: true,
      practitionerDisplay: name,
      specialties: const [],
      availability: const [],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeHealthRepository health;
  late BookingViewModel vm;

  setUp(() async {
    health = FakeHealthRepository();
    health.appointments.add({
      'id': 'appt-1',
      'practitioner_name': 'Dr. Asha Rao',
      'start_time': '2020-01-01T10:00:00',
      'status': 'booked',
    });
    vm = BookingViewModel(
      bookingRepository: OfflineBookingRepository(),
      healthRepository: health,
      profileRepository: FakeProfileRepository(),
    );
    // Let the constructor's async loads settle.
    await Future<void>.delayed(const Duration(milliseconds: 10));
  });

  test('offline refresh keeps the cached appointments', () async {
    await vm.fetchAppointments();
    expect(health.clearCalls, 0);
    expect(vm.appointmentsList.map((a) => a['id']), contains('appt-1'));
    expect(vm.appointmentsError, isNotNull, reason: 'the screen must say the list may be outdated');
  });

  test('cancel fails loudly and keeps the appointment when the server rejects it', () async {
    await expectLater(vm.cancelAppointment('appt-1'), throwsA(isA<Exception>()));
    expect(health.deleted, isEmpty);
    expect(health.appointments, isNotEmpty);
  });

  test('reschedule never falls back to a different doctor', () {
    vm.specialists = [_doctor(1, 'Dr. Vikram Shah')];
    final match = vm.findSpecialistForAppointment({'practitioner_name': 'Dr. Asha Rao'});
    expect(match, isNull);
  });

  test('reschedule still matches the same doctor', () {
    vm.specialists = [_doctor(1, 'Dr. Vikram Shah'), _doctor(2, 'Dr. Asha Rao')];
    final match = vm.findSpecialistForAppointment({'practitioner_name': 'Dr. Asha Rao'});
    expect(match?.id, 2);
  });

  // QA DG-BKG-004: after the detail screen refreshed, the appointment is the
  // server record (participant[], no practitioner_name) and reschedule said
  // the doctor just booked "isn't in the current doctor list".
  test('reschedule finds the doctor from the server record by practitioner id', () {
    vm.specialists = [
      _doctor(1, 'Dr. Vikram Shah'),
      PractitionerRoleBooking(
        id: 2,
        active: true,
        practitionerRefId: 30001,
        specialties: const [],
        availability: const [],
      ),
    ];
    final match = vm.findSpecialistForAppointment({
      'participant': [
        {'reference_type': 'Patient', 'actor': 'Patient/9', 'reference_display': 'Gandhi'},
        {'reference_type': 'Practitioner', 'actor': 'Practitioner/30001', 'reference_display': 'Dr. Doctor 1'},
      ],
    });
    expect(match?.id, 2);
  });

  test('reschedule finds the doctor from the server record by exact name', () {
    vm.specialists = [_doctor(1, 'Doctor 11'), _doctor(2, 'Doctor 1')];
    final match = vm.findSpecialistForAppointment({
      'participant': [
        {'reference_type': 'Practitioner', 'reference_display': 'Dr. Doctor 1'},
      ],
    });
    expect(match?.id, 2, reason: '"Dr. Doctor 1" is "Doctor 1", never "Doctor 11"');
  });

  test('reschedule reloads the doctor list once before giving up', () async {
    vm.specialists = [];
    final match = await vm.resolveSpecialistForAppointment({'practitioner_name': 'Dr. Nobody'});
    expect(match, isNull);
  });

  test('slot load failure is an error with retry, not "no slots"', () async {
    await vm.fetchBookedSlots(1, DateTime(2030));
    expect(vm.availableSlots, isEmpty);
    expect(vm.slotsError, isNotNull);
    expect(vm.isSlotsLoading, isFalse);
  });

  test('rescheduleAppointment succeeds and refreshes appointments', () async {
    final reschedRepo = _RescheduleBookingRepo();
    final reschedVm = BookingViewModel(
      bookingRepository: reschedRepo,
      healthRepository: health,
      profileRepository: FakeProfileRepository(),
    );
    final ok = await reschedVm.rescheduleAppointment('appt-1', 42);
    expect(ok, isTrue);
    expect(reschedRepo.calledSlotId, 42);
  });

  test('booking succeeds even when consultation room provisioning fails (guide §3.1, Part 6)', () async {
    final roomRepo = _RoomFailureBookingRepo();
    final bookVm = BookingViewModel(
      bookingRepository: roomRepo,
      healthRepository: health,
      profileRepository: FakeProfileRepository(),
    );

    final result = await bookVm.executeBooking(
      practitionerId: 1,
      practitionerName: 'Dr. Asha Rao',
      practitionerRole: 'Cardiology',
      practitionerImage: '',
      date: DateTime(2026, 12),
      timeString: '10:00',
      slotId: 99,
    );

    expect(result['appointment_id'], 888);
    expect(result['consultation_room_provisioned'], isFalse);

    // Test retry method
    roomRepo.shouldSucceedOnRetry = true;
    final retryOk = await bookVm.provisionConsultationRoom(888);
    expect(retryOk, isTrue);
  });
}

class _RoomFailureBookingRepo extends BookingRepository {
  bool shouldSucceedOnRetry = false;

  @override
  Future<Map<String, dynamic>> bookSlotAtomic({
    required int practitionerId,
    required int slotId,
    required int patientId,
    String? userId,
    String? orgId,
    String appointmentTypeDisplay = 'Virtual Consultation',
    String? reasonCode,
    String? comment,
    String practitionerName = '',
    String patientName = '',
  }) async {
    return {
      'appointment_id': 888,
      'status': 'booked',
    };
  }

  @override
  Future<bool> provisionConsultationRoom(dynamic appointmentId) async {
    if (shouldSucceedOnRetry) return true;
    throw Exception('LiveKit room provisioning service timeout');
  }

  @override
  Future<List<Map<String, dynamic>>> getUserAppointments({
    required String userId,
    required String orgId,
  }) async => [];
}

class _RescheduleBookingRepo extends BookingRepository {
  int? calledSlotId;

  @override
  Future<Map<String, dynamic>> rescheduleAppointmentServer({
    required String appointmentId,
    required int newSlotId,
  }) async {
    calledSlotId = newSlotId;
    return {
      'id': 100,
      'status': 'booked',
      'start': '2026-12-05T14:30:00Z',
      'end': '2026-12-05T15:00:00Z',
    };
  }

  @override
  Future<List<Map<String, dynamic>>> getUserAppointments({
    required String userId,
    required String orgId,
  }) async => [];
}

