# tiny timer

Timer na iPhone'a dla masażysty, projektowany pod VoiceOver. Wymaga iOS 26.1 lub nowszego.

- Trzy duże, kolorowe przyciski z własnymi ustawieniami. Stuknięcie wybiera timer, a przytrzymanie lub czynności VoiceOvera pozwalają go rozpocząć, wstrzymać, wznowić, zakończyć i ustawić.
- Do trzech interwałów, każdy z własnym dźwiękiem. Sygnały mówią, ile minut minęło: długi to 10 minut, krótki 5, lekkie stuknięcie 1.
- Finisz przed końcem, liczony jako procent czasu.
- Działa przy zablokowanym ekranie. Wtedy wszystkie wibracje są jednakowe, bo tak działają powiadomienia iOS, a pełny sygnał przekazuje dźwięk.
- Przesunięcie trzema palcami w prawo otwiera ustawienia kolejnych timerów, a potarcie dwoma palcami wraca na ekran główny.

## Opaska lub zegarek

Przycisk „Opaska” na ekranie głównym.

- Przez powiadomienia, z opaskami dowolnej firmy, które pokazują powiadomienia z iPhone'a. Ustawia się liczbę wibracji i odstęp między nimi, a próby odtwarzają cały sygnał. Instrukcja włączenia jest na tym samym ekranie.
- Pomiar wibracji: iPhone położony na opasce liczy jej bzyknięcia czujnikiem ruchu i mikrofonem, sam ustala rytm i wysyła wyniki jako zgłoszenie. Zegar można przyspieszyć do testów do 5 razy.
- Zaawansowane, bezpośrednio przez Bluetooth, próbnie: ustawia się też długość i rytm. Mi Band 2-4 działają przez usługę 1802, a nowsze opaski Xiaomi (np. Redmi Band Pro) przez szyfrowany protokół FE95, który wymaga klucza opaski. Protokół odtworzono na podstawie projektu Gadgetbridge. Przebieg połączenia zapisuje raport na ekranie opaski; klucza w nim nie ma. Nie każda opaska przyjmuje własny wzór, dlatego test wykrywa, czy lepiej użyć polecenia połączenia, szukania opaski czy powiadomienia. Klucz aplikacja znajduje w folderze Mi Fitness w Plikach iPhone'a albo przyjmuje ze schowka.

## Instalacja z Windows

1. Pobierz `tiny-timer.ipa` z sekcji Releases.
2. Podłącz iPhone'a kablem, otwórz Sideloadly, wskaż plik i podaj swoje Apple ID.
3. Na iPhonie zaufaj swojemu Apple ID (Ustawienia, Ogólne, VPN i zarządzanie urządzeniem) i włącz Tryb dewelopera (Ustawienia, Prywatność i ochrona).

Z darmowym Apple ID podpis trzeba odnawiać co 7 dni.

## Gesty

Przycisk „Gesty” na ekranie głównym. Działa niezależnie od timera.

- Diagnostyka przez wiele godzin liczy gesty, które wywołują się same, i układa z nich raport. Każdy gest można wyłączyć.
- Test gestów rozpoznaje obroty (90 i 180 stopni, z 0-3 palcami), odchylenia z pozycji pionowej i dźgnięcia. Log można wysłać jako publiczne zgłoszenie; jest spakowany (xz, base64url).

W tle aplikację utrzymuje cicha pętla dźwięku. Rozpoznawanie jest w `App/GestureRecognizer.swift`, a testy w `Tests/main.swift`.

## Kompilacja

Każda zmiana w gałęzi `main` uruchamia GitHub Actions, które kompiluje aplikację i podmienia plik w Releases. Projekt Xcode powstaje z `project.yml` (XcodeGen).
