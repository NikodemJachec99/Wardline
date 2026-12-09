// Add patient (Nurse and Doctor, migration 0006). Opened from the Patients
// list or from a scan of an unknown, valid code (the scan itself still wrote
// nothing). Success only after the server answers; one client_request_id
// per form, reused when the user retries after a timeout. Offline the
// submit button is replaced by "Changes need a connection".

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router.dart';
import '../../../app/state/providers.dart';
import '../../../core/format.dart';
import '../../../core/id/patient_code.dart';
import '../../../core/theme/wl_tokens.dart';
import '../../../core/widgets/wl/wl.dart';
import '../../../data/hospital_repository.dart';
import '../../../domain/failures.dart';
import '../../../domain/models.dart';
import '../../dashboard/presentation/widgets/dashboard_parts.dart';
import '../../transfer/application/client_request.dart';
import 'add_patient_copy.dart';

class AddPatientScreen extends ConsumerStatefulWidget {
  const AddPatientScreen({this.code, this.identifiedBy, super.key});

  /// From a scanned card; null = the server picks one.
  final String? code;

  /// 'NFC' or 'QR' when [code] came from a scan.
  final String? identifiedBy;

  @override
  ConsumerState<AddPatientScreen> createState() => _AddPatientScreenState();
}

enum _Field { name, age, condition }

class _AddPatientScreenState extends ConsumerState<AddPatientScreen> {
  final _first = TextEditingController();
  final _last = TextEditingController();
  final _age = TextEditingController();
  final _condition = TextEditingController();
  late final String _requestId = newClientRequestId();
  late final PatientCode? _code = PatientCode.tryParse(widget.code);

  String? _department;
  bool _saving = false;
  Set<_Field> _invalid = {};
  String? _error;

  /// Set when the scanned code turned out to be registered already.
  String? _takenCode;

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    _age.dispose();
    _condition.dispose();
    super.dispose();
  }

  String? _defaultDepartment(HospitalSnapshot snap, StaffMember? me) {
    bool has(String? code) =>
        code != null && snap.departments.any((d) => d.code == code);
    if (has(me?.homeDepartment)) return me!.homeDepartment;
    if (has('ADM')) return 'ADM';
    return snap.departments.firstOrNull?.code;
  }

  Future<void> _submit() async {
    if (_saving) return;
    final age = int.tryParse(_age.text.trim());
    final invalid = <_Field>{
      if (_first.text.trim().isEmpty || _last.text.trim().isEmpty) _Field.name,
      if (age == null || age < 0 || age > 120) _Field.age,
      if (_condition.text.trim().isEmpty) _Field.condition,
    };
    final snap = ref.read(hospitalProvider);
    final me = ref.read(sessionProvider);
    final dept = _department ?? _defaultDepartment(snap, me);
    setState(() {
      _invalid = invalid;
      _error = null;
      _takenCode = null;
    });
    if (invalid.isNotEmpty || me == null || dept == null) return;

    setState(() => _saving = true);
    try {
      final patient = await ref
          .read(hospitalRepositoryProvider)
          .createPatient(
            firstName: _first.text.trim(),
            lastName: _last.text.trim(),
            age: age!,
            condition: _condition.text.trim(),
            location: dept,
            requestId: _requestId,
            by: me,
            code: _code?.value,
            identifiedBy: _code == null ? null : widget.identifiedBy,
          );
      if (!mounted) return;
      context.pushReplacement(Routes.programTag(patient.id, added: true));
    } on WlFailure catch (f) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        switch (f) {
          case InvalidRequestFailure(:final isCodeTaken) when isCodeTaken:
            _takenCode = _code?.value;
            _error = AddPatientCopy.codeTaken(_code?.value ?? '');
          case TimeoutFailure():
            _error = AddPatientCopy.timeout;
          case ForbiddenFailure():
            _error = AddPatientCopy.forbidden;
          default:
            _error = AddPatientCopy.failed;
        }
      });
    }
  }

  Future<void> _chooseDepartment(List<Department> departments) async {
    final picked = await showWlBottomSheet<String>(
      context: context,
      builder: (context) =>
          _DepartmentSheet(departments: departments, selected: _department),
    );
    if (picked != null && mounted) setState(() => _department = picked);
  }

  void _openTaken() {
    final code = _takenCode;
    if (code == null) return;
    final patient = ref
        .read(hospitalProvider)
        .patients
        .where((p) => p.code == code)
        .firstOrNull;
    if (patient == null) return;
    context.pushReplacement(Routes.patientRecord(patient.id));
  }

  @override
  Widget build(BuildContext context) {
    final t = WlTokens.of(context);
    final c = t.colors;
    final snap = ref.watch(hospitalProvider);
    final me = ref.watch(sessionProvider);
    final conn = ref.watch(connectivityProvider);
    final offline = !conn.online;
    final deptCode = _department ?? _defaultDepartment(snap, me);
    final dept = deptCode == null ? null : snap.department(deptCode);
    final bottom = MediaQuery.paddingOf(context).bottom;

    Widget gap([double? h]) => SizedBox(height: h ?? t.space.sm);

    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        backgroundColor: c.page,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              WlLargeTitle(
                title: AddPatientCopy.title,
                showBack: true,
                onBack: () {
                  if (!_saving) Navigator.of(context).maybePop();
                },
                trailing: [
                  if (conn.state != WlConnectionState.live)
                    WlConnectionIndicator(state: conn.state),
                ],
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(
                    t.space.gutter,
                    t.space.xs,
                    t.space.gutter,
                    t.space.lg,
                  ),
                  children: [
                    if (offline) ...[
                      WlOfflineBanner(syncedAt: hm(conn.syncedAt)),
                      gap(),
                    ],
                    DashCard(
                      padding: EdgeInsets.all(t.space.sm + 2),
                      child: Semantics(
                        label: _code == null
                            ? AddPatientCopy.codeAuto
                            : '${AddPatientCopy.codeLabel} ${_code.value}',
                        excludeSemantics: true,
                        child: Row(
                          children: [
                            Icon(
                              _code == null ? WlIcons.tag : WlIcons.nfc,
                              size: 20,
                              color: c.textSecondary,
                            ),
                            SizedBox(width: t.space.sm),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (_code != null) ...[
                                    Text(
                                      _code.value,
                                      style: t.typography.id.copyWith(
                                        color: c.text,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      AddPatientCopy.codeHint,
                                      style: t.typography.caption.copyWith(
                                        color: c.textSecondary,
                                      ),
                                    ),
                                  ] else
                                    Text(
                                      AddPatientCopy.codeAuto,
                                      style: t.typography.subhead.copyWith(
                                        color: c.textSecondary,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    gap(t.space.md),
                    WlTextField(
                      label: AddPatientCopy.firstName,
                      controller: _first,
                      enabled: !_saving,
                      hint: '',
                      textInputAction: TextInputAction.next,
                      textCapitalization: TextCapitalization.words,
                      error:
                          _invalid.contains(_Field.name) &&
                          _first.text.trim().isEmpty,
                    ),
                    gap(),
                    WlTextField(
                      label: AddPatientCopy.lastName,
                      controller: _last,
                      enabled: !_saving,
                      hint: '',
                      textInputAction: TextInputAction.next,
                      textCapitalization: TextCapitalization.words,
                      error:
                          _invalid.contains(_Field.name) &&
                          _last.text.trim().isEmpty,
                    ),
                    if (_invalid.contains(_Field.name)) ...[
                      gap(t.space.xs),
                      const _FieldError(AddPatientCopy.missingName),
                    ],
                    gap(),
                    WlTextField(
                      label: AddPatientCopy.age,
                      controller: _age,
                      enabled: !_saving,
                      hint: '',
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(3),
                      ],
                      textInputAction: TextInputAction.next,
                      error: _invalid.contains(_Field.age),
                    ),
                    if (_invalid.contains(_Field.age)) ...[
                      gap(t.space.xs),
                      const _FieldError(AddPatientCopy.badAge),
                    ],
                    gap(),
                    WlTextField(
                      label: AddPatientCopy.condition,
                      controller: _condition,
                      enabled: !_saving,
                      hint: AddPatientCopy.conditionHint,
                      textInputAction: TextInputAction.done,
                      textCapitalization: TextCapitalization.sentences,
                      error: _invalid.contains(_Field.condition),
                    ),
                    if (_invalid.contains(_Field.condition)) ...[
                      gap(t.space.xs),
                      const _FieldError(AddPatientCopy.missingCondition),
                    ],
                    gap(),
                    Text(
                      AddPatientCopy.department,
                      style: t.typography.subhead.copyWith(
                        color: c.text,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: t.space.xs - 2),
                    _DepartmentField(
                      department: dept,
                      onTap: _saving
                          ? null
                          : () => _chooseDepartment(snap.departments),
                    ),
                    gap(t.space.md),
                    Text(
                      AddPatientCopy.note,
                      style: t.typography.caption.copyWith(
                        color: c.textSecondary,
                      ),
                    ),
                    if (_error != null) ...[
                      gap(t.space.md),
                      _FieldError(_error!),
                      if (_takenCode != null) ...[
                        gap(t.space.xs),
                        WlButton(
                          label: AddPatientCopy.openPatient,
                          variant: WlButtonVariant.secondary,
                          dense: true,
                          onPressed: _openTaken,
                        ),
                      ],
                    ],
                  ],
                ),
              ),
              Container(
                decoration: BoxDecoration(
                  color: c.surface.withValues(alpha: 0.96),
                  border: Border(top: BorderSide(color: c.border)),
                ),
                padding: EdgeInsets.fromLTRB(
                  t.space.gutter,
                  t.space.sm,
                  t.space.gutter,
                  t.space.sm + bottom,
                ),
                child: offline
                    ? const WlOfflineActionNote()
                    : WlButton(
                        label: AddPatientCopy.action,
                        icon: WlIcons.plus,
                        loading: _saving,
                        loadingLabel: AddPatientCopy.adding,
                        onPressed: _submit,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FieldError extends StatelessWidget {
  const _FieldError(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = WlTokens.of(context);
    final c = t.colors;
    return Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(top: t.space.xxs / 2),
            child: Icon(WlIcons.error, size: 16, color: c.danger),
          ),
          SizedBox(width: t.space.xs),
          Expanded(
            child: Text(
              text,
              style: t.typography.subhead.copyWith(color: c.danger),
            ),
          ),
        ],
      ),
    );
  }
}

class _DepartmentField extends StatelessWidget {
  const _DepartmentField({required this.department, required this.onTap});

  final Department? department;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = WlTokens.of(context);
    final c = t.colors;
    final d = department;
    return Semantics(
      button: true,
      label:
          '${AddPatientCopy.department}: ${d?.name ?? AddPatientCopy.chooseDepartment}',
      excludeSemantics: true,
      child: Material(
        color: c.surface,
        shape: RoundedRectangleBorder(
          borderRadius: t.radius.inputBr,
          side: BorderSide(color: c.borderStrong),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: t.space.touchMin),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: t.space.sm + 2,
                vertical: t.space.xs,
              ),
              child: Row(
                children: [
                  Icon(WlIcons.building, size: 18, color: c.textSecondary),
                  SizedBox(width: t.space.sm),
                  Expanded(
                    child: Text(
                      d == null
                          ? AddPatientCopy.chooseDepartment
                          : '${d.name} · ${floorShort(d.floor)}',
                      style: t.typography.body.copyWith(color: c.text),
                    ),
                  ),
                  Icon(WlIcons.chevronDown, size: 18, color: c.textSecondary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DepartmentSheet extends StatelessWidget {
  const _DepartmentSheet({required this.departments, required this.selected});

  final List<Department> departments;
  final String? selected;

  @override
  Widget build(BuildContext context) {
    final t = WlTokens.of(context);
    final c = t.colors;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              AddPatientCopy.chooseDepartment,
              style: t.typography.title3.copyWith(color: c.text),
            ),
          ),
          SizedBox(height: t.space.sm),
          for (final d in departments)
            Semantics(
              button: true,
              selected: d.code == selected,
              label: '${d.name}, ${floorShort(d.floor)}',
              excludeSemantics: true,
              child: InkWell(
                onTap: () => Navigator.of(context).pop(d.code),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: t.space.touchMin),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          d.name,
                          style: t.typography.body.copyWith(color: c.text),
                        ),
                      ),
                      Text(
                        floorShort(d.floor),
                        style: t.typography.subhead.copyWith(
                          color: c.textSecondary,
                        ),
                      ),
                      SizedBox(width: t.space.xs),
                      SizedBox(
                        width: 20,
                        child: d.code == selected
                            ? Icon(WlIcons.check, size: 18, color: c.primaryInk)
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
