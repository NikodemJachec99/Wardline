#!/usr/bin/env python3
"""Concurrency test for transfer_patient (issue #51, PLAN §12.1, acceptance test 8).

Fires N transfer_patient calls at the same moment, all with the same
expected_version and each with its own client_request_id, as a signed-in
nurse. The database must accept exactly one and refuse the rest with PT409,
and the patient's location history must grow by exactly one row.

Uses only the public anon key and a nurse account: the same path the app
takes, RLS and role checks included. Never the service_role key.
SIMULATION ONLY: run it against fictional data.

Configuration (env or tools/concurrency_test/.env.local, git-ignored):
  SUPABASE_URL        https://<ref>.supabase.co
  SUPABASE_ANON_KEY   publishable / anon key
  NURSE_EMAIL         default nurse1@wardline.test
  NURSE_PASSWORD      the nurse's password (never commit it)

Python 3.10+, standard library only.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import threading
import time
import urllib.error
import urllib.request
import uuid
from concurrent.futures import ThreadPoolExecutor
from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
from pathlib import Path
from typing import Callable

HERE = Path(__file__).resolve().parent


# ------------------------------------------------------------------ HTTP


class ApiError(Exception):
    def __init__(self, status: int, body: dict | str):
        self.status = status
        self.body = body
        code = body.get("code") if isinstance(body, dict) else None
        self.code: str | None = code
        super().__init__(f"HTTP {status} {code or ''} {body}")


class Supabase:
    """Minimal PostgREST + GoTrue client (anon key + user JWT)."""

    def __init__(self, url: str, anon_key: str, timeout: float = 30):
        self.url = url.rstrip("/")
        self.anon_key = anon_key
        self.token: str | None = None
        self.timeout = timeout

    def _request(self, method: str, path: str, body: object = None) -> object:
        headers = {
            "apikey": self.anon_key,
            "Authorization": f"Bearer {self.token or self.anon_key}",
            "Content-Type": "application/json",
            "Accept": "application/json",
        }
        data = None if body is None else json.dumps(body).encode()
        req = urllib.request.Request(
            self.url + path, data=data, method=method, headers=headers
        )
        try:
            with urllib.request.urlopen(req, timeout=self.timeout) as res:
                raw = res.read().decode() or "null"
                return json.loads(raw)
        except urllib.error.HTTPError as e:
            raw = e.read().decode()
            try:
                parsed: dict | str = json.loads(raw)
            except ValueError:
                parsed = raw
            raise ApiError(e.code, parsed) from None

    def sign_in(self, email: str, password: str) -> str:
        res = self._request(
            "POST",
            "/auth/v1/token?grant_type=password",
            {"email": email, "password": password},
        )
        assert isinstance(res, dict)
        self.token = res["access_token"]
        return res["user"]["id"]

    def select(self, table: str, query: str) -> list[dict]:
        res = self._request("GET", f"/rest/v1/{table}?{query}")
        assert isinstance(res, list)
        return res

    def count(self, table: str, query: str) -> int:
        return len(self.select(table, f"select=event_id&{query}"))

    def rpc(self, fn: str, params: dict) -> object:
        return self._request("POST", f"/rest/v1/rpc/{fn}", params)


# ----------------------------------------------------------------- core


@dataclass
class Outcome:
    index: int
    request_id: str
    to: str
    ok: bool
    code: str | None
    status: int | None
    millis: int


@dataclass
class RoundResult:
    round: int
    patient_code: str
    calls: int
    expected_version: int
    successes: int
    conflicts: int
    other: list[dict] = field(default_factory=list)
    history_before: int = 0
    history_after: int = 0
    version_after: int = 0
    winner_to: str | None = None
    duration_ms: int = 0

    @property
    def passed(self) -> bool:
        return (
            self.successes == 1
            and self.conflicts == self.calls - 1
            and not self.other
            and self.history_after == self.history_before + 1
            and self.version_after == self.expected_version + 1
        )


RpcCall = Callable[[dict], object]


def fire_parallel(
    call: RpcCall,
    patient_id: str,
    expected_version: int,
    destinations: list[str],
    calls: int,
) -> list[Outcome]:
    """Runs [calls] transfer_patient calls released together by a barrier."""
    barrier = threading.Barrier(calls)

    def one(i: int) -> Outcome:
        request_id = str(uuid.uuid4())
        to = destinations[i % len(destinations)]
        params = {
            "p_patient_id": patient_id,
            "p_to": to,
            "p_expected_version": expected_version,
            "p_request_id": request_id,
            "p_identified_by": "Search",
        }
        barrier.wait()
        start = time.perf_counter()
        try:
            call(params)
            ok, code, status = True, None, 200
        except ApiError as e:
            ok, code, status = False, e.code, e.status
        except Exception as e:  # network errors count as "other"
            ok, code, status = False, type(e).__name__, None
        millis = int((time.perf_counter() - start) * 1000)
        return Outcome(i, request_id, to, ok, code, status, millis)

    with ThreadPoolExecutor(max_workers=calls) as pool:
        return list(pool.map(one, range(calls)))


def run_round(
    db: Supabase,
    round_no: int,
    patient: dict,
    locations: list[str],
    calls: int,
    log: Callable[[str], None],
) -> RoundResult:
    pid = patient["id"]
    fresh = db.select("patients", f"select=version,current_location&id=eq.{pid}")[0]
    version, here = fresh["version"], fresh["current_location"]
    destinations = [code for code in locations if code != here]
    before = db.count("location_history", f"patient_id=eq.{pid}")

    start = time.perf_counter()
    outcomes = fire_parallel(
        lambda p: db.rpc("transfer_patient", p), pid, version, destinations, calls
    )
    duration = int((time.perf_counter() - start) * 1000)

    after_row = db.select("patients", f"select=version,current_location&id=eq.{pid}")[0]
    result = RoundResult(
        round=round_no,
        patient_code=patient["patient_code"],
        calls=calls,
        expected_version=version,
        successes=sum(o.ok for o in outcomes),
        conflicts=sum(o.code == "PT409" for o in outcomes),
        other=[asdict(o) for o in outcomes if not o.ok and o.code != "PT409"],
        history_before=before,
        history_after=db.count("location_history", f"patient_id=eq.{pid}"),
        version_after=after_row["version"],
        winner_to=next((o.to for o in outcomes if o.ok), None),
        duration_ms=duration,
    )
    log(
        f"round {round_no}: {result.successes} success, {result.conflicts} × PT409, "
        f"{len(result.other)} other · history {before} → {result.history_after} · "
        f"version {version} → {result.version_after} · {here} → {result.winner_to} · "
        f"{duration} ms · {'PASS' if result.passed else 'FAIL'}"
    )
    for o in result.other:
        log(f"  unexpected: {o}")
    return result


def load_env_file(path: Path) -> None:
    if not path.exists():
        return
    for line in path.read_text().splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        os.environ.setdefault(key.strip(), value.strip().strip('"').strip("'"))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--calls", type=int, default=50, help="parallel calls per round (default 50)")
    parser.add_argument("--rounds", type=int, default=1, help="how many rounds (default 1)")
    parser.add_argument("--patient", help="patient code HPT-XXXXXXXX (default: first patient not discharged)")
    parser.add_argument("--log", type=Path, help="write a JSON report here (for TESTING.md)")
    args = parser.parse_args(argv)
    if args.calls < 2:
        parser.error("--calls must be at least 2")

    load_env_file(HERE / ".env.local")
    url = os.environ.get("SUPABASE_URL")
    anon = os.environ.get("SUPABASE_ANON_KEY")
    email = os.environ.get("NURSE_EMAIL", "nurse1@wardline.test")
    password = os.environ.get("NURSE_PASSWORD")
    missing = [k for k, v in {"SUPABASE_URL": url, "SUPABASE_ANON_KEY": anon, "NURSE_PASSWORD": password}.items() if not v]
    if missing:
        print(f"Missing {', '.join(missing)} (env or tools/concurrency_test/.env.local)", file=sys.stderr)
        return 2

    def log(msg: str) -> None:
        print(msg, flush=True)

    db = Supabase(url, anon)
    db.sign_in(email, password)
    log(f"signed in as {email} · {url}")

    query = "select=id,patient_code,status&order=patient_code&limit=1"
    query += f"&patient_code=eq.{args.patient}" if args.patient else "&status=neq.discharged"
    patients = db.select("patients", query)
    if not patients:
        print("No patient found (is the hospital seeded? #19)", file=sys.stderr)
        return 2
    locations = [r["id"] for r in db.select("locations", "select=id&order=id")]
    if len(locations) < 2:
        print("Need at least 2 departments", file=sys.stderr)
        return 2

    log(f"patient {patients[0]['patient_code']} · {args.calls} parallel calls × {args.rounds} round(s)")
    results = [
        run_round(db, r + 1, patients[0], locations, args.calls, log)
        for r in range(args.rounds)
    ]
    passed = all(r.passed for r in results)
    log(f"RESULT: {sum(r.passed for r in results)}/{len(results)} rounds passed · {'PASS' if passed else 'FAIL'}")

    if args.log:
        report = {
            "test": "transfer_patient concurrency (acceptance test 8)",
            "at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
            "target": url,
            "calls": args.calls,
            "passed": passed,
            "rounds": [asdict(r) | {"passed": r.passed} for r in results],
        }
        args.log.write_text(json.dumps(report, indent=2) + "\n")
        log(f"report: {args.log}")
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())
