# Timer masażu

Prosty timer na iPhone'a dla masażysty: czas sesji (15, 30, 60 min lub własny), do trzech interwałów sygnałów i wybrany dźwięk na koniec. Każda wibracja to 5 minut: jedna co 5, dwie co 10, trzy co 15 minut, a cztery oznaczają koniec. Działa też przy zablokowanym ekranie. Wymaga iOS 26.1 lub nowszego.

## Instalacja z Windows

1. Pobierz `TimerMasazysty.ipa` z sekcji Releases.
2. Podłącz iPhone'a kablem, otwórz Sideloadly, wskaż plik i podaj swoje Apple ID.
3. Na iPhonie zaufaj swojemu Apple ID (Ustawienia, Ogólne, VPN i zarządzanie urządzeniem) i włącz Tryb dewelopera (Ustawienia, Prywatność i ochrona).

Z darmowym Apple ID podpis trzeba odnawiać co 7 dni.

## Test gestów (tymczasowy)

Przycisk na dole ekranu startowego. Rozpoznaje obroty wokół dłuższej osi (90 i 180 stopni, z 0-3 palcami), odchylenia z pozycji pionowej i dźgnięcia w czterech pozycjach telefonu. Gesty bez palców działają też w tle: aplikację utrzymuje wtedy cicha pętla dźwięku. Log prób można wysłać jako publiczne zgłoszenie w tym repozytorium. Rozpoznawanie jest w `App/GestureRecognizer.swift`, a testy w `Tests/main.swift`.

## Do zrobienia na polecenie

- „Potwierdzenia w strefie dotyku”: informowanie, czy palce leżą w dobrym miejscu i ile palców aplikacja wykrywa w panelu dotyku.
- Wysyłanie całego logu jako jednej paczki zamiast kilku części.

## Kompilacja

Każda zmiana w gałęzi `main` uruchamia GitHub Actions, które kompiluje aplikację i podmienia plik w Releases. Projekt Xcode powstaje z `project.yml` (XcodeGen).
