# Offline i konflikty

Stan na 9 grudnia 2026. Źródło: [PLAN.md §6](PLAN.md#6-offline-cache-i-konflikty-offline_and_conflictsmd). Kod: `app/lib/data/supabase/supabase_hospital_repository.dart`, `app/lib/data/cache/`, `app/lib/app/state/providers.dart` (`ConnectivityController`).

Zasada: **offline = tylko odczyt.** Nic nie trafia do cichej kolejki. Zapis liczy się dopiero wtedy, gdy serwer odpowiedział.

## Kiedy jesteśmy offline

Dwa źródła, utrata dowolnego = offline od razu:

1. **Sieć urządzenia** (`connectivity_plus`): brak interfejsu (tryb samolotowy, brak Wi-Fi i danych). Nie czekamy na heartbeat kanału Realtime, który zauważa zerwanie dopiero po kilkudziesięciu sekundach.
2. **Kanał Realtime**: zerwany albo nie dołączył.

Powrót to zawsze **pełny refetch** (Realtime nie odtwarza zdarzeń z przerwy). Stan „live” i baner „Back online” pojawiają się dopiero po odpowiedzi serwera. Sam interfejs w górze nie oznacza internetu (np. hotelowe Wi-Fi z logowaniem). Nieudany refetch = dalej offline.

## Cache (Drift)

- Każdy udany fetch zapisuje komplet danych do `wardline_cache.sqlite`: tabele `cached_locations`, `cached_profiles`, `cached_patients`, `cached_location_history`, `cached_status_history` (JSON wiersza z serwera) i `sync_meta` (czas synchronizacji). Zapis to jedna transakcja, więc cache jest zawsze spójnym zdjęciem.
- Cache czytamy tylko wtedy, gdy nie ma sieci i w pamięci nie ma danych, czyli przy starcie aplikacji offline. Jeśli dane już są w pamięci, zostają na ekranie.
- Zapisana sesja + offline + cache → użytkownik wchodzi do aplikacji w trybie tylko do odczytu.
- Pierwszy prawdziwy fetch po cache nie jest traktowany jako „news”: nie pokazujemy toastu o ruchach z czasu, gdy telefon był offline.
- Wylogowanie czyści cache.

| Sytuacja | Co widać |
|---|---|
| Offline, są dane (pamięć albo cache) | `WlOfflineBanner`: „You're offline · Showing data from 10:42. It may be out of date.”, `WlCacheBadge` na listach i profilu |
| Offline, brak cache, zapisana sesja | ekran logowania; przy próbie: „You're offline · Signing in needs a connection.” |
| Offline, pacjent nie był pobrany | „Connect to load” / „This patient hasn't been loaded on this device yet. Connect to the internet to open the record.” |
| Powrót sieci | refetch → „Back online · synced 10:47” na 3 s, etykiety cache znikają |

## Blokada zapisów

Offline przycisk „Transfer patient”, „Change status” i „Save role” jest **zastąpiony** notatką „Changes need a connection”. Nie wyszarzamy go, bo wyszarzenie wyglądałoby jak brak uprawnień. Jeśli sieć padnie w trakcie zapisu, RPC kończy się `OfflineFailure` i użytkownik wraca do ekranu potwierdzenia, a nic nie zostaje zapisane.

Testy widgetów: `app/test/features/transfer/transfer_flow_test.dart`, `status/status_flow_test.dart`, `patients/patient_profile_screen_test.dart`.

## Idempotencja: podwójny tap i timeout

- **Jedna intencja = jeden `client_request_id`** (UUID generowany przy otwarciu ekranu potwierdzenia). Przycisk od pierwszego tapnięcia pokazuje spinner i ignoruje kolejne.
- Serwer (`transfer_patient`, `set_patient_status`) dla znanego `client_request_id` zwraca to samo zdarzenie zamiast robić drugi zapis.
- **Timeout** (10 s bez odpowiedzi): „We couldn't confirm the transfer”. Przycisk „Check status” wysyła **ten sam** `client_request_id`. Jeśli pierwszy zapis doszedł, dostajemy jego zdarzenie; jeśli nie, transfer wykona się dokładnie raz.

## Konflikty (`PT409`)

- Każdy zapis niesie `expected_version` z ekranu. Serwer trzyma blokadę wiersza (`select … for update`) i porównuje wersję. Inna wersja → `PT409` z `detail` (`current_location`, `status`, `version`).
- Aplikacja robi refetch i pokazuje ekran konfliktu „Patient was already moved” z ostatnim zdarzeniem (kto, skąd → dokąd, kiedy), „Your change wasn't saved.” i „Refresh and choose again”. **Nigdy nie ponawia automatycznie.**
- Test współbieżności: `tools/concurrency_test` (50 równoległych wywołań → 1 sukces, 49 × `PT409`, historia +1).

### Decyzja: wspólna `version` dla lokalizacji i statusu

`patients.version` rośnie przy **każdej** zmianie: transferze i zmianie statusu.

- **Dlaczego:** lekarz zmieniający status na „Ready for discharge” podejmuje decyzję na podstawie tego, gdzie pacjent jest. Jeśli w tym czasie pielęgniarka przeniosła go na OIOM, lekarz powinien to zobaczyć, zanim zapis przejdzie. Osobne wersje by to przepuściły.
- **Koszt:** równoległy transfer i zmiana statusu tego samego pacjenta dają konflikt, choć dotyczą innych pól. Przy kilku osobach na oddziale zdarza się to rzadko, a ekran konfliktu wyjaśnia sytuację i pozwala ponowić jednym tapnięciem.
- **Gdzie:** `0003_rpc.sql`, PLAN §5.3.

## Rozszerzenie: kolejka offline (#67, za flagą, domyślnie wyłączona)

Plan w PLAN §6.2: jawna tabela `outbox`, widoczny znaczek „Oczekuje na synchronizację”, wysyłka po kolei z tym samym `client_request_id`, `PT409` z kolejki trafia do „Konflikty do rozwiązania”. Na demo core flaga jest wyłączona.
