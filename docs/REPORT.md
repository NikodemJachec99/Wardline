# Wardline: raport końcowy (szkic)

> SIMULATION ONLY: wszystkie dane są fikcyjne. Szkic: sekcja wyników testów czeka na przejście 8 testów na telefonach (#52, #53).

Wymagania raportu: [PLAN.md §18](PLAN.md#18-dokumentacja-do-oddania-deliverables). Każda sekcja ma krótkie streszczenie i link do pełnego dokumentu.

## 1. Architektura

Flutter (iOS + Android) rozmawia bezpośrednio z Supabase: Postgres, Auth, Realtime. Nie ma własnego serwera. Aplikacja ma trzy warstwy:

- **UI**: ekrany i komponenty `Wl*` na tokenach `WlTokens`.
- **Stan**: Riverpod.
- **Dane**: `SupabaseHospitalRepository`, czyli odczyt pod RLS, zapis tylko przez RPC, Realtime i cache Drift.

Szczegóły: [ARCHITECTURE.md](ARCHITECTURE.md), backend od zera: [BACKEND.md](BACKEND.md).

## 2. Format identyfikatora

Pacjent ma identyfikator `HPT-XXXXXXXX`: 8 znaków z alfabetu Crockford Base32 (bez I, L, O, U). Ten sam zapisuje się na opasce NFC (NTAG213, rekord NDEF Text) i w kodzie QR, a jeden parser obsługuje oba źródła. Skan tylko otwiera kartę pacjenta, nigdy niczego nie zapisuje. Szczegóły: [ID_FORMAT.md](ID_FORMAT.md), generator opasek: `tools/generate_tags`.

## 3. Uprawnienia

Role to pielęgniarka, lekarz i admin, a pilnuje ich backend.

- **RLS domyślnie zamknięte**: zalogowani czytają, nikt nie pisze bezpośrednio do tabel.
- **Zapisy przez RPC**: wszystkie idą przez funkcje `SECURITY DEFINER` (`transfer_patient`, `set_patient_status`, `set_staff_role`), które same sprawdzają rolę.
- **UI tylko ukrywa**: aplikacja nie renderuje akcji spoza roli, ale to wygoda, a nie zabezpieczenie.
- **Dowód**: wywołania z pominięciem aplikacji (curl na REST i RPC) zwracają `42501` albo `PT403`. Pokrywają to testy pgTAP w CI.

Szczegóły: [PERMISSIONS.md](PERMISSIONS.md).

## 4. Współbieżność i offline

**Współbieżność**

- **Wersja wiersza**: każdy pacjent ma `version`. RPC przyjmuje wersję, którą widział klient, i odrzuca zapis na nieaktualnej z błędem `PT409`. Aplikacja pokazuje wtedy ekran konfliktu, bez automatycznego ponawiania.
- **Idempotencja**: każde żądanie ma `client_request_id`. Po timeoucie aplikacja ponawia z tym samym ID, więc zapis nie może się zdublować.
- **Test**: skrypt `tools/concurrency_test` puszcza N równoległych transferów. Wynik to dokładnie 1 sukces, N−1 × `PT409` i jeden nowy wiersz historii.

**Offline**

- **Wykrywanie**: aplikacja przechodzi w offline od razu, gdy padnie sieć urządzenia albo kanał Realtime. Wraca do „live” dopiero po udanym odświeżeniu danych, więc portal logowania w Wi-Fi nie udaje połączenia.
- **Tylko odczyt**: offline aplikacja pokazuje ostatni stan z cache Drift, także po restarcie, z czasem synchronizacji. Akcje są zastąpione komunikatem „Changes need a connection”.

Szczegóły: [OFFLINE_AND_CONFLICTS.md](OFFLINE_AND_CONFLICTS.md).

## 5. Wyzwania

| Problem | Co zrobiliśmy |
|---|---|
| NFC na iPhonie wymaga płatnego konta Apple Developer (uprawnienie NFC Tag Reading) | Na darmowym Apple ID usuwamy uprawnienie lokalnie i testujemy QR; NFC testujemy na Androidzie i na iPhonie z kontem płatnym ([BACKEND.md](BACKEND.md)) |
| Dwie osoby przenoszą tego samego pacjenta w tej samej sekundzie | Wersja wiersza + `PT409` + ekran konfliktu; zweryfikowane skryptem równoległym (#108) |
| Słaby zasięg w szpitalu: timeout nie mówi, czy zapis przeszedł | Ponowienie z tym samym `client_request_id`; serwer zwraca wynik pierwszego zapisu zamiast robić drugi |
| „Jest Wi-Fi” nie znaczy „jest połączenie” (portal logowania) | Online dopiero po udanym pobraniu danych, nie po zmianie interfejsu sieci (#49) |
| Historia musi być wiarygodna | Tabele historii tylko do dopisywania, także dla właściciela bazy i `service_role` (#101) |
| Zmiana roli musi zadziałać od razu, nie przy następnym logowaniu | `set_staff_role` kasuje sesje użytkownika, a aplikacja wylogowuje go, gdy Realtime pokaże zmianę jego profilu (#110) |
| Spójny wygląd przy czterech osobach w zespole | Design system jako źródło prawdy (`design/`, `WlTokens`) i obowiązkowy skill dla każdej pracy z UI |

## 6. Wyniki testów

Do uzupełnienia po #52/#53: urządzenia, wersje systemu, wynik 8 testów akceptacyjnych, znane ograniczenia. Szablon i kroki: [TESTING.md](TESTING.md).

## 7. Wkład indywidualny

Funkcja end-to-end każdej osoby i lista PR-ów: [CONTRIBUTIONS.md](CONTRIBUTIONS.md).
