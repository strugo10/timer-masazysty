# Timer masażu

Prosty timer na iPhone'a dla masażysty: czas sesji (15, 30, 60 min lub własny), sygnały w trakcie i dźwięk na koniec. Każda wibracja to 5 minut: jedna co 5, dwie co 10, trzy co 15 minut, a cztery oznaczają koniec. Działa też przy zablokowanym ekranie. Wymaga iOS 26.1 lub nowszego.

## Instalacja z Windows

1. Pobierz `TimerMasazysty.ipa` z sekcji Releases.
2. Podłącz iPhone'a kablem, otwórz Sideloadly, wskaż plik i podaj swoje Apple ID.
3. Na iPhonie zaufaj swojemu Apple ID (Ustawienia, Ogólne, VPN i zarządzanie urządzeniem) i włącz Tryb dewelopera (Ustawienia, Prywatność i ochrona).

Z darmowym Apple ID podpis trzeba odnawiać co 7 dni.

## Test gestów (tymczasowy)

Przycisk na dole ekranu startowego. Mierzy obrót i powrót telefonu wokół dłuższej osi, o 90 lub 180 stopni, bez palca albo z 1, 2 lub 3 palcami na ekranie. Log prób można wysłać jako publiczne zgłoszenie w tym repozytorium. Rozpoznawanie jest w `App/GestureRecognizer.swift`, a jego testy w `Tests/main.swift`.

## Kompilacja

Każda zmiana w gałęzi `main` uruchamia GitHub Actions, które kompiluje aplikację i podmienia plik w Releases. Projekt Xcode powstaje z `project.yml` (XcodeGen).
