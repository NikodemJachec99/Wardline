// The thin, untested-by-unit-tests edge: Supabase client calls only.
// Everything with logic sits in SupabaseHospitalRepository and is tested
// against a fake HospitalBackend.

import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'hospital_rows.dart';

abstract interface class HospitalBackend {
  /// All five tables. RLS: only a signed-in user gets rows.
  Future<HospitalRows> fetchAll();

  /// Calls an RPC that returns one row (transfer_patient, set_patient_status).
  Future<Row> rpc(String function, Map<String, dynamic> params);

  /// Realtime: one event per change to patients or the history tables.
  Stream<void> get changes;

  /// Realtime channel state: true = joined, false = lost.
  Stream<bool> get connection;

  /// Starts / stops the Realtime subscription.
  void subscribe();
  Future<void> unsubscribe();

  void dispose();
}

class SupabaseHospitalBackend implements HospitalBackend {
  SupabaseHospitalBackend(this._client);

  final SupabaseClient _client;
  final _changes = StreamController<void>.broadcast();
  final _connection = StreamController<bool>.broadcast();
  RealtimeChannel? _channel;

  /// Newest history first; the app shows recent activity, not years of it.
  static const historyLimit = 1000;

  @override
  Future<HospitalRows> fetchAll() async {
    final results = await Future.wait([
      _client.from('locations').select().order('floor').order('id'),
      _client.from('profiles').select(),
      _client.from('patients').select().order('last_name'),
      _client
          .from('location_history')
          .select()
          .order('created_at', ascending: false)
          .limit(historyLimit),
      _client
          .from('status_history')
          .select()
          .order('created_at', ascending: false)
          .limit(historyLimit),
    ]);
    return HospitalRows(
      locations: results[0],
      profiles: results[1],
      patients: results[2],
      locationHistory: results[3],
      statusHistory: results[4],
    );
  }

  @override
  Future<Row> rpc(String function, Map<String, dynamic> params) async {
    final result = await _client.rpc<dynamic>(function, params: params);
    if (result is Map<String, dynamic>) return result;
    if (result is List && result.isNotEmpty) {
      return result.first as Map<String, dynamic>;
    }
    throw StateError('$function returned no row');
  }

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Stream<bool> get connection => _connection.stream;

  @override
  void subscribe() {
    if (_channel != null) return;
    var channel = _client.channel('hospital');
    for (final table in const [
      'patients',
      'location_history',
      'status_history',
      'profiles', // role changes (0005)
    ]) {
      channel = channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        callback: (_) => _changes.add(null),
      );
    }
    _channel = channel.subscribe((status, _) {
      if (_connection.isClosed) return;
      _connection.add(status == RealtimeSubscribeStatus.subscribed);
    });
  }

  @override
  Future<void> unsubscribe() async {
    final channel = _channel;
    _channel = null;
    if (channel != null) await _client.removeChannel(channel);
  }

  @override
  void dispose() {
    unawaited(unsubscribe());
    _changes.close();
    _connection.close();
  }
}
