# Wkład członków zespołu

Stan na 9 grudnia 2026, na podstawie zmergowanych PR-ów do `main`. Źródło wymagań: [PLAN.md §18](PLAN.md#18-dokumentacja-do-oddania-deliverables). Pełna lista PR-ów jest na GitHubie (filtr `is:pr is:merged author:<login>`).

> SIMULATION ONLY: wszystkie dane w projekcie są fikcyjne.

## Podsumowanie

| Osoba | Obszar | Funkcja end-to-end | Zmergowane PR |
|---|---|---|---|
| Nikodem Jachec (@NikodemJachec99) | Core: backend (schemat, RLS, RPC), aplikacja na Supabase, NFC/QR, transfer i status, realtime, offline, admin, CI, design system w kodzie | **Transfer pacjenta**: skan opaski (NFC/QR) → wybór oddziału → `transfer_patient` (rola, wersja, idempotencja, jedna transakcja) → zmiana widoczna na żywo na drugim telefonie, z ekranem konfliktu `PT409` i trybem offline | 23 |
| Szymon Kunysz (@szymonkunysz11) | Dashboard i historia, testy bazy (pgTAP), append-only historii, narzędzie do tagów, dokumentacja testów, demo i uprawnień | **Dashboard na żywo**: KPI liczone od starej do nowej wartości, feed zdarzeń wsuwany na żywo, wykres obłożenia z podsumowaniem dla czytnika ekranu, oś czasu pacjenta po czasie serwera; plus dowód „bypass UI” (curl + pgTAP) | 12 |
| Michał (@Foreist13) | Motyw i tokeny designu, dane testowe szpitala | **Dane szpitala**: seed 12 oddziałów z geometrią mapy, 30 fikcyjnych pacjentów z pełną historią przyjęć, transferów i statusów, spójny z wersjami i testami pgTAP | 2 |

Dependabot: 5 PR-ów z aktualizacjami zależności i akcji CI.

## Nikodem Jachec

| PR | Co |
|---|---|
| #1 | Repozytorium, CI (analyze, testy, APK, iOS, pgTAP), struktura projektu |
| #68, #73, #74 | Eksport designu (canvas, handoff) i obowiązkowy skill `wardline-design` |
| #70, #78 | `WlTokens` i komponenty `Wl*`, nawigacja dolna |
| #75 | Parser `HPT-XXXXXXXX` wspólny dla NFC i QR |
| #77 | Odczyt opasek NFC (NDEF Text) na iOS i Androidzie |
| #79–#86 | Wszystkie ekrany: pacjenci, skan, transfer i status, mapa, historia, logowanie, profil, dashboard, powiadomienia, admin, tryb demo |
| #88, #93 | Schemat, RPC `transfer_patient` / `set_patient_status`, RLS domyślnie zamknięte, projekt w chmurze |
| #105 | Aplikacja na Supabase: repozytorium, Auth, Realtime, mapowanie błędów `PTxxx` |
| #108 | Test współbieżności (test akceptacyjny 8) |
| #110 | Prawdziwa zmiana ról przez admina (`set_staff_role`), APK z release'u na Supabase, konta do testów |
| #107, #69 | Dokumentacja stanu projektu i zasad repo |

W toku: cache offline na Drift (#48), wykrywanie sieci urządzenia (#49), dokumentacja architektury i offline (#54).

## Szymon Kunysz

| PR | Co |
|---|---|
| #90, #91, #92 | Dashboard: animowane KPI, skaner QR z szybkiej akcji, podsumowanie wykresu obłożenia, feed na żywo |
| #95 | Oś czasu pacjenta po czasie serwera, animacja rozwijania |
| #94 | Profil: czas do końca nocnej zmiany |
| #96, #99 | pgTAP: tylko lekarz zmienia status; RLS i oba RPC |
| #101 | Historia lokalizacji i statusów tylko do dopisywania (także dla właściciela i `service_role`) |
| #89 | `tools/generate_tags`: CSV i PDF z kodami QR do opasek |
| #97, #98, #111 | `TESTING.md` (macierz urządzeń, kroki), scenariusz demo na 12 minut, `PERMISSIONS.md` z gotowymi komendami curl i skryptem |

## Michał

| PR | Co |
|---|---|
| #87 | Scentralizowane tokeny designu i rozszerzony motyw |
| #112 | `supabase/seed.sql`: 12 oddziałów na 3 piętrach, 30 pacjentów, 75 transferów, 53 zmiany statusu; testy pgTAP startują od pustych tabel |

## Jak to liczyć

- Liczą się PR-y zmergowane do `main`; review i testy na urządzeniach (#52) dopiszemy po wspólnym przejściu testów.
- Kod pisany z pomocą asystenta AI liczy się autorowi PR-u, który go zlecił, przejrzał i zmergował.
