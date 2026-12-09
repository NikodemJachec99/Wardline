// Device network state (issue #49). The Realtime channel notices a lost
// connection only after its heartbeat times out; the OS knows at once.
// Interface up is not the same as internet, so "online" here only means
// "worth trying": the repository refetches and the server has the last word.

import 'package:connectivity_plus/connectivity_plus.dart';

/// True when the phone has a network interface (Wi-Fi, mobile, ethernet).
Stream<bool> deviceNetwork([Connectivity? connectivity]) async* {
  final c = connectivity ?? Connectivity();
  bool online(List<ConnectivityResult> r) =>
      r.any((x) => x != ConnectivityResult.none);
  yield online(await c.checkConnectivity());
  yield* c.onConnectivityChanged.map(online);
}
