"""Unit tests for concurrency_test.py against an in-memory fake of the RPC.

Run from the repo root: python3 -m unittest discover tools/concurrency_test
"""

import threading
import unittest

import concurrency_test as ct


class FakeDb:
    """transfer_patient semantics: row lock, version check, idempotency."""

    def __init__(self, version=3, location="ER", broken=False):
        self.lock = threading.Lock()
        self.version = version
        self.location = location
        self.history = 5
        self.seen = {}
        self.broken = broken  # no lock: lost updates, like a missing FOR UPDATE

    def transfer(self, p):
        def body():
            if p["p_request_id"] in self.seen:
                return self.seen[p["p_request_id"]]
            if self.version != p["p_expected_version"]:
                raise ct.ApiError(409, {"code": "PT409", "message": "STALE_VERSION"})
            if self.broken:
                threading.Event().wait(0.01)  # widen the race window
            self.version += 1
            self.location = p["p_to"]
            self.history += 1
            self.seen[p["p_request_id"]] = {"event_id": "e"}
            return self.seen[p["p_request_id"]]

        if self.broken:
            return body()
        with self.lock:
            return body()

    # The bits of the Supabase client run_round uses.
    def select(self, table, query):
        return [{"version": self.version, "current_location": self.location}]

    def count(self, table, query):
        return self.history

    def rpc(self, fn, params):
        return self.transfer(params)


PATIENT = {"id": "p-1", "patient_code": "HPT-7K3M9QX2"}


class FireParallelTest(unittest.TestCase):
    def test_exactly_one_success_rest_conflict(self):
        db = FakeDb()
        out = ct.fire_parallel(db.transfer, "p-1", 3, ["CAR", "RAD"], 50)
        self.assertEqual(sum(o.ok for o in out), 1)
        self.assertEqual(sum(o.code == "PT409" for o in out), 49)
        self.assertEqual(len({o.request_id for o in out}), 50, "one id per call")
        self.assertEqual(db.version, 4)

    def test_network_errors_are_reported_not_hidden(self):
        def boom(_):
            raise ConnectionResetError()

        out = ct.fire_parallel(boom, "p-1", 1, ["CAR"], 3)
        self.assertEqual([o.code for o in out], ["ConnectionResetError"] * 3)


class RunRoundTest(unittest.TestCase):
    def run_round(self, db, calls=20):
        logs = []
        result = ct.run_round(db, 1, PATIENT, ["ER", "CAR", "RAD"], calls, logs.append)
        return result, logs

    def test_pass(self):
        result, logs = self.run_round(FakeDb())
        self.assertTrue(result.passed)
        self.assertEqual((result.history_before, result.history_after), (5, 6))
        self.assertEqual(result.version_after, 4)
        self.assertNotEqual(result.winner_to, "ER", "never 'moves' to where it is")
        self.assertIn("PASS", logs[-1])

    def test_lost_update_is_caught(self):
        result, logs = self.run_round(FakeDb(broken=True))
        self.assertFalse(result.passed)
        self.assertIn("FAIL", logs[-1])

    def test_unexpected_codes_fail_the_round(self):
        db = FakeDb()
        real = db.transfer

        def flaky(p):
            if p["p_to"] == "RAD":
                raise ct.ApiError(500, {"code": "XX000"})
            return real(p)

        db.rpc = lambda fn, p: flaky(p)
        result, logs = self.run_round(db, calls=4)
        self.assertFalse(result.passed)
        self.assertTrue(result.other)
        self.assertTrue(any("unexpected" in line for line in logs))


class MainTest(unittest.TestCase):
    def test_missing_config_exits_2(self):
        import os
        from unittest import mock

        with mock.patch.dict(os.environ, {}, clear=True), mock.patch.object(
            ct, "load_env_file"
        ):
            self.assertEqual(ct.main(["--calls", "5"]), 2)


if __name__ == "__main__":
    unittest.main()
