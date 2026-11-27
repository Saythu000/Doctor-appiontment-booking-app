import 'package:flutter_test/flutter_test.dart';
import 'package:phia_flutter/features/booking/domain/appointment_status.dart';

void main() {
  test('confirmed and booked map to Confirmed with canJoin true', () {
    final s = AppointmentStatusStyle.of('confirmed');
    expect(s.label, 'Confirmed');
    expect(s.canJoin, isTrue);
    expect(s.description.toLowerCase(), isNot(contains('cancel')));

    final booked = AppointmentStatusStyle.of('booked');
    expect(booked.label, 'Confirmed');
    expect(booked.canJoin, isTrue);

    final arrived = AppointmentStatusStyle.of('arrived');
    expect(arrived.label, 'Confirmed');
    expect(arrived.canJoin, isTrue);
  });

  test('rescheduled keeps its own label and canJoin false', () {
    final s = AppointmentStatusStyle.of('rescheduled');
    expect(s.label, 'Rescheduled');
    expect(s.canJoin, isFalse);
  });

  test('fulfilled and completed map to Consultation completed', () {
    final fulfilled = AppointmentStatusStyle.of('fulfilled');
    expect(fulfilled.label, 'Consultation completed');
    expect(fulfilled.canJoin, isFalse);

    final completed = AppointmentStatusStyle.of('completed');
    expect(completed.label, 'Consultation completed');
    expect(completed.canJoin, isFalse);
  });

  test('cancelled and noshow map to Cancelled and Missed', () {
    final cancelled = AppointmentStatusStyle.of('cancelled');
    expect(cancelled.label, 'Cancelled');
    expect(cancelled.canJoin, isFalse);

    final noshow = AppointmentStatusStyle.of('noshow');
    expect(noshow.label, 'Missed');
    expect(noshow.canJoin, isFalse);
  });

  test('entered-in-error is marked as isHidden', () {
    final enteredInError = AppointmentStatusStyle.of('entered-in-error');
    expect(enteredInError.isHidden, isTrue);
    expect(enteredInError.canJoin, isFalse);
  });

  test('a past booked visit is not claimed as completed', () {
    expect(AppointmentStatusStyle.of('booked', isPast: true).label, 'Past');
    expect(AppointmentStatusStyle.of('fulfilled', isPast: true).label, 'Consultation completed');
    expect(AppointmentStatusStyle.of('cancelled', isPast: true).label, 'Cancelled');
  });

  test('unknown and pending status falls back to Waiting for the doctor to confirm', () {
    expect(AppointmentStatusStyle.of(null).label, 'Waiting for the doctor to confirm');
    expect(AppointmentStatusStyle.of('pending').label, 'Waiting for the doctor to confirm');
    expect(AppointmentStatusStyle.of('pending').canJoin, isFalse);
    expect(AppointmentStatusStyle.of('proposed').label, 'Waiting for the doctor to confirm');
  });
}
