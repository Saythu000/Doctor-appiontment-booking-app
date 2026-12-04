import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:phia_flutter/core/config/api_constants.dart';
import 'package:phia_flutter/core/data/local/health_repository.dart';
import 'package:phia_flutter/features/booking/data/booking_repository.dart';
import 'package:phia_flutter/features/booking/domain/booking_models.dart';
import 'package:phia_flutter/features/notifications/data/notification_service.dart';
import 'package:phia_flutter/features/profile/data/profile_repository.dart';
import 'package:phia_flutter/features/profile/domain/patient_profile.dart';

class BookingViewModel extends ChangeNotifier {
  final BookingRepository bookingRepository;
  final HealthRepository healthRepository;
  final ProfileRepository profileRepository;

  List<PractitionerRoleBooking> specialists = [];
  bool isSpecialistsLoading = false;

  /// Set when the last doctors request failed. The cached list (if any) stays
  /// visible; the screen shows this as a banner or an error view.
  String? specialistsError;

  List<BookingSlot> availableSlots = [];
  bool isSlotsLoading = false;

  List<Map<String, dynamic>> appointmentsList = [];
  bool isBookingExecuting = false;
  Map<String, dynamic>? lastBookingConfirmed;

  BookingViewModel({
    required this.bookingRepository,
    required this.healthRepository,
    required this.profileRepository,
  }) {
    fetchAppointments();
    _loadLastBookingFromLocal();
    _loadCachedSpecialists();
  }

  /// Clears all in-memory booking state (used on sign-out so the next user
  /// never sees the previous user's appointments or confirmation).
  void reset() {
    specialists = [];
    availableSlots = [];
    slotsError = null;
    _slotsRequestId++;
    appointmentsList = [];
    appointmentsError = null;
    isAppointmentsLoading = false;
    lastBookingConfirmed = null;
    isSpecialistsLoading = false;
    specialistsError = null;
    isSlotsLoading = false;
    isBookingExecuting = false;
    notifyListeners();
  }

  Future<void> _loadCachedSpecialists() async {
    try {
      final cachedJson =
          await healthRepository.getSetting('cached_specialists_json');
      if (cachedJson != null && cachedJson.isNotEmpty) {
        final decoded = jsonDecode(cachedJson) as List?;
        if (decoded != null && decoded.isNotEmpty) {
          final List<PractitionerRoleBooking> cachedList = [];
          for (final item in decoded) {
            if (item is Map<String, dynamic>) {
              cachedList.add(PractitionerRoleBooking.fromJson(item));
            }
          }
          if (cachedList.isNotEmpty) {
            specialists = cachedList;
            notifyListeners();
          }
        }
      }
    } catch (e) {
      if (kDebugMode) {
        print('[BookingViewModel] Error loading cached specialists: $e');
      }
    }
  }

  Future<void> _loadLastBookingFromLocal() async {
    final lastBookedDoctor =
        await healthRepository.getProfileValue('last_booking_practitioner');
    if (lastBookedDoctor != null) {
      final lastBookedStart =
          await healthRepository.getProfileValue('last_booking_start');
      final lastBookedType =
          await healthRepository.getProfileValue('last_booking_type');
      final lastBookedId =
          await healthRepository.getProfileValue('last_booking_id');
      lastBookingConfirmed = {
        'practitioner_name': lastBookedDoctor,
        'start': lastBookedStart,
        'type': lastBookedType,
        'appointment_id': lastBookedId,
      };
      notifyListeners();
    }
  }

  Future<void>? _specialistsInFlight;

  /// Fetch available specialists from FHIR server (single-flight deduplicated).
  Future<void> fetchSpecialists() {
    final existing = _specialistsInFlight;
    if (existing != null) return existing;
    final future = _fetchSpecialistsImpl().whenComplete(() {
      _specialistsInFlight = null;
    });
    _specialistsInFlight = future;
    return future;
  }

  Future<void> _fetchSpecialistsImpl() async {
    // If memory cache is currently empty, ensure local SQLite cache is populated first
    if (specialists.isEmpty) {
      await _loadCachedSpecialists();
    }
    isSpecialistsLoading = true;
    specialistsError = null;
    notifyListeners();

    try {
      final rawOrgId = await healthRepository.getSetting('iam_org_id');
      final orgId = (rawOrgId != null && rawOrgId.isNotEmpty)
          ? rawOrgId
          : ApiConstants.defaultOrganizationId;
      final fetched =
          await bookingRepository.getActivePractitionerRoles(orgId: orgId);
      if (fetched.isNotEmpty) {
        specialists = fetched;
        final jsonList = fetched.map((s) => s.toJson()).toList();
        await healthRepository.saveSetting(
            'cached_specialists_json', jsonEncode(jsonList));
      } else if (specialists.isEmpty) {
        await _loadCachedSpecialists();
      }
    } catch (e, st) {
      debugPrint('[BookingViewModel] Failed to load specialists: $e\n$st');
      specialistsError = "Couldn't load doctors. Check your connection and try again.";
      if (specialists.isEmpty) {
        await _loadCachedSpecialists();
      }
    } finally {
      isSpecialistsLoading = false;
      notifyListeners();
    }
  }

  PractitionerRoleBooking? _specialistForPractitionerId(String id) {
    if (id.isEmpty) return null;
    for (final s in specialists) {
      if (s.practitionerDetail?.id.toString() == id ||
          s.practitionerRefId?.toString() == id) {
        return s;
      }
    }
    return null;
  }

  /// "Cardiology (SPECIALTY)" -> "Cardiology".
  static String cleanSpecialty(String raw) =>
      raw.replaceAll(RegExp(r'\s*\(SPECIALTY\)', caseSensitive: false), '').trim();

  /// Retrieve available slots for a specialist on a selected date
  /// Set when the last slot request failed (shown with a Retry button instead
  /// of a misleading "no slots" message).
  String? slotsError;
  int _slotsRequestId = 0;

  Future<void> fetchBookedSlots(int practitionerRoleId, DateTime date) async {
    // Tapping dates quickly starts several requests; only the newest one may
    // update the list, otherwise an older day's slots can appear under the
    // newly selected date.
    final requestId = ++_slotsRequestId;
    isSlotsLoading = true;
    slotsError = null;
    availableSlots = [];
    notifyListeners();

    try {
      final rawOrgId = await healthRepository.getSetting('iam_org_id');
      final orgId = (rawOrgId != null && rawOrgId.isNotEmpty)
          ? rawOrgId
          : ApiConstants.defaultOrganizationId;
      final dateStr = date.toIso8601String().split('T')[0];
      final slots = await bookingRepository.getAvailableSlots(
        practitionerRoleId: practitionerRoleId,
        dateString: dateStr,
        orgId: orgId,
      );
      if (requestId != _slotsRequestId) return;
      availableSlots = slots;
    } catch (e) {
      if (kDebugMode) {
        print('[BookingViewModel] Failed to load slots: $e');
      }
      if (requestId != _slotsRequestId) return;
      availableSlots = [];
      slotsError = "Couldn't load available times. Check your connection and try again.";
    } finally {
      if (requestId == _slotsRequestId) {
        isSlotsLoading = false;
        notifyListeners();
      }
    }
  }

  /// Execute slot booking checkout
  Future<Map<String, dynamic>> executeBooking({
    required int practitionerId,
    required String practitionerName,
    required String practitionerRole,
    required String practitionerImage,
    required DateTime date,
    required String timeString, // e.g. "14:30"
    bool isVirtual = true,
    int? slotId,
    String? note,
  }) async {
    // Never book a slot the user did not explicitly pick. Previously a missing
    // slot id fell back to "first free slot" (possibly another time or doctor).
    if (slotId == null || slotId <= 0) {
      throw Exception(
          'Please select an available time slot before confirming.');
    }

    // A second tap while a booking is in flight must not book twice.
    if (isBookingExecuting) {
      throw Exception('Your booking is already being processed.');
    }
    isBookingExecuting = true;
    notifyListeners();

    try {
      // Fetch profile to get patient details
      final userId = await healthRepository.getSetting('iam_user_id') ?? '';
      var orgId = await healthRepository.getSetting('iam_org_id') ?? '';
      if (orgId.isEmpty) {
        orgId = ApiConstants.defaultOrganizationId;
        await healthRepository.saveSetting('iam_org_id', orgId);
      }
      final PlainPatient? profile =
          await profileRepository.getMyProfile(userId: userId, orgId: orgId);
      // Booking requires an existing Patient record (patient guide §3).
      if (profile == null) {
        throw Exception('Please complete your profile before booking an appointment.');
      }

      // Robust resolution of patient name: check FHIR profile -> auth user_name -> profile cache
      String pName = '';
      if (profile.name != null &&
          profile.name!.isNotEmpty &&
          profile.name!.first.fullName.trim().isNotEmpty) {
        pName = profile.name!.first.fullName.trim();
      }
      if (pName.isEmpty) {
        pName = await healthRepository.getSetting('user_name') ?? '';
      }
      if (pName.isEmpty) {
        final given =
            await healthRepository.getProfileValue('given_name') ?? '';
        final family =
            await healthRepository.getProfileValue('family_name') ?? '';
        pName = '$given $family'.trim();
      }
      // No hardcoded fallback name: if nothing is known, the booking is sent
      // without patient_display and no name is written to the FHIR record.

      final int pId = profile.id;

      // If the FHIR profile on server is missing names, sync the resolved real name to FHIR server
      if (pName.isNotEmpty && (profile.name == null || profile.name!.isEmpty)) {
        try {
          final parts = pName.split(' ');
          final gName = parts.first;
          final fName = parts.length > 1 ? parts.sublist(1).join(' ') : '';
          await profileRepository.updateFullProfile(
            patientId: pId,
            givenName: gName,
            familyName: fName,
          );
        } catch (_) {}
      }

      const String apptTypeDisplay = 'Virtual Consultation';

      final result = await bookingRepository.bookSlotAtomic(
        practitionerId: practitionerId,
        slotId: slotId,
        patientId: pId,
        userId: userId,
        orgId: orgId,
        appointmentTypeDisplay: apptTypeDisplay,
        comment: note,
        practitionerName: practitionerName,
        patientName: pName,
      );

      lastBookingConfirmed = result;

      // The appointment now exists on the server. Nothing below may turn this
      // into a reported failure, or the user would retry and double-book.
      try {
        // Automatically provision consultation room on web app if appointmentId is present (guide §3.1)
        if (result['appointment_id'] != null) {
          final aId = result['appointment_id'];
          final intId = aId is int ? aId : int.tryParse(aId.toString()) ?? 0;
          if (intId > 0) {
            try {
              final ok = await bookingRepository.provisionConsultationRoom(intId);
              result['consultation_room_provisioned'] = ok;
            } catch (e) {
              if (kDebugMode) {
                print('[BookingViewModel] Provision room error at booking: $e');
              }
              result['consultation_room_provisioned'] = false;
            }
          }
        }

        await healthRepository.saveProfileValue(
            'last_booking_practitioner', practitionerName);
        if (result['start'] != null) {
          await healthRepository.saveProfileValue(
              'last_booking_start', result['start'].toString());
        }
        if (result['type'] != null) {
          await healthRepository.saveProfileValue(
              'last_booking_type', result['type'].toString());
        }
        if (result['appointment_id'] != null) {
          await healthRepository.saveProfileValue(
              'last_booking_id', result['appointment_id'].toString());
        }

        // Compute exact start timestamp using the user's selected date and time
        DateTime calculatedStart = date;
        try {
          final cleanTime = timeString.trim();
          final dt = DateFormat('hh:mm a').tryParse(cleanTime) ??
              DateFormat('HH:mm').tryParse(cleanTime);
          if (dt != null) {
            calculatedStart =
                DateTime(date.year, date.month, date.day, dt.hour, dt.minute);
          }
        } catch (_) {}

        String finalStartStr = calculatedStart.toIso8601String();
        if (result['start'] != null) {
          // The server's slot start is the source of truth for what was booked.
          final serverStart = DateTime.tryParse(result['start'].toString());
          if (serverStart != null) {
            finalStartStr = serverStart.toIso8601String();
          }
        }

        final appointmentId = result['appointment_id']?.toString() ?? '';
        final bookingInitialStatus =
            (result['status']?.toString().toLowerCase() == 'booked')
                ? 'pending'
                : (result['status']?.toString().toLowerCase() ?? 'pending');
        final apptData = {
          'id': appointmentId,
          'practitioner_name': practitionerName,
          'practitioner_role': practitionerRole,
          'practitioner_image': practitionerImage,
          'start_time': finalStartStr,
          'type': 'Virtual Consultation',
          'is_virtual': 1,
          'status': bookingInitialStatus,
        };
        if (appointmentId.isNotEmpty) {
          await healthRepository.saveAppointment(apptData);
        }

        // Schedule 3 sequential reminders (1 hour, 30 min, 10 min) before consultation
        // and trigger an immediate phone notification confirming the appointment
        try {
          final parsedStart =
              DateTime.tryParse(finalStartStr) ?? calculatedStart;
          final formattedDate =
              DateFormat('EEE, MMM d @ h:mm a').format(parsedStart.toLocal());
          await NotificationService.instance.showAppointmentStatusAlert(
            title: 'Appointment Confirmed ✅',
            body:
                'Your consultation with $practitionerName on $formattedDate has been confirmed.',
          );
          if (appointmentId.isNotEmpty) {
            await NotificationService.instance.scheduleAppointmentReminders(
              appointmentId: appointmentId,
              doctorName: practitionerName,
              specialty: practitionerRole,
              appointmentTime: parsedStart,
              isVirtual: isVirtual,
            );
          }
        } catch (notifErr) {
          if (kDebugMode) {
            print(
                '[BookingViewModel] Failed to schedule appointment reminders: $notifErr');
          }
        }

        await fetchAppointments();
      } catch (postErr) {
        if (kDebugMode) {
          print(
              '[BookingViewModel] Booked, but local follow-up failed: $postErr');
        }
      }

      return result;
    } catch (e) {
      if (kDebugMode) {
        print('[BookingViewModel] Booking checkout failed: $e');
      }
      rethrow;
    } finally {
      isBookingExecuting = false;
      notifyListeners();
    }
  }

  /// Reschedule an appointment to a new slot
  Future<bool> rescheduleAppointment(
      String appointmentId, int newSlotId, {DateTime? newSlotTime}) async {
    try {
      // Look up appointment doctor name if available
      String doctorName = 'Doctor';
      Map<String, dynamic>? foundAppt;
      try {
        foundAppt =
            appointmentsList.firstWhere((a) => a['id'] == appointmentId);
        doctorName = foundAppt['practitioner_name'] ?? 'Doctor';
      } catch (_) {}

      final res = await bookingRepository.rescheduleAppointmentServer(
        appointmentId: appointmentId,
        newSlotId: newSlotId,
      );

      final dynamic rawStart = res['start'] ?? (res['data'] is Map ? res['data']['start'] : null);
      DateTime? parsed;
      if (rawStart is String && rawStart.isNotEmpty) {
        parsed = DateTime.tryParse(rawStart);
      }
      parsed ??= newSlotTime;

      String dateSuffix = '';
      if (parsed != null) {
        final formattedDate =
            DateFormat('EEE, MMM d @ h:mm a').format(parsed.toLocal());
        dateSuffix = ' on $formattedDate';
      }

      try {
        await NotificationService.instance.showAppointmentStatusAlert(
          title: 'Appointment Rescheduled 📅',
          body:
              'Your consultation with $doctorName$dateSuffix has been rescheduled successfully.',
        );

        if (parsed != null && appointmentId.isNotEmpty) {
          await NotificationService.instance.scheduleAppointmentReminders(
            appointmentId: appointmentId,
            doctorName: doctorName,
            specialty: (foundAppt?['practitioner_role'] ?? '').toString(),
            appointmentTime: parsed,
            isVirtual: (foundAppt?['is_virtual'] == 1 || foundAppt?['is_virtual'] == true),
          );
        }
      } catch (notifErr) {
        if (kDebugMode) {
          print('[BookingViewModel] Reschedule notification error: $notifErr');
        }
      }

      await fetchAppointments();
      return true;
    } catch (e) {
      if (kDebugMode) {
        print('[BookingViewModel] Reschedule failed: $e');
      }
      return false;
    }
  }

  /// Set when the last appointment refresh from the server failed. The list
  /// then shows the cached copy, and screens should say it may be out of date.
  String? appointmentsError;

  /// True while appointments are being refreshed from the server.
  bool isAppointmentsLoading = false;
  Future<void>? _appointmentsInFlight;

  Future<void> fetchAppointments() {
    final existing = _appointmentsInFlight;
    if (existing != null) return existing;
    final future = _fetchAppointmentsImpl().whenComplete(() {
      _appointmentsInFlight = null;
    });
    _appointmentsInFlight = future;
    return future;
  }

  Future<void> _fetchAppointmentsImpl() async {
    appointmentsError = null;
    isAppointmentsLoading = true;
    notifyListeners();
    try {
      final userId = await healthRepository.getSetting('iam_user_id') ?? '';
      var orgId = await healthRepository.getSetting('iam_org_id') ?? '';
      if (orgId.isEmpty) {
        orgId = ApiConstants.defaultOrganizationId;
      }
      if (userId.isNotEmpty && orgId.isNotEmpty) {
        final serverAppts = await bookingRepository.getUserAppointments(
          userId: userId,
          orgId: orgId,
        );

        // Clear local cache to purge any cancelled/mock records
        await healthRepository.clearLocalAppointments();

        for (final appt in serverAppts) {
          final id = appt['id']?.toString() ?? '';
          if (id.isEmpty) continue;

          final status = appt['status']?.toString().toLowerCase() ?? '';
          if (status == 'entered-in-error') {
            continue;
          }

          String practitionerName = 'Your doctor';
          String practitionerId = '';
          final participants = appt['participant'] as List?;
          if (participants != null) {
            for (final p in participants) {
              if (p is Map<String, dynamic>) {
                final refType = p['reference_type']?.toString() ?? '';
                final actor = p['actor']?.toString() ?? '';
                if (refType == 'Practitioner' ||
                    actor.startsWith('Practitioner/')) {
                  practitionerName = p['reference_display']?.toString() ??
                      p['actor_display']?.toString() ??
                      practitionerName;
                  if (actor.startsWith('Practitioner/')) {
                    practitionerId = actor.substring('Practitioner/'.length);
                  }
                  break;
                }
              }
            }
          }

          final start = appt['start']?.toString() ?? '';

          final type =
              appt['appointment_type_display']?.toString() ?? 'Telemedicine';
          const isVirtual = 1;

          // Real data only: specialty and photo come from the doctors list
          // (matched by practitioner id). Unknown stays empty and the UI shows
          // initials with no specialty.
          final match = _specialistForPractitionerId(practitionerId);
          final role = match == null || match.specialties.isEmpty
              ? ''
              : cleanSpecialty(match.specialties.first);
          final image = match?.practitionerDetail?.photoUrl ?? '';

          // Normalize status into core lifecycle states: pending, booked, confirmed, rescheduled, cancelled, fulfilled, noshow
          String normalizedStatus = 'pending';
          if (status == 'fulfilled' || status == 'completed') {
            normalizedStatus = 'fulfilled';
          } else if (status == 'noshow' || status == 'no-show') {
            normalizedStatus = 'noshow';
          } else if (status == 'cancelled' || status == 'canceled') {
            normalizedStatus = 'cancelled';
          } else if (status.contains('resched')) {
            normalizedStatus = 'rescheduled';
          } else if (status == 'confirmed') {
            normalizedStatus = 'confirmed';
          } else if (status == 'booked' ||
              status == 'arrived' ||
              status == 'checked-in') {
            normalizedStatus = 'booked';
          } else {
            normalizedStatus = status.isNotEmpty ? status : 'pending';
          }

          await healthRepository.saveAppointment({
            'id': id,
            'practitioner_name': practitionerName,
            'practitioner_role': role,
            'practitioner_image': image,
            'start_time': start,
            'type': type,
            'is_virtual': isVirtual,
            'status': normalizedStatus,
          });
        }
      }
    } catch (e) {
      if (kDebugMode) {
        print('[BookingViewModel] Error syncing appointments from server: $e');
      }
      appointmentsError = "Couldn't refresh your appointments. Showing the last saved list.";
    }

    final list = await healthRepository.getAppointments();
    appointmentsList = list;
    isAppointmentsLoading = false;

    final now = DateTime.now();
    for (final appt in appointmentsList) {
      try {
        final status = (appt['status'] as String? ?? '').toLowerCase();
        if (status == 'cancelled' ||
            status == 'canceled' ||
            status == 'fulfilled' ||
            status == 'completed' ||
            status == 'noshow') {
          continue;
        }

        final startTimeStr = appt['start_time'] as String;
        final startTime = DateTime.parse(startTimeStr).toLocal();

        if (startTime.isAfter(now)) {
          final docName = appt['practitioner_name'] as String? ?? 'your doctor';
          final storedRole = appt['practitioner_role'] as String? ?? '';
          final role = storedRole.isNotEmpty ? storedRole : 'Telemedicine';
          final id = appt['id']?.toString() ?? '';

          if (id.isNotEmpty) {
            await NotificationService.instance.scheduleAppointmentReminders(
              appointmentId: id,
              doctorName: docName,
              specialty: role,
              appointmentTime: startTime,
            );
          }
        }
      } catch (e) {
        if (kDebugMode) {
          print('[BookingViewModel] Failed to schedule notification: $e');
        }
      }
    }

    notifyListeners();
  }

  /// Cancels on the server first. Throws if the server did not accept the
  /// cancellation, so the UI never shows "cancelled" for a live appointment.
  Future<void> cancelAppointment(String id) async {
    // Look up the appointment to get doctor name before deleting
    String doctorName = 'Doctor';
    try {
      final found = appointmentsList.firstWhere((a) => a['id'] == id);
      doctorName = found['practitioner_name'] ?? 'Doctor';
    } catch (_) {}

    await bookingRepository.cancelAppointmentServer(id);
    await healthRepository.deleteAppointment(id);

    // Clear cached last booking from profile if it matches this cancelled appointment
    final lastBookedId =
        await healthRepository.getProfileValue('last_booking_id');
    if (lastBookedId == id || lastBookingConfirmed?['appointment_id'] == id) {
      await healthRepository.saveProfileValue('last_booking_practitioner', '');
      await healthRepository.saveProfileValue('last_booking_start', '');
      await healthRepository.saveProfileValue('last_booking_type', '');
      await healthRepository.saveProfileValue('last_booking_id', '');
      lastBookingConfirmed = null;
    }

    // Trigger immediate phone notification confirming cancellation
    await NotificationService.instance.showAppointmentStatusAlert(
      title: 'Appointment Cancelled ❌',
      body: 'Your consultation with $doctorName has been cancelled.',
    );

    final int notificationId = id.hashCode.abs() % 100000;
    await NotificationService.instance.cancelNotification(notificationId);
    await NotificationService.instance.cancelAppointmentReminders(id);
    await fetchAppointments();
    notifyListeners();
  }

  /// Helper to find matching PractitionerRoleBooking for an appointment record
  /// The doctor of [appt] in the doctor list, or null.
  ///
  /// Works for both shapes the screens hold: the saved row
  /// (`practitioner_name`) and the server record (`participant[]`, which the
  /// detail screen switches to after refreshing). Matches by practitioner id
  /// first, then by exact name. Never falls back to another doctor, which
  /// used to move the appointment to someone else.
  PractitionerRoleBooking? findSpecialistForAppointment(
      Map<String, dynamic> appt) {
    String practitionerId = '';
    String participantName = '';
    final participants = appt['participant'];
    if (participants is List) {
      for (final p in participants) {
        if (p is! Map) continue;
        final type = (p['reference_type'] ?? '').toString().toLowerCase();
        final actor = (p['actor'] ?? '').toString();
        if (type != 'practitioner' && !actor.startsWith('Practitioner/')) continue;
        if (actor.startsWith('Practitioner/')) {
          practitionerId = actor.substring('Practitioner/'.length);
        }
        participantName =
            (p['reference_display'] ?? p['actor_display'] ?? '').toString();
        break;
      }
    }

    final byId = _specialistForPractitionerId(practitionerId);
    if (byId != null) return byId;

    final wanted = _comparableName(
        participantName.isNotEmpty ? participantName : appt['practitioner_name']);
    if (wanted.isEmpty) return null;
    for (final s in specialists) {
      if (_comparableName(s.practitionerDetail?.fullName) == wanted ||
          _comparableName(s.practitionerDisplay) == wanted) {
        return s;
      }
    }
    return null;
  }

  /// Like [findSpecialistForAppointment], but reloads the doctor list once
  /// when the doctor is missing (an empty or outdated list must not block a
  /// reschedule).
  Future<PractitionerRoleBooking?> resolveSpecialistForAppointment(
      Map<String, dynamic> appt) async {
    final found = specialists.isEmpty ? null : findSpecialistForAppointment(appt);
    if (found != null) return found;
    await fetchSpecialists();
    return findSpecialistForAppointment(appt);
  }

  /// "Dr. Doctor 1", "Dr Doctor 1" and "doctor  1" compare equal.
  static String _comparableName(Object? name) => (name ?? '')
      .toString()
      .toLowerCase()
      .replaceFirst(RegExp(r'^\s*dr\.?\s+'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// Single appointment detail via GET /api/v1/appointments/{id} (patient guide §5.2).
  Future<Map<String, dynamic>?> getAppointmentDetail(String appointmentId) {
    return bookingRepository.getAppointmentDetail(appointmentId);
  }

  /// Consultation record from Next.js backend via GET /api/consultation/get-by-appointment?fhir_appointment_id=`id` (guide §3.2).
  Future<Map<String, dynamic>?> getConsultationByAppointment(dynamic fhirAppointmentId) {
    return bookingRepository.getConsultationByAppointment(fhirAppointmentId);
  }

  /// Provision consultation room on Next.js backend via POST /api/consultation/create (guide §3.1).
  Future<bool> provisionConsultationRoom(dynamic fhirAppointmentId) {
    return bookingRepository.provisionConsultationRoom(fhirAppointmentId);
  }

  /// Request short-lived LiveKit token via POST /api/livekit-token (guide §4.1).
  Future<Map<String, dynamic>?> getLiveKitToken({
    required String roomId,
    required String name,
  }) {
    return bookingRepository.getLiveKitToken(roomId: roomId, name: name);
  }

  /// Discover LiveKit server URL via GET /api/runtime-config (guide §4.2).
  Future<String?> getLiveKitServerUrl() {
    return bookingRepository.getLiveKitServerUrl();
  }

  /// Start the LiveKit transcriber via POST /api/livekit-start-transcriber (guide §6.1).
  Future<bool> startTranscriber(String roomId) {
    return bookingRepository.startTranscriber(roomId);
  }
}

