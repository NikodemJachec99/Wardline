// Row → domain mapping for the Supabase tables (docs/PLAN.md §5.1).
// Pure functions: unit-tested without a server (test/data/supabase_mapping_test.dart).

import '../../domain/models.dart';
import '../hospital_repository.dart';

typedef Row = Map<String, dynamic>;

/// Raw rows of the five tables, as PostgREST returns them.
class HospitalRows {
  const HospitalRows({
    required this.locations,
    required this.profiles,
    required this.patients,
    required this.locationHistory,
    required this.statusHistory,
  });

  final List<Row> locations;
  final List<Row> profiles;
  final List<Row> patients;
  final List<Row> locationHistory;
  final List<Row> statusHistory;
}

DateTime _time(Object? v) => DateTime.parse(v! as String).toLocal();

double _num(Object? v) => v == null ? 0 : (v as num).toDouble();

UserRole parseRole(String v) => switch (v) {
  'nurse' => UserRole.nurse,
  'doctor' => UserRole.doctor,
  'admin' => UserRole.admin,
  _ => throw FormatException('Unknown role $v'),
};

DepartmentKind _kind(String v) => DepartmentKind.values.firstWhere(
  (k) => k.name == v,
  orElse: () => DepartmentKind.other,
);

Department departmentFromRow(Row r) => Department(
  code: r['id'] as String,
  name: r['display_name'] as String,
  shortName: r['short_name'] as String?,
  kind: _kind(r['kind'] as String),
  floor: (r['floor'] as num).toInt(),
  beds: (r['beds'] as num?)?.toInt() ?? 0,
  map: MapRect(
    _num(r['map_x']),
    _num(r['map_y']),
    _num(r['map_w']),
    _num(r['map_h']),
  ),
);

StaffMember staffFromRow(Row r, {String? email}) => StaffMember(
  id: r['id'] as String,
  name: r['full_name'] as String,
  role: parseRole(r['role'] as String),
  email: email,
  homeDepartment: r['home_location'] as String?,
  shiftLabel: r['shift_label'] as String?,
);

/// [staff] resolves `updated_by` to a name and role. An unknown actor (profile
/// deleted) shows as "Unknown".
LocationEvent locationEventFromRow(Row r, Map<String, StaffMember> staff) {
  final by = staff[r['updated_by']];
  return LocationEvent(
    id: r['event_id'] as String,
    patientId: r['patient_id'] as String,
    at: _time(r['created_at']),
    byName: by?.name ?? 'Unknown',
    byRole: by?.role ?? UserRole.nurse,
    from: r['from_location'] as String?,
    to: r['to_location'] as String,
    identifiedBy: r['identified_by'] as String?,
  );
}

StatusEvent statusEventFromRow(Row r, Map<String, StaffMember> staff) {
  final by = staff[r['changed_by']];
  final from = r['from_status'] as String?;
  return StatusEvent(
    id: r['event_id'] as String,
    patientId: r['patient_id'] as String,
    at: _time(r['created_at']),
    byName: by?.name ?? 'Unknown',
    byRole: by?.role ?? UserRole.doctor,
    from: from == null ? null : PatientStatusX.parse(from),
    to: PatientStatusX.parse(r['to_status'] as String),
    reason: r['reason'] as String?,
  );
}

/// One `patients` row (also what create_patient returns). The table has no
/// statusSince / locationBy: the snapshot takes them from history.
Patient patientFromRow(Row r, {String? locationBy, DateTime? statusSince}) =>
    Patient(
      id: r['id'] as String,
      code: r['patient_code'] as String,
      firstName: r['first_name'] as String,
      lastName: r['last_name'] as String,
      age: (r['age'] as num).toInt(),
      condition: r['condition'] as String,
      admittedAt: _time(r['admission_date']),
      location: r['current_location'] as String,
      locationSince: _time(r['location_updated_at']),
      locationBy: locationBy,
      status: PatientStatusX.parse(r['status'] as String),
      statusSince: statusSince ?? _time(r['admission_date']),
      version: (r['version'] as num).toInt(),
    );

/// Builds the whole snapshot. `statusSince` and `locationBy` come from the
/// newest history row of each patient (the patients table has no such columns).
HospitalSnapshot snapshotFromRows(
  HospitalRows rows, {
  required DateTime syncedAt,
  HistoryEvent? lastRemoteEvent,
}) {
  final staff = [for (final r in rows.profiles) staffFromRow(r)];
  final byId = {for (final s in staff) s.id: s};
  final events = <HistoryEvent>[
    for (final r in rows.locationHistory) locationEventFromRow(r, byId),
    for (final r in rows.statusHistory) statusEventFromRow(r, byId),
  ]..sort((a, b) => b.at.compareTo(a.at));

  final lastMove = <String, LocationEvent>{};
  final lastStatus = <String, StatusEvent>{};
  for (final e in events) {
    switch (e) {
      case LocationEvent():
        lastMove.putIfAbsent(e.patientId, () => e);
      case StatusEvent():
        lastStatus.putIfAbsent(e.patientId, () => e);
    }
  }

  final patients = [
    for (final r in rows.patients)
      patientFromRow(
        r,
        locationBy: lastMove[r['id']]?.byName,
        statusSince: lastStatus[r['id']]?.at,
      ),
  ];

  return HospitalSnapshot(
    departments: [for (final r in rows.locations) departmentFromRow(r)],
    staff: staff,
    patients: patients,
    events: List.unmodifiable(events),
    syncedAt: syncedAt,
    lastRemoteEvent: lastRemoteEvent,
  );
}
