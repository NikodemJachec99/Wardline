// Admin panel state. On Supabase a role change is the RPC `set_staff_role`
// (migration 0005, admin only, checked on the server). On demo data there is
// no server, so a saved role is kept here, on this device only, and the UI
// says so.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/state/providers.dart';
import '../../../data/supabase/supabase_hospital_repository.dart';
import '../../../domain/models.dart';

final staffRoleOverridesProvider =
    NotifierProvider<StaffRoleOverrides, Map<String, UserRole>>(
      StaffRoleOverrides.new,
    );

class StaffRoleOverrides extends Notifier<Map<String, UserRole>> {
  @override
  Map<String, UserRole> build() => const {};

  /// Returns once the role is saved. Supabase: after the server answered
  /// (throws a WlFailure otherwise). Demo: after a simulated round trip.
  Future<void> save(String staffId, UserRole role) async {
    final repo = ref.read(hospitalRepositoryProvider);
    if (repo is SupabaseHospitalRepository) {
      await repo.setStaffRole(staffId, role);
      return;
    }
    final latency =
        ref.read(demoRepositoryProvider)?.knobs.latency ??
        const Duration(seconds: 1);
    await Future<void>.delayed(latency);
    state = {...state, staffId: role};
  }
}

/// Staff with simulated (demo) role changes applied. On Supabase the map
/// stays empty and roles come straight from `profiles`.
final adminStaffProvider = Provider<List<StaffMember>>((ref) {
  final overrides = ref.watch(staffRoleOverridesProvider);
  return [
    for (final s in ref.watch(hospitalProvider.select((s) => s.staff)))
      overrides[s.id] == null
          ? s
          : StaffMember(
              id: s.id,
              name: s.name,
              role: overrides[s.id]!,
              email: s.email,
              homeDepartment: s.homeDepartment,
              shiftLabel: s.shiftLabel,
            ),
  ];
});

String roleLabel(UserRole r) => switch (r) {
  UserRole.nurse => 'Nurse',
  UserRole.doctor => 'Doctor',
  UserRole.admin => 'Admin',
};

/// Admin artboard, role sheet.
String roleDescription(UserRole r) => switch (r) {
  UserRole.nurse => 'Can transfer patients',
  UserRole.doctor => 'Can change status',
  UserRole.admin => 'Manages staff, tags and printing',
};
