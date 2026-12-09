# Architektura

Stan na 9 grudnia 2026. Źródło decyzji: [PLAN.md §4](PLAN.md#4-architektura). UI: `design/` i skill `wardline-design`.

> SIMULATION ONLY: tylko fikcyjne dane.

## Warstwy

```
Ekrany (features/<x>/presentation)
   │  ref.watch / ref.read
   ▼
Providery Riverpod (app/state/providers.dart, features/<x>/application)
   │  hospitalProvider · sessionProvider · connectivityProvider · settingsProvider
   ▼
HospitalRepository (data/hospital_repository.dart)          AuthGateway (data/auth)
   ├─ SupabaseHospitalRepository ── HospitalBackend ── Supabase (PostgREST, RPC, Realtime)
   │        └─ HospitalCache ── Drift / SQLite (offline, tylko odczyt)
   └─ DemoHospitalRepository ── assets/demo/sample-data.json (bez .env.json)
Adaptery skanu (features/scan/data): NFC (nfc_manager, NDEF Text) · QR (mobile_scanner) → PatientCode.tryParse
```

- **Ekrany nie znają Supabase.** Czytają `hospitalProvider` (aktualny `HospitalSnapshot`) i wołają metody repozytorium. Podmiana demo ↔ Supabase dzieje się w jednym miejscu: `main.dart` (`Env.isConfigured`).
- **`HospitalSnapshot`** to wszystko, co aplikacja wie w danej chwili: oddziały, personel, pacjenci, historia (najnowsze pierwsze), `syncedAt`, `lastRemoteEvent` (cudza zmiana z Realtime, do podświetlenia i toastu).
- **Mapowanie wierszy** z serwera na domenę jest w jednym miejscu: `data/supabase/hospital_rows.dart` (czyste funkcje, testowane bez serwera). Cache trzyma surowe wiersze, więc używa tego samego mapowania.
- **`HospitalBackend`** to cienka krawędź z wywołaniami klienta Supabase. Cała logika (dedup fetchy, debounce Realtime, konflikty, timeouty, cache) jest w `SupabaseHospitalRepository` i jest testowana na fałszywym backendzie (`test/data/`).

## Struktura `app/lib`

| Katalog | Co |
|---|---|
| `app/` | `app.dart` (MaterialApp.router), `router.dart` (go_router, przekierowania po roli i sesji), `shell_scaffold.dart` (5 zakładek), `state/providers.dart`, `theme.dart` |
| `core/` | `env.dart` (dart-define), `id/patient_code.dart` (parser ID), `theme/wl_tokens.dart` (tokeny designu), `widgets/wl/` (komponenty `Wl*`), `format.dart` |
| `domain/` | modele (`Patient`, `Department`, `StaffMember`, `LocationEvent`, `StatusEvent`), `failures.dart` (błędy `PTxxx` jako typy), `history_feed.dart` |
| `data/` | `hospital_repository.dart` (kontrakt), `supabase/` (backend, repozytorium, mapowanie, błędy, sieć), `cache/` (Drift), `auth/` (GoTrue), `demo/` (dane i repozytorium demo) |
| `features/<x>/` | `presentation/` (ekrany, widgety), opcjonalnie `application/` (stan ekranu) i `data/` (adaptery, np. skan) |

## Główny flow: skan → transfer → drugi telefon

```
Pielęgniarka                      Supabase                          Lekarz (drugi telefon)
  │ skan NFC / QR                    │                                   │
  │ PatientCode.tryParse             │                                   │
  │ findByCode (tylko odczyt) ──────▶│ select (RLS)                      │
  │ quick summary → wybór oddziału   │                                   │
  │ Confirm (1 client_request_id) ──▶│ rpc transfer_patient              │
  │                                  │  role? version? lock, update,     │
  │                                  │  insert location_history (1 tx)   │
  │◀── zdarzenie (sukces dopiero tu) │                                   │
  │                                  │── Realtime: patients, history ───▶│ debounce 250 ms
  │                                  │◀── pełny refetch (RLS) ───────────│
  │                                  │                                   │ podświetlenie + toast „moved by”
```

Skan **nigdy** nie zapisuje. Zapis idzie wyłącznie przez RPC (`transfer_patient`, `set_patient_status`, `set_staff_role`), a sukces UI pokazuje dopiero po odpowiedzi serwera.

## Błędy serwera → UI

`data/supabase/supabase_errors.dart` zamienia wyjątki na typy z `domain/failures.dart`; ekrany robią `switch` po typie. Teksty: `design/handoff/copy.md`.

| Kod / sytuacja | Typ | Co widzi użytkownik |
|---|---|---|
| `PT401`, `PGRST301/303` (brak / wygasła sesja) | `UnauthenticatedFailure` | „Your session has ended” → zaloguj ponownie |
| `PT403`, `42501` (zła rola, bezpośredni zapis) | `ForbiddenFailure` | „Only nurses can move patients.” / „Only doctors can change status.” (UI i tak nie pokazuje cudzych akcji) |
| `PT404` | `NotFoundFailure` | „This patient isn't registered” |
| `PT409` (+ `detail` JSON) | `ConflictFailure` | Ekran konfliktu: kto, skąd → dokąd, kiedy, „Refresh and choose again”. **Bez auto-retry.** |
| `PT422` (ten sam oddział/status, brak powodu wypisu, własna rola) | `InvalidRequestFailure(reason)` | konkretny komunikat, „Nothing was changed.” |
| Brak odpowiedzi w 10 s | `TimeoutFailure(requestId)` | „We couldn't confirm the transfer” → „Check status” z **tym samym** `client_request_id` |
| Brak sieci | `OfflineFailure` | akcja zastąpiona „Changes need a connection” |

## Stan aplikacji

- **Sesja** (`sessionProvider`): Supabase Auth → wiersz `profiles`. Konto bez profilu = brak dostępu. Zmiana własnej roli przez admina (Realtime na `profiles`) → wylogowanie.
- **Łączność** (`connectivityProvider`): sieć urządzenia (`connectivity_plus`) + kanał Realtime. Szczegóły: [OFFLINE_AND_CONFLICTS.md](OFFLINE_AND_CONFLICTS.md).
- **Uprawnienia**: egzekwuje baza (RLS + RPC, [PERMISSIONS.md](PERMISSIONS.md)). Router i ekrany tylko odzwierciedlają rolę: akcji spoza roli nie renderujemy.

## Testy

- `app/test/data/`: repozytorium Supabase na fałszywym backendzie, cache Drift na SQLite w pamięci, sesja, mapowanie.
- `app/test/features/`: ekrany i flow z `design/handoff/flows.md` na repozytorium demo (w tym zero RPC po skanie, jeden `client_request_id` przy podwójnym tapnięciu).
- `app/test/**/goldens/`: golden testy komponentów i ekranów.
- `supabase/tests/`: pgTAP (schemat, RLS, RPC, Realtime, role).
- `tools/concurrency_test`, `tools/bypass_ui_test`: testy akceptacyjne 8 i 5 na prawdziwym projekcie.
