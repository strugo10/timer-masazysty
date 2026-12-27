# tricky timer

Timer na iPhone'a dla masażysty, projektowany pod VoiceOver. Wymaga iOS 26.1 lub nowszego.

- Cztery ekrany z własnymi nazwami: główny (trzy timery, zegar, dyktowanie), dwa kolejne zestawy timerów i trzy stopery.
- Czynności timera (rozpocznij, wstrzymaj, zatrzymaj, ustaw) są w czynnościach VoiceOvera i pod przytrzymaniem. Trwający timer ma ramkę, klepsydrę i kolory odwracające się od góry do dołu.
- Dyktowanie po polsku, np. „ustaw timer na 1 godzinę i 35 minut” albo „alarm o 15:30”.
- Do najważniejszych czynności timera, stopera, zegara i dyktowania można przypisać ruch telefonu.
- Do trzech interwałów, każdy z własnym dźwiękiem. Sygnały mówią, ile minut minęło: długi to 10 minut, krótki 5, lekkie stuknięcie 1.
- Menu na każdym ekranie prowadzi do wszystkich części aplikacji, a wspólne ustawienia są na ekranie „Ustawienia aplikacji”.
- Ciemne kolory, na życzenie jasne albo takie jak w iPhonie. Przy inteligentnej inwersji rysunki zachowują naturalne barwy.
- Finisz przed końcem, liczony jako procent czasu.
- Działa przy zablokowanym ekranie. Wtedy wszystkie wibracje są jednakowe, bo tak działają powiadomienia iOS, a pełny sygnał przekazuje dźwięk.

## Gadający zegar

Dziesięć tarcz na ekranie głównym, w tym sześć kolorowych, przewijanych z VoiceOverem trzema palcami. Podaje pełne godziny i kwadranse głosem, jednym z pięciu zestawów dźwięków albo wibracją opaski, w wybranej porze dnia. Dźwięki powstały dla tej aplikacji, a kuranty grają tradycyjną melodię z XVIII wieku. Zapis godzin na opasce jest własny: piątki i jedynki, jak minuty w timerze, a kwadrans zaczyna się od stuknięcia.

## Opaska lub zegarek

Pozycja „Opaska” w menu, które jest na każdym ekranie.

- Przez powiadomienia, z opaskami dowolnej firmy, które pokazują powiadomienia z iPhone'a. Ustawia się liczbę wibracji i odstęp między nimi, a próby odtwarzają cały sygnał.
- Bezpośrednio przez Bluetooth, dla opasek Xiaomi z usługą FE95 (sprawdzone na Redmi Band Pro). Sygnały zapisuje się krótkim stuknięciem i seriami bzyknięć, a liczbę bzyknięć minuty, pięciu i dziesięciu minut, finiszu i końca można ustawić. Wymaga klucza opaski, który aplikacja znajduje w folderze Mi Fitness w Plikach iPhone'a albo przyjmuje ze schowka. Protokół odtworzono na podstawie projektu Gadgetbridge.
- Opaska steruje timerem: machaniem ręką, zdjęciem i założeniem, stuknięciem w dół lub w górę ekranu podczas bzyczenia, szukaniem telefonu i muzyką. Prowadzony głosem test na żywo sprawdza, co opaska przysyła do iPhone'a.
- Pomoc na każdym ekranie objaśnia jego pozycje. Ma nagłówki, po których można skakać VoiceOverem.
- Pomiary i testy: iPhone położony na opasce liczy jej bzyknięcia mikrofonem i czujnikiem ruchu, sam ustala rytm i wysyła wyniki jako zgłoszenie. Zegar można przyspieszyć do 5 razy.
- Czynność „Test” przy timerze na ekranie głównym wykonuje plan z pliku `plan.json` w gałęzi `testy`, wybiera najlepsze ustawienia opaski i wysyła wyniki. Zmiana planu nie wymaga nowej wersji aplikacji.
- Rozpoczęcie i wznowienie sesji opaska potwierdza jedną wibracją.

## Instalacja z Windows

1. Pobierz `tricky-timer.ipa` z sekcji Releases.
2. Podłącz iPhone'a kablem, otwórz Sideloadly, wskaż plik i podaj swoje Apple ID.
3. Na iPhonie zaufaj swojemu Apple ID (Ustawienia, Ogólne, VPN i zarządzanie urządzeniem) i włącz Tryb dewelopera (Ustawienia, Prywatność i ochrona).

Z darmowym Apple ID podpis trzeba odnawiać co 7 dni. Jak robić to na samym iPhonie, opisuje pomoc na ekranie głównym aplikacji.

## Gesty

Pozycja „Gesty” w menu. Działa niezależnie od timera.

- Diagnostyka przez wiele godzin liczy gesty, które wywołują się same, i układa z nich raport. Każdy gest można wyłączyć.
- Zsuwanie i rozsuwanie 2-5 palców na panelu, a bez VoiceOvera dwoma palcami w całej aplikacji. Rozpoznawanie jest w `App/PinchTracker.swift`.
- Test gestów rozpoznaje obroty (90 i 180 stopni, z 0-3 palcami), odchylenia z pozycji pionowej i dźgnięcia. Log można wysłać jako publiczne zgłoszenie; jest spakowany (xz, base64url).

W tle aplikację utrzymuje cicha pętla dźwięku. Rozpoznawanie jest w `App/GestureRecognizer.swift`, a testy w `Tests/main.swift`.

## Kompilacja

Każda zmiana w gałęzi `main` uruchamia GitHub Actions, które kompiluje aplikację i podmienia plik w Releases. Projekt Xcode powstaje z `project.yml` (XcodeGen).
