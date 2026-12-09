# Backend (Supabase)

> Źródło: [PLAN.md](PLAN.md#5-model-danych-i-backend-sql-gotowy-do-migracji).

## Od zera do działającego projektu

1. Zainstaluj Docker (Docker Desktop musi być **uruchomiony**) i Supabase CLI 3.0.0 jako polecenie `supabase`:
   - macOS: `brew install supabase/tap/supabase`
   - Windows: `scoop bucket add supabase https://github.com/supabase/scoop-bucket.git` i `scoop install supabase`
   - bez instalacji: `npx supabase@3.0.0 <komenda>` działa dla kroków 2, 3 i 6, ale `seed_accounts.sh` woła `supabase status` i wtedy nie znajdzie adresu. Podaj mu `SUPABASE_URL` i `SUPABASE_SERVICE_ROLE_KEY` (`API_URL` i `SERVICE_ROLE_KEY` z `npx supabase@3.0.0 status -o env`).
2. `supabase start` w katalogu głównym repo. Pierwszy start pobiera obrazy (kilka minut), potem sam wgrywa migracje i `seed.sql`.
3. `supabase db reset` tylko wtedy, gdy chcesz zacząć od czystej bazy (migracje + `seed.sql` od nowa). Zaraz po pierwszym `supabase start` niepotrzebny.
4. Hasła kont testowych (#18): `bash tools/seed_accounts/seed_accounts.sh` (niżej). Bez tego konta z seeda istnieją, ale nie da się na nie zalogować. Windows: z **Git Bash**, potrzebny `jq`; do czasu #113 skrypt pada tam z `curl: (22) ... 400`.
5. `app/.env.json`: `SUPABASE_URL` = `http://127.0.0.1:54321`, `SUPABASE_ANON_KEY` = `ANON_KEY` z `supabase status`. `service_role` nigdy nie trafia do aplikacji.
   - Android (telefon na kablu albo emulator): `adb reverse tcp:54321 tcp:54321`, bo `127.0.0.1` na telefonie to telefon, nie komputer. Po każdym odłączeniu kabla jeszcze raz, inaczej aplikacja pokazuje offline.
   - iPhone: najprościej projekt w chmurze (README → "Testing on phones").
6. `supabase test db` (pgTAP z `supabase/tests/`).

Nowy projekt w chmurze od zera (np. drugi zespół albo projekt „demo”):

1. Panel Supabase → New project (region `eu-west-2`). Zapisz `ref`.
2. `supabase link --project-ref <ref>`, potem `supabase db push --include-seed` (migracje `0001`–`0005` + `seed.sql`; Realtime włączają migracje `0004` i `0005`).
3. Konta: `SUPABASE_URL` i `SUPABASE_SERVICE_ROLE_KEY` z panelu do `tools/seed_accounts/.env.local`, `bash tools/seed_accounts/seed_accounts.sh` (ustawia hasła kontom z seeda).
4. Aplikacja: URL i klucz publishable do `app/.env.json`; dla release'u te same dwie wartości jako repository variables (`SUPABASE_URL`, `SUPABASE_ANON_KEY`).
5. Sprawdzenie: `bash tools/bypass_ui_test/bypass_ui.sh` (5 × PASS) i `python3 tools/concurrency_test/concurrency_test.py --rounds 3`.

## Migracje

| Plik | Co | Issue |
|---|---|---|
| `0001_schema.sql` | enumy, `locations`, `profiles`, `patients`, `location_history`, `status_history`, indeksy, `current_user_role()`, **RLS włączony bez polityk** (domyślnie wszystko zablokowane) | #14, #17 |
| `0002_rls.sql` | read policies for `authenticated` on all 5 tables, all grants revoked from `anon`, write grants revoked from `authenticated` (PLAN §5.2). Append-only history: UPDATE/DELETE/TRUNCATE on both history tables fail with `PT403` for everyone, incl. the owner and `service_role` (#28) | #27, #28 |
| `0003_rpc.sql` | `transfer_patient`, `set_patient_status` (PLAN §5.3) | #29, #30 |
| `0004_realtime.sql` | `patients`, `location_history`, `status_history` w publikacji `supabase_realtime` (PLAN §5.4). Realtime stosuje polityki SELECT z `0002` | #42 |
| `0005_admin_roles.sql` | RPC `set_staff_role` (tylko admin, nie własna rola, kończy sesje osoby) + `profiles` w Realtime. Zamiast Edge Function z PLAN 9.3: ta sama gwarancja, bez klucza `service_role`, testowane pgTAP | PLAN 9.3 |
| `0006_service_role_grants.sql` | granty tabel dla `service_role`. Nowe projekty Supabase ich nie dają domyślnie i wtedy `seed_accounts.sh` dostaje 403. Tam, gdzie granty już są, nic nie zmienia | #18 |
| `0007_create_patient.sql` | RPC `create_patient` (Nurse i Doctor, Admin PT403): nowy pacjent jako admitted, kod HPT od serwera albo ze zeskanowanej karty (`CODE_TAKEN`), idempotentne po `client_request_id`, wpis przyjęcia w obu historiach. Potem aplikacja zapisuje kod na pusty tag NFC albo pokazuje QR | PLAN 9.4 |

RLS is on since `0001`. With `0002_rls.sql`, signed-in staff (`authenticated`) read all 5 tables and write nothing directly: a REST `PATCH /rest/v1/patients` fails with `permission denied` (42501). `anon` has no privileges at all. Writes go only through the `SECURITY DEFINER` RPCs in `0003`. Tests: `supabase/tests/0002_rls_test.sql`.

## Projekt w chmurze

Supabase, organizacja zespołu, projekt **Wardline**:

- ref: `fqbyyrsmmhyvlakacioj`, region `eu-west-2`
- URL: `https://fqbyyrsmmhyvlakacioj.supabase.co`
- Klucz `anon` (publishable) bierzecie z panelu (Project Settings › API) do `app/.env.json`. `service_role` nigdy do aplikacji ani do repo.

Wgrane wszystkie: `0001`–`0005` (wersje w historii migracji = numery plików). Nowe migracje po merge'u:

```bash
supabase link --project-ref fqbyyrsmmhyvlakacioj
supabase db push
```

Konta testowe w chmurze: `SUPABASE_URL` i `SUPABASE_SERVICE_ROLE_KEY` z panelu w `tools/seed_accounts/.env.local`, potem `bash tools/seed_accounts/seed_accounts.sh`.

### Aplikacja na Supabase (#16, #17, #42)

`app/.env.json` z `SUPABASE_URL` i kluczem publishable/anon → `flutter run --dart-define-from-file=.env.json` startuje na Supabase. Bez tego pliku aplikacja działa na danych demo (`assets/demo/sample-data.json`).

- Logowanie: Supabase Auth (e-mail + hasło), potem wiersz z `profiles`. Konto bez profilu = brak dostępu. Sesja wraca po restarcie aplikacji.
- Odczyt: 5 tabel po zalogowaniu (RLS), historia: ostatnie 1000 wpisów każdej tabeli.
- Zapis: tylko RPC. `PT409` → refetch i ekran konfliktu z ostatnim zdarzeniem, bez retry. Brak odpowiedzi w 10 s → `TimeoutFailure` z tym samym `client_request_id` ("Check status").
- Realtime: zmiana w `patients` / historii / `profiles` → refetch (debounce 250 ms). Zmieniona własna rola → wylogowanie.
- Offline (#49): sieć urządzenia (`connectivity_plus`) i kanał Realtime. Utrata którejkolwiek = offline od razu (nie czekamy na heartbeat kanału). Powrót = pełny refetch, a „live” dopiero po odpowiedzi serwera (interfejs w górze nie oznacza internetu, np. hotelowe Wi-Fi). Offline zapisy są zastąpione „Changes need a connection”, nic nie trafia do kolejki. Zerwany kanał = offline; po powrocie pełny refetch.
- Cache offline (#48): każdy udany fetch ląduje w Drift (`wardline_cache.sqlite`, tabele `cached_*` z JSON-em wiersza + `sync_meta` z czasem synchronizacji). Bez sieci i bez danych w pamięci (np. start aplikacji w piwnicy) repozytorium czyta cache: baner offline, „Showing data from 10:42”, zapisy zablokowane. Brak cache → ekran logowania / „Connect to load”. Wylogowanie czyści cache. Nic nie jest kolejkowane (kolejka to #67, za flagą).
- Kod: `app/lib/data/supabase/`, `app/lib/data/auth/`, `app/lib/data/cache/` (po zmianie tabel: `dart run build_runner build`, wygenerowany `.g.dart` jest w repo). Testy: `app/test/data/supabase_*_test.dart`, `app/test/data/hospital_cache_test.dart`.

### Kontrakt RPC

Jedyne ścieżki zapisu. Obie są `SECURITY DEFINER`, wykonywalne tylko przez `authenticated` (nie `anon`). Czas i autor pochodzą z serwera (`now()`, `auth.uid()`).

```sql
transfer_patient(p_patient_id uuid, p_to text, p_expected_version int,
                 p_request_id uuid, p_identified_by text default null)   -- tylko nurse
set_patient_status(p_patient_id uuid, p_status patient_status, p_expected_version int,
                   p_request_id uuid, p_reason text default null)        -- tylko doctor
set_staff_role(p_user_id uuid, p_role user_role)                     -- tylko admin (0005)
```

`set_staff_role`: `PT403` nie admin, `PT422` własna rola, `PT404` nieznana osoba. Ta sama rola drugi raz = no-op. Prawdziwa zmiana usuwa sesje osoby (`auth.sessions`), aplikacja tej osoby wylogowuje się od razu po sygnale Realtime.

| Kod | Kiedy |
|---|---|
| `PT401` | brak sesji (`auth.uid()` null) |
| `PT403` | zła rola (nurse dla transferu, doctor dla statusu) |
| `PT404` | nieznany pacjent |
| `PT409` | `p_expected_version` nieaktualna; `detail` = JSON `{current_location, status, version}`. Klient pokazuje ekran konfliktu, **bez auto-retry**. |
| `PT422` | zły / ten sam oddział, ten sam status, wypis bez powodu, brak `p_request_id`, request id użyte dla innego pacjenta |

Ten sam `p_request_id` zwraca to samo zdarzenie (podwójny tap, "Check status" po timeoucie). `version` jest wspólna dla lokalizacji i statusu (decyzja z PLAN §5.3).

## Konta testowe (#18)

`tools/seed_accounts/seed_accounts.sh` tworzy przez Admin API pięć fikcyjnych kont z profilami:

| Login | Osoba | Rola | Oddział |
|---|---|---|---|
| `nurse1@wardline.test` | Anna Nowak | nurse | INT |
| `nurse2@wardline.test` | Marek Kowal | nurse | ER |
| `doctor1@wardline.test` | Dr Piotr Zając | doctor | INT |
| `doctor2@wardline.test` | Dr Julia Wróbel | doctor | CAR |
| `admin@wardline.test` | Katarzyna Wilk | admin | — |

```bash
cat > tools/seed_accounts/.env.local <<'ENV'
WARDLINE_PASSWORD=wymysl-wlasne-haslo
ENV
bash tools/seed_accounts/seed_accounts.sh
```

- URL i klucz `service_role` skrypt bierze z `supabase status` (lokalnie) albo z `SUPABASE_URL` / `SUPABASE_SERVICE_ROLE_KEY`.
- Hasła i klucz tylko w `.env.local` albo w zmiennych środowiskowych. `.env.*` jest w `.gitignore`. **Nigdy w repo.**
- Można puszczać wielokrotnie: istniejące konto dostaje nowe hasło i zaktualizowany profil.
- Windows: uruchamiaj z **Git Bash**, nie przez `bash` w PowerShellu (to WSL). Potrzebny `jq` (`winget install jqlang.jq`). JSON idzie do curla przez stdin, bo natywny curl na Windows psuje w argumentach polskie znaki i "–".
- 403 na `locations` / `profiles` = projekt bez grantów dla `service_role`: wgraj `0006_service_role_grants.sql`.
- Rolę nadaje ten skrypt (service role) albo admin w aplikacji przez `set_staff_role` (0005). Bezpośredni UPDATE na `profiles` nie przejdzie (`0002_rls.sql`).

**Chmura, hasła do testów na telefonach:** decyzją zespołu (9 grudnia 2026) wszystkie pięć kont ma wspólne hasło z README ("Testing on phones"), bo repo jest publiczne i to tylko konta testowe na fikcyjnych danych. Zmiana hasła wszystkim (SQL Editor w panelu albo MCP):

```sql
update auth.users
   set encrypted_password = extensions.crypt('NOWE-HASLO', extensions.gen_salt('bf', 10))
 where email like '%@wardline.test';
```
- `home_location` ustawia się tylko wtedy, gdy oddział już istnieje (seed oddziałów to #19).
- Po `supabase db reset` te same konta już są (zakłada je `seed.sql`, bez hasła). Skrypt je znajduje i tylko ustawia hasło i profil.

## Dane testowe: `supabase/seed.sql` (#19)

`supabase db reset` wczytuje go po migracjach (`config.toml` → `[db.seed]`). Same dane, bez schematu, RLS i grantów. **Tylko fikcyjne dane.**

- 12 oddziałów na 3 piętrach z geometrią mapy (`map_*`) z `design/handoff/sample-data.json` (`map.d` → `map_h`).
- 30 pacjentów z kodami `HPT-XXXXXXXX` (pierwsze 12 to pacjenci z designu, np. Jan Kowalczyk ER → RAD → INT → LAB).
- Historia każdego pacjenta: przyjęcie (`from_location = null`, status `null → admitted`), potem transfery i zmiany statusu. Czasy liczone od `now()`, więc dashboard i analityka zawsze mają dane z dzisiaj. `version` = 1 + liczba zmian.
- Autorzy historii to pięć kont z tabeli wyżej. Seed zakłada je bez hasła; hasła ustawia `seed_accounts.sh`.
- Można puścić drugi raz: istniejące oddziały, konta i pacjenci zostają, a pacjent, który już jest, nie dostaje nowej historii.
- Testy pgTAP zaczynają od pustych tabel (każdy plik czyści je na starcie, rollback na końcu przywraca seed).
- W chmurze `db push` nie wgrywa seeda. Jednorazowo: `supabase db push --include-seed` albo `psql "$DB_URL" -f supabase/seed.sql`.

## iOS: NFC entitlement (issue #11)

Co już jest w repo:

- `app/ios/Runner/Runner.entitlements` z `com.apple.developer.nfc.readersession.formats` = `TAG` (NTAG213 przez sesję tagów `nfc_manager`).
- `CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements` w Debug, Release i Profile targetu Runner (`project.pbxproj`).
- `Info.plist`: `NFCReaderUsageDescription`, `NSCameraUsageDescription` i `com.apple.developer.nfc.readersession.iso7816.select-identifiers` (`D2760000850101`, aplikacja NDEF). CoreNFC wymaga tego klucza przy sesji ISO 14443.

Czego nie da się zrobić z repo (jednorazowo, na Macu):

1. `open app/ios/Runner.xcworkspace`.
2. Target **Runner** → **Signing & Capabilities** → wybierz **Team**.
3. Sprawdź, czy na liście jest capability **Near Field Communication Tag Reading** (Xcode wczyta ją z `Runner.entitlements`). Jeśli Xcode pokazuje błąd "Personal development teams do not support the Near Field Communication Tag Reading capability", to konto jest darmowe (Personal Team) i **NFC na iPhonie nie zadziała**. Potrzebne płatne Apple Developer Program (99 USD/rok) albo konto zespołu uczelni.
4. Nie commituj `DEVELOPMENT_TEAM` z prywatnego konta, jeśli zespół buduje z różnych kont. Ustaw go lokalnie w Xcode.
5. Wpisz poniżej, z jakiego konta podpisujemy build.
6. Test na fizycznym iPhonie (XS lub nowszy): Scan → **Start scanning** → przyłóż tag → ID na ekranie.

**Konto do podpisu (9 grudnia 2026):** zespół nie ma płatnego Apple Developer Program. Na iPhonie z Personal Team działa wszystko poza NFC (QR tak). Testy NFC robimy na Androidzie. Kto dołoży płatne konto, wpisuje się tutaj.

CI buduje iOS z `--no-codesign`, więc entitlement nie psuje pipeline'u.
