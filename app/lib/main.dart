import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/app.dart';
import 'app/state/providers.dart';
import 'core/env.dart';
import 'data/auth/auth_gateway.dart';
import 'data/cache/drift_hospital_cache.dart';
import 'data/supabase/hospital_backend.dart';
import 'data/supabase/network_status.dart';
import 'data/supabase/supabase_hospital_repository.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    ProviderScope(
      overrides: Env.isConfigured ? await _supabase() : await _demo(),
      child: const WardlineApp(),
    ),
  );
}

/// `--dart-define-from-file=.env.json` with SUPABASE_URL and the public
/// anon/publishable key (docs/BACKEND.md). Never the service_role key.
Future<List<Override>> _supabase() async {
  await Supabase.initialize(
    url: Env.supabaseUrl,
    publishableKey: Env.supabaseAnonKey,
  );
  final client = Supabase.instance.client;
  return [
    hospitalRepositoryProvider.overrideWithValue(
      SupabaseHospitalRepository(
        SupabaseHospitalBackend(client),
        cache: DriftHospitalCache.onDevice(),
        network: deviceNetwork(),
      ),
    ),
    authGatewayProvider.overrideWithValue(SupabaseAuthGateway(client.auth)),
  ];
}

/// SIMULATION ONLY: no .env.json → demo hospital from
/// design/handoff/sample-data.json, fictional accounts, demo controls.
Future<List<Override>> _demo() async {
  final sample = await rootBundle.loadString('assets/demo/sample-data.json');
  return [
    hospitalRepositoryProvider.overrideWithValue(buildDemoRepository(sample)),
  ];
}
