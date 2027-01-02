import Foundation

/// Pomoc do ekranów, pisana jak w Markdownie: „# ” to nagłówek, „- ” punkt, „> ” link, a reszta to akapity.
enum HelpPage: String, CaseIterable, Identifiable {
    case main, timers, more, timer, stopwatch, clock, band, bandDevice, bandInput, measure, gestures, writing, tests, padTest, gestureTest, diagnostics, appSettings, signing

    enum Block: Equatable {
        case heading(String), item(String), paragraph(String), link(String, URL)
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .main: "Pomoc: ekran główny"
        case .timers: "Pomoc: timery"
        case .more: "Pomoc: karta Więcej"
        case .timer: "Pomoc: ustawienia timera"
        case .stopwatch: "Pomoc: stopery"
        case .clock: "Pomoc: gadający zegar"
        case .signing: "Podpisywanie na iPhonie"
        case .appSettings: "Pomoc: ustawienia aplikacji"
        case .band: "Pomoc: opaski"
        case .bandInput: "Pomoc: przyciski i ruchy opaski"
        case .bandDevice: "Pomoc: ustawienia opaski"
        case .measure: "Pomoc: wibracje opaski"
        case .gestures: "Pomoc: gesty"
        case .gestureTest: "Pomoc: ruchy telefonu"
        case .tests: "Pomoc: testy"
        case .padTest: "Pomoc: panel testowy"
        case .writing: "Pomoc: znaki na panelu"
        case .diagnostics: "Pomoc: mimowolne gesty"
        }
    }

    var blocks: [Block] {
        text.split(separator: "\n").map { line in
            if line.hasPrefix("# ") { return .heading(String(line.dropFirst(2))) }
            if line.hasPrefix("- ") { return .item(String(line.dropFirst(2))) }
            if line.hasPrefix("> "), let cut = line.range(of: " | "), let url = URL(string: String(line[cut.upperBound...])) {
                return .link(String(line[line.index(line.startIndex, offsetBy: 2)..<cut.lowerBound]), url)
            }
            return .paragraph(String(line))
        }
    }

    private var text: String {
        switch self {
        case .main: """
            # Cztery karty
            Karty są na dole ekranu.
            - Główny: ulubione, zegar i dyktowanie.
            - Timery: wszystkie timery pod nagłówkami.
            - Stopery: wszystkie stopery pod nagłówkami.
            - Więcej: zegar, opaski, gesty, testy i ustawienia.
            Między kartami przechodzisz trzema palcami: w lewo do następnej, w prawo do poprzedniej, w kółko. Na karcie Główny ustaw najpierw fokus na przycisku Podyktuj polecenie, bo na ulubionych i na zegarze ten gest przewija ich zawartość.
            Potarcie dwoma palcami wraca na kartę Główny.
            # Bateria opaski
            W lewym górnym rogu karty Główny jest stan baterii używanych opasek. Stuknięcie otwiera ekran Opaski.
            # Ulubione
            Na górze są obok siebie trzy ulubione timery lub stopery. Następne trzy wybiera przesunięcie trzema palcami w lewo, a poprzednie w prawo, tak samo jak przy tarczach zegara. Bez VoiceOvera wystarczy jeden palec.
            - Podwójne stuknięcie uruchamia timer lub stoper. Otwiera się wtedy karta Timery albo Stopery, na której widać go w powiększeniu, a zegar zostaje odsłonięty.
            - W czynnościach są zmiana miejsca, Usuń z ulubionych i Lista ulubionych.
            - Nowe dodaje się czynnością Dodaj do ulubionych, na kartach Timery i Stopery.
            - Usunięte przywraca potrząśnięcie telefonem.
            To te same timery i stopery co na kartach, więc czas zgadza się wszędzie.
            # Dyktowanie
            Stuknij Podyktuj polecenie albo stuknij gdziekolwiek dwa razy dwoma palcami. Mów po sygnale. Koniec wypowiedzi aplikacja rozpozna sama.
            - Uruchom gotowanie jajek: uruchamia timer lub stoper o takiej nazwie. Zamiast uruchom można powiedzieć wystartuj, rozpocznij, włącz albo samą nazwę.
            - Uruchom stoper 2.
            - Uruchom 30 minut: jeśli jest timer o takim czasie, rusza on, razem ze swoimi ustawieniami.
            - Ustaw timer na 1 godzinę i 35 minut. Półtorej godziny. Kwadrans. 90 sekund.
            - Alarm o 15:30: na koniec dzwoni alarm systemowy.
            - Dodaj 5 minut, wstrzymaj, wznów, zatrzymaj, ile zostało, która godzina.
            - Bateria opaski. Znajdź opaskę.
            Podyktowany timer, którego nie ma na liście, jest paskiem wypełniającym się od lewej do prawej. Jego dźwięk końca, wygląd i gesty zmienia się czynnością Ustawienia dyktowanego timera. Rozpoznawanie mowy zapewnia Apple. Jeśli iPhone nie ma polskiego na urządzeniu, nagranie trafia na serwery Apple i potrzebny jest internet.
            # Zegar
            Stuknięcie włącza lub wyłącza zapowiedzi godzin. W czynnościach są Podaj godzinę, Zmień tarczę i Ustawienia zegara.
            Gdy fokus VoiceOvera jest na zegarze, przesunięcie trzema palcami w lewo lub w prawo zmienia tarczę. Bez VoiceOvera wystarczy przesunąć po zegarze jednym palcem. Tarcz jest dziesięć, w tym sześć kolorowych.
            """
        case .timers: """
            # Jak uruchomić timer
            - Podwójne stuknięcie uruchamia timer, a potem wstrzymuje go i wznawia.
            - Możesz też stuknąć ekran dwa razy dwoma palcami, gdy fokus jest na timerze.
            Naraz działa jeden timer. Gdy uruchomisz drugi, aplikacja zapyta, czy zakończyć pierwszy. Stopery działają niezależnie.
            # Trwający timer
            Jest powiększony na górze karty. VoiceOver najpierw podaje pozostały czas, ten sam co na ekranie, a potem stan i ustawioną długość.
            - Wstrzymaj lub Wznów.
            - Zatrzymaj bez potwierdzania: kończy od razu.
            - Zakończ: najpierw pyta.
            - Dodaj minutę.
            # Czynności każdego timera
            - Ustawienia timera.
            - Dodaj do ulubionych: pokaże się na karcie Główny.
            - Przesuń wyżej lub niżej i Przenieś pod inny nagłówek.
            - Usuń timer: najpierw pyta.
            # Przywracanie usuniętych
            Potrząśnij telefonem i wybierz Przywróć. Wraca ostatnio usunięty timer, stoper, ulubiony albo cały nagłówek, razem z ustawieniami i gestami. Kolejne potrząśnięcie przywraca wcześniejszy. To samo robi pozycja Przywróć pod przyciskiem Dodaj. Działa do zamknięcia aplikacji.
            # Nagłówki
            Podwójne stuknięcie nagłówka zwija go lub rozwija. Pokrętłem VoiceOvera możesz skakać po samych nagłówkach.
            - Dodaj timer: nowy timer ma 10 minut i od razu otwiera swoje ustawienia.
            - Zmień nazwę nagłówka.
            - Dodaj nagłówek poniżej.
            - Przesuń nagłówek wyżej lub niżej.
            - Usuń nagłówek: gdy coś pod nim jest, wybierasz, czy usunąć wszystko, czy tylko nagłówek.
            Bez VoiceOvera te czynności są pod przytrzymaniem. Nowy timer i nowy nagłówek dodaje też przycisk Dodaj w lewym górnym rogu.
            """
        case .more: """
            # Funkcje
            - Gadający zegar: zapowiedzi godzin i kwadransów.
            - Opaski: wibracje, przyciski i połączenie każdej opaski.
            - Gesty: ruchy telefonu i gesty palcami przypisane do czynności.
            - Znaki pisane na panelu: czynności liter, cyfr i znaków.
            - Otwórz panel palców: miejsce na gesty z palcami i pisanie.
            - Ulubione na ekranie głównym: skład i kolejność.
            # Sprawdzanie
            Wszystkie testy i wysyłanie ich wyników są w jednej pozycji.
            # Aplikacja
            Wspólne ustawienia, instrukcja podpisywania i numer wersji.
            """
        case .stopwatch: """
            # Do czego służą stopery
            Stopery działają niezależnie od siebie, od timera i także po zamknięciu aplikacji. Może ich być dowolnie dużo.
            # Jak używać
            - Stuknięcie uruchamia lub zatrzymuje stoper.
            - Stuknięcie ekranu dwa razy dwoma palcami robi to samo ze stoperem, na którym jest fokus.
            - Ostatnio używany stoper jest powiększony na górze karty, dopóki go nie wyzerujesz.
            # Czynności
            - Międzyczas: zapisuje czas i go odczytuje, a stoper biegnie dalej.
            - Podaj czas.
            - Wyzeruj, a po pomyłce Cofnij wyzerowanie.
            - Ustawienia i międzyczasy.
            - Dodaj do ulubionych, zmiana miejsca i Usuń stoper. Usunięty stoper przywraca potrząśnięcie telefonem.
            Każdy komunikat podaje na końcu nazwę stopera, także na zablokowanym ekranie.
            # Wspólne gesty stoperów
            - Podaj czas: mówi tylko o biegnących stoperach. Gdy żaden nie biegnie, podaje zatrzymane i jeszcze niewyzerowane.
            - Wyzeruj: każde użycie zeruje jeden stoper i mówi, który będzie następny. Wyzerowany znika z odczytu.
            - Gest wybrany w ustawieniach jednego stopera działa tylko na niego.
            # Nagłówki
            Podwójne stuknięcie nagłówka zwija go lub rozwija. Pokrętłem VoiceOvera możesz skakać po samych nagłówkach.
            - Dodaj stoper.
            - Zmień nazwę nagłówka.
            - Dodaj nagłówek poniżej.
            - Przesuń nagłówek wyżej lub niżej.
            - Usuń nagłówek: gdy coś pod nim jest, wybierasz, czy usunąć wszystko, czy tylko nagłówek.
            Bez VoiceOvera te czynności są pod przytrzymaniem. Nowy stoper i nowy nagłówek dodaje też przycisk Dodaj w lewym górnym rogu.
            # Ustawienia
            - Nazwa i kolor stopera.
            - Podawaj czas głosem: na przykład co minutę, także na zablokowanym ekranie. Zużywa to więcej baterii.
            - Wibracja opaski: przy pełnych minutach taka sama jak w timerze, a poza nimi krótkie stuknięcie.
            - Gesty telefonu dla najważniejszych czynności.
            # Międzyczasy
            Lista podaje długość każdego odcinka i czas łączny. Można ją skopiować lub udostępnić.
            """
        case .timer: """
            # Jak zmieniać ustawienia
            Machnij na pozycji w górę lub w dół. Bez VoiceOvera stuknij ją i wybierz z listy. Zmiany zapisują się same.
            # Czas
            Machnięcie zmienia czas o 5 minut. Podwójne stuknięcie otwiera pokrętła z godzinami, minutami i sekundami.
            # Nazwa
            Nazwa jest nieobowiązkowa. VoiceOver czyta ją przed czasem.
            # Kolor
            Każdy timer i stoper ma inny kolor. Kolory zajęte przez inne przyciski wypadają z listy.
            # Wygląd
            - Prostokąt zmieniający kolor: miejsce, które minęło, ma kolor odwrotny, na przykład czarny zamiast białego. Kierunek postępu wybiera się w ustawieniach aplikacji.
            - Planeta z księżycem: księżyc okrąża planetę i zabiera jasną orbitę.
            - Klepsydra: piasek przesypuje się na dół i usypuje stożek.
            - Świeca: pali się i skraca.
            - Zaćmienie Słońca przez Ziemię: widok z kosmosu, Ziemia stopniowo zasłania Słońce.
            - Fazy Księżyca: od pełni do nowiu.
            - Zachód słońca nad morzem: słońce schodzi za horyzont, a niebo ciemnieje.
            - Drzewo gubiące liście: na koniec zostają gołe gałęzie.
            - Szklanka wody: wody ubywa.
            Rysunki są na czarnym tle, w naturalnych barwach. Kolor timera ma ramka, a także planeta i świeca.
            # Interwały
            Interwał to sygnał powtarzany w trakcie sesji, na przykład co 5 minut. Możesz ustawić trzy, każdy z innym dźwiękiem. Na liście są tylko wartości pasujące do czasu sesji i do pozostałych interwałów.
            # Znaczenie sygnałów
            - Ile minut minęło: sygnał podaje czas od początku sesji.
            - Który interwał minął: sygnał podaje długość interwału, który się skończył.
            # Finisz
            Ostrzega, że zbliża się koniec. Ustawia się go w procentach czasu sesji.
            # Koniec
            - Dźwięk końca może się powtarzać kilka razy.
            - Alarm systemowy dzwoni, dopóki go nie wyłączysz.
            # Nie wygaszaj ekranu
            Ekran zostaje włączony przez całą sesję. Zużywa to więcej baterii.
            # Gesty telefonu
            Do każdej czynności można przypisać jeden ruch telefonu, bez palców albo z palcami na panelu. Na liście są tylko gesty, których nie używa nic innego. Całość widać na ekranie Gesty.
            Jeśli czynność nie ma własnego gestu, ale działa na nią gest uniwersalny, zamiast Brak słychać Uniwersalny i nazwę gestu. Gesty uniwersalne są osobne dla timerów i osobne dla stoperów.
            """
        case .clock: """
            # Do czego służy zegar
            Podaje pełne godziny i kwadranse: głosem, dźwiękiem albo wibracją opaski. Działa w tle i na zablokowanym ekranie.
            # Kiedy się odzywa
            - Pełne godziny i kwadranse włącza się osobno.
            - Od godziny i Do godziny wyznaczają porę dnia. Ostatnia godzina też jest podawana. Dwie jednakowe wartości oznaczają całą dobę.
            - Podczas sesji timera zegar milczy, chyba że włączysz Także podczas sesji timera. Opaska należy wtedy do timera.
            - Podczas rozmowy telefonicznej nie ma głosu ani dźwięku.
            - Zegar słychać też w trybie cichym. Żeby milczał, wybierz tylko wibrację opaski albo go wyłącz.
            # Głos
            - Głos, jego prędkość i głośność ustawia się w ustawieniach aplikacji, bo są wspólne dla zegara, stopera i gestów.
            - Na liście są polskie głosy zainstalowane w iPhonie. Nowe pobiera się w Ustawieniach: Dostępność, VoiceOver, Mowa. Głosów Siri iOS aplikacjom nie udostępnia.
            - Prędkość 70 procent to ustawienie domyślne.
            - Głośność głosu i głośność dźwięków ustawia się osobno. Głośność głosu dotyczy też głosu stopera i gestów, gdy ekran jest zablokowany. Głośność VoiceOvera zmienia się w iPhonie.
            - Zmiana ustawienia odtwarza próbkę, a podwójne stuknięcie ją powtarza.
            # Dźwięki
            - Kwadranse mają coraz dłuższą melodię: jeden, dwa lub trzy powtórzenia.
            - Pełna godzina ma dwie melodie. Od północy do jedenastej jest taka jak dotąd, a od dwunastej w południe do dwudziestej trzeciej to pięć nut schodzących w dół.
            - Po melodii są uderzenia, które można wyłączyć. Układają się jak rzymskie cyfry, od największej.
            - Dziesięć: trzy szybkie nuty w górę.
            - Pięć: dwie szybkie nuty w dół.
            - Jeden: pojedyncze niskie uderzenie.
            - Przykłady: siódma to pięć, jeden, jeden. Dwunasta to dziesięć, jeden, jeden. Dziewiąta to pięć i cztery razy jeden.
            # Wibracje opaski
            Godziny są liczone od 1 do 12, tak samo jak minuty w timerze.
            - Najpierw piątki: wibracja na pięć minut oznacza pięć godzin.
            - Potem jedynki: wibracja na minutę oznacza jedną godzinę.
            - Przykład: siódma to jedna piątka i dwie jedynki.
            - Kwadrans zaczyna się od stuknięcia. Jedno bzyknięcie to kwadrans po, dwa to wpół do, trzy to za kwadrans.
            Rodzaj wibracji na minutę i pięć minut zmienia się w ustawieniach każdej opaski.
            # Żeby zegar nie milkł
            - Nie zamykaj tricky timer w przełączniku aplikacji. Jeśli iOS zamknie aplikację, przez kilka godzin zapowiedzi przychodzą jako powiadomienia.
            - Po ponownym uruchomieniu iPhone'a otwórz aplikację.
            - Czuwanie w tle zużywa trochę baterii.
            """
        case .appSettings: """
            # Do czego służy ten ekran
            Zawiera ustawienia wspólne dla całej aplikacji. Ustawienia zegara, opaski i pojedynczych timerów są na ich własnych ekranach.
            # Kolory aplikacji
            - Ciemne: czarne tło i jasny tekst. Tak jest na początku.
            - Jasne: białe tło i ciemny tekst.
            - Takie jak w iPhonie: zmieniają się razem z trybem jasnym i ciemnym iPhone'a.
            Inteligentna inwersja w Ustawieniach iPhone'a odwraca tło, tekst i prostokąty, a rysunki zostawia w naturalnych barwach. Zwykła inwersja odwraca wszystko.
            # Postęp koloru w prostokątach
            Kolor zmienia się od góry do dołu albo od lewej do prawej, tak samo we wszystkich timerach w kształcie prostokąta.
            # Głos aplikacji
            Mówi nim zegar, a także stoper i gesty, gdy ekran jest zablokowany albo VoiceOver wyłączony. Zmiana odtwarza próbkę.
            # Kiedy działają gesty bez palców
            - Tylko przy otwartej aplikacji: najmniejsze zużycie baterii.
            - Także po zablokowaniu: działają, jeśli w chwili zablokowania tricky timer był na wierzchu. Po przejściu do innej aplikacji wyłączają się po kilkunastu sekundach. Wymaga kodu blokady iPhone'a.
            - Zawsze: działają także w innych aplikacjach i na zablokowanym ekranie.
            Na ekranie Gesty, w części Gesty poza aplikacją, jest napisane, czy ostatnio działały cały czas, a jeśli nie, po jakim czasie i dlaczego przestały.
            Dyktowanie i gesty z palcami zawsze wymagają otwartej aplikacji. Nie zamykaj jej w przełączniku aplikacji.
            # Wysyłanie bez zatwierdzania
            Nie jest konieczne. Wymaga jednorazowego tokenu GitHuba, który pozwala aplikacji dodawać raporty.
            - Wybierz Utwórz token na GitHubie.
            - Na stronie zaznacz Only select repositories i timer-masazysty.
            - Wybierz Generate token, skopiuj go, wróć tutaj i wybierz Wklej token ze schowka.
            """
        case .signing: """
            # Najważniejsze
            Aplikacje podpisane darmowym kontem Apple działają 7 dni. Potem trzeba je odświeżyć. Robi to SideInstaller na iPhonie, bez komputera.
            - tricky timer: ta aplikacja.
            - SideInstaller: podpisuje, instaluje i odświeża.
            - WireGuard z tunelem Loopback: wewnętrzne połączenie, przez które iPhone instaluje aplikacje sam na sobie.
            # Odświeżanie co 5 lub 6 dni
            - Włącz Wi-Fi i wyłącz inne VPN-y.
            - W WireGuard włącz Loopback.
            - Otwórz SideInstaller i kartę My apps.
            - Wybierz Refresh all i poczekaj do końca, nie wychodząc z aplikacji.
            - Na liście powinny być tricky timer i SideInstaller, a przy nich nowa data ważności.
            # Nowa wersja tricky timer
            - Pobierz plik poniższym linkiem. Trafi do Plików, do folderu Pobrane.
            - Włącz Loopback w WireGuard i otwórz SideInstaller.
            - Na karcie Install wybierz Custom .ipa i wskaż tricky-timer.ipa.
            - Uruchom instalację i poczekaj na Installed, 100%.
            - Nie usuwaj starej wersji. Nowa ją zastąpi i zachowa ustawienia.
            - Numer wersji jest na początku pomocy na ekranie głównym.
            > Pobierz tricky timer | https://github.com/strugo10/timer-masazysty/releases/download/najnowsza/tricky-timer.ipa
            # Nowa wersja SideInstaller
            Pobierz plik i zainstaluj go tak samo, przez Custom .ipa. Aplikacja może się przy tym zamknąć, bo zastępuje samą siebie. Odczekaj minutę i otwórz ją ponownie.
            > Pobierz SideInstaller | https://github.com/FrizzleM/SideInstaller/releases/latest/download/SideInstaller.ipa
            # Pierwsza instalacja, od zera
            - Na komputerze zainstaluj SideInstaller przez Sideloadly, swoim kontem Apple.
            - Na iPhonie wejdź w Ustawienia, Ogólne, VPN i zarządzanie urządzeniem i zaufaj swojemu kontu.
            - Wejdź w Ustawienia, Prywatność i ochrona, Tryb dewelopera i włącz go. iPhone uruchomi się ponownie.
            - Zainstaluj WireGuard i pobierz plik Loopback.conf ze strony SideInstallera.
            - W WireGuard wybierz plus, potem utworzenie z pliku, i wskaż Loopback.conf. Zezwól na dodanie VPN i włącz Loopback.
            - W SideInstallerze zaloguj się tym samym kontem Apple.
            - Gdy poprosi o parowanie, zapamiętaj kod. Wejdź w Ustawienia, Prywatność i ochrona, Tryb dewelopera, na samym dole wybierz Pair with SideInstaller i wpisz kod.
            - Zainstaluj tricky timer, a potem sam SideInstaller, oba przez Custom .ipa.
            > WireGuard w App Store | https://apps.apple.com/app/wireguard/id1441195209
            > Plik Loopback.conf | https://sideinstaller.net/loopback.html
            # Gdy coś nie działa
            - Błąd -29004 przy logowaniu: to nie jest złe hasło. W ustawieniach SideInstallera wybierz serwer Anisette Auto, zainstaluj najnowszą wersję i poczekaj do trzech minut.
            - Brak połączenia z iPhone'em: sprawdź Wi-Fi i Loopback.
            - Za dużo aplikacji: darmowe konto pozwala na trzy. Usuń niepotrzebną.
            - Aplikacja już się nie otwiera: jeśli SideInstaller działa, odśwież ją w My apps. Jeśli nie działa żadna, zainstaluj SideInstaller od nowa przez Sideloadly.
            # Bezpieczeństwo
            Pobieraj SideInstaller tylko z sideinstaller.net lub z podanego linku. Strona sideinstaller.com jest fałszywa.
            """
        case .band: """
            # Do czego służy ten ekran
            Opaska lub zegarek może wibrować razem z sygnałami timera. Opasek może być kilka i mogą działać jednocześnie.
            # Dwa sposoby działania
            - Przez powiadomienia: działa z opaskami różnych firm. Sygnały różnią się tylko liczbą wibracji.
            - Przez Bluetooth: każda opaska ma własne wibracje, przyciski, klucz i testy.
            # Przypomnienia
            - Niski stan baterii: powiadomienie po zejściu do wybranego poziomu i potem co kolejne 5 procent.
            - Rozłączona opaska: powiadomienie, gdy opaska, której używasz, jest rozłączona dłużej niż wybrany czas. Przychodzi raz, a następne dopiero po ponownym połączeniu.
            Przy rozpoczynaniu timera aplikacja też mówi, że opaska jest rozłączona.
            # Dodawanie opaski przez Bluetooth
            - Połącz opaskę z iPhone'em w aplikacji producenta, na przykład Mi Fitness albo Zepp Life.
            - Wybierz tutaj Przez Bluetooth i stuknij Szukaj opasek.
            - Opaska pojawi się na liście sama. Otwórz ją i zrób test wibracji.
            # Które opaski działają przez Bluetooth
            - Xiaomi i Redmi z Mi Fitness, takie jak Redmi Band Pro. Potrzebny jest klucz.
            - Mi Smart Band 4 i podobne z Zepp Life. Klucz zwykle nie jest potrzebny.
            - Inne opaski, które udostępniają zwykłą usługę alarmu Bluetooth.
            - Jeśli przy opasce słychać, że nie pozwala sterować wibracją, użyj powiadomień.
            # Kiedy opaska wibruje
            O tym decydują interwały i finisz w ustawieniach timera. Gdy żadna opaska nie jest połączona, sygnały przychodzą jako powiadomienia.
            # Wibracje przez powiadomienia
            - Liczba wibracji to liczba powiadomień wysłanych na opaskę.
            - Gdy opaska gubi wibracje, zwiększ odstęp między nimi.
            - Zmiany działają od następnego rozpoczęcia lub wznowienia sesji.
            - Przy próbie zablokuj telefon. Pierwsza wibracja przyjdzie po 10 sekundach.
            # Gdy opaska nie wibruje przez powiadomienia
            - W Ustawieniach iPhone'a wybierz Bluetooth, Więcej informacji przy opasce i włącz „Udostępniaj powiadomienia systemowe”. Niektóre opaski nie mają tej pozycji.
            - W aplikacji producenta włącz powiadomienia i zaznacz tricky timer. Jeśli go tam nie ma, najpierw wyślij próbę.
            - Wyłącz tryb Nie przeszkadzać na opasce i tryb skupienia na iPhonie.
            """
        case .bandInput: """
            # Do czego służy ten ekran
            Sprawdza, co iPhone odbiera z tej opaski, i na bieżąco mówi, co przyszło. Każda opaska ma własny test.
            # Przygotowanie
            - Załóż opaskę na rękę.
            - Przy opasce z Mi Fitness zamknij tę aplikację w przełączniku, bo może przejąć opaskę. Zepp Life zostaw otwarte.
            - Pozycja Opaska na początku ekranu powinna mieć wartość Połączona.
            - Zatrzymaj timer i muzykę.
            # Test krok po kroku
            - Stuknij Rozpocznij test krok po kroku. Możesz też stuknąć ekran iPhone'a dwa razy dwoma palcami.
            - Wysłuchaj polecenia do końca. Potem zagra dźwięk i zaczyna się czekanie na opaskę.
            - Zrób to, o co prosi iPhone. Każdy odebrany sygnał potwierdza dźwięk, wibracja i głos.
            - Następny krok zaczyna się sam. Wcześniej przejdziesz do niego przyciskiem Dalej albo stuknięciem ekranu dwa razy dwoma palcami.
            - Po udanym kroku opaska też stuknie. To znak, że działa łączność w obie strony.
            - Na końcu usłyszysz, które kroki działają.
            # Kroki bez wzroku
            - Połączenie: opaska bzyczy, a Ty szukasz palcem przycisku na dole jej ekranu.
            - Wiadomość: dotykasz jej i przesuwasz.
            - Zdjęcie i założenie opaski: aplikacja sprawdza też, czy znika i wraca tętno. Samej wartości nie zapisuje.
            - Machanie ręką: opaska przysyła licznik kroków, więc liczy się rytmiczny ruch.
            - Dotykanie ekranu: sprawdza zwykłe stuknięcia jednym i dwoma palcami.
            # Kroki, w których przydaje się wzrok
            Szukanie telefonu i przyciski muzyki trzeba najpierw znaleźć w menu opaski. Oba kroki możesz pominąć.
            # Nasłuch na żywo
            Nie ma poleceń ani limitu kroków. Robisz z opaską, co chcesz, a iPhone mówi, co odebrał, i od razu wykonuje przypisane czynności. Działa też podczas trwania timera.
            - Liczenie stuknięć: cztery krótkie próby, które sprawdzają, czy opaska odróżnia jedno stuknięcie od kilku.
            # Czynności opaski
            Wybiera się je w ustawieniach opaski, machnięciem w górę lub w dół.
            - Machanie ręką, zdjęcie i założenie opaski uruchamiają wybraną czynność.
            - Zapytaj na opasce: opaska bzyczy przez 12 sekund, a Ty stukasz w dół albo w górę jej ekranu. Każde stuknięcie ma swoją czynność.
            - Na początku machanie zadaje pytanie. Stuknięcie w dole wstrzymuje lub wznawia timer, a w górze podaje czas.
            - Zapytaj na opasce o muzykę: stuknięcie w dole odtwarza lub wstrzymuje, a w górze włącza następny utwór.
            - Szukanie telefonu: na początku iPhone dzwoni przez 20 sekund. Drugie użycie kończy dzwonienie.
            - Podczas zwykłego sygnału timera stuknięcie kończy bzyczenie. Możesz dodać mu jeszcze jedną czynność.
            - Przyciski muzyki sterują na początku aplikacją Muzyka firmy Apple. Możesz im przypisać inne czynności, na przykład timera.
            # Machanie ręką
            Opaska liczy machnięcia jak kroki. Dlatego pojedyncze machnięcie nie wystarczy, a idąca osoba dla opaski też macha.
            - Machanie podczas marszu, Raz: czynność wykona się na początku ruchu, a potem dopiero po przerwie w marszu. Kilka przypadkowych ruchów ręki przerwy nie psuje.
            - Machanie podczas marszu, Wcale: czynność wykona się tylko wtedy, gdy pomachasz krócej niż 15 sekund i zatrzymasz rękę. Usłyszysz ją około 4 sekund po zatrzymaniu.
            - Po każdym zatrzymaniu ręki: tak jak do wersji 6.0.
            - Przerwę, po której machanie zadziała znowu, wybierasz od 10 sekund do 5 minut.
            - Czynność z opaski zaczyna się trzema krótkimi stuknięciami w dół skali. Gest telefonu ma inny dźwięk.
            - Zwykle machanie działa tylko wtedy, gdy trwa timer lub stoper. Odczyt przez cały czas szybciej zużywa baterię opaski.
            - Pierwszy odczyt przychodzi po dwóch, trzech sekundach i zwykle od razu pokazuje około sześciu machnięć. Dlatego wartości od 2 do 5 reagują najwcześniej, ale podobnie do siebie.
            - Gdy pytanie pojawia się samo, zwiększ liczbę machnięć albo wybierz inną czynność.
            # Różnice między opaskami
            - Redmi Band Pro nie udostępnia odczytów czujnika obrotów, więc obrót nadgarstka i pojedyncze machnięcie nie dotrą do iPhone'a.
            - Mi Smart Band 4 zgłasza zdjęcie z ręki, ale nie zgłasza założenia. Przyciski muzyki iPhone może na niej obsługiwać sam.
            # Wyniki
            Raport zbiera wszystkie kroki, także robione osobno, i podaje nazwę opaski. Wysyła się go z ekranu Wyniki testów. Raport jest publiczny. Zawiera odebrane sygnały i przyrost kroków, bez tętna i bez klucza.
            """
        case .bandDevice: """
            # Do czego służy ten ekran
            Wszystko na nim dotyczy tylko tej jednej opaski: wibracje, przyciski, testy i połączenie.
            # Bateria i przywołanie
            - Bateria: ostatni odczyt. Aplikacja odświeża go po połączeniu i co 20 minut.
            - Przywołaj opaskę: opaska wibruje przez 15 sekund. Drugie użycie ją ucisza.
            Obie czynności można też przypisać do gestu na ekranie Gesty, w części Opaski, albo powiedzieć: bateria opaski, znajdź opaskę.
            # Wibracje sygnałów
            Są dwa rodzaje: krótkie stuknięcie i seria bzyknięć. Sygnał składa się z części od największej do najmniejszej.
            - Przykład: 16 minut to wibracja na dziesięć minut, potem na pięć i na minutę.
            - Finisz zaczyna się od stuknięcia, po którym są pary bzyknięć.
            - Koniec to jedna długa seria. Wybierasz jej czas.
            - Dłuższy czas ma zawsze więcej bzyknięć, żeby sygnały się nie myliły. Dlatego lista wyboru zależy od poprzednich pozycji.
            Podwójne stuknięcie pozycji odtwarza jej wibrację na opasce.
            # Sposób wibracji
            Ta pozycja jest tylko przy opaskach działających bez klucza. Różne modele przyjmują różne polecenia. Najlepszy sposób znajdzie test wibracji, pozycja Dobierz wibracje.
            # Przyciski opaski
            Czynności wybierasz osobno dla każdej opaski. Test przycisków i ruchów sprawdza, co ona przysyła.
            # Czego nie da się ustawić
            Siły wibracji te opaski nie pozwalają zmieniać. Aplikacja wybiera tylko ich długość i liczbę.
            # Ponowne uruchomienie
            Mi Smart Band 4 i podobne uruchomisz ponownie z części Zaawansowane, na końcu ekranu. Opaski z Mi Fitness tylko z ich własnego menu.
            # Klucz opaski
            Opaski z Mi Fitness przyjmują polecenia tylko z kluczem.
            - Wybierz Znajdź klucz w plikach Mi Fitness.
            - W oknie, które się otworzy, wybierz Przeglądaj, Na moim iPhonie, Mi Fitness i Otwórz.
            - Możesz też skopiować klucz i wybrać Wklej klucz ze schowka.
            Klucz zostaje tylko na tym iPhonie. Zmienia się, gdy usuniesz opaskę z aplikacji producenta. Mi Smart Band 4 zwykle działa bez niego.
            # Gdy opaska nie wibruje
            - Przy opasce z Mi Fitness zamknij Mi Fitness, bo może przejąć opaskę.
            - Przy opasce z Zepp Life zostaw Zepp Life otwarte w tle, bo to ono utrzymuje połączenie.
            - Wybierz Połącz ponownie. Jeśli to nie pomoże, skopiuj raport połączenia.
            - Nie zamykaj tricky timer w przełączniku aplikacji podczas sesji.
            """
        case .measure: """
            # Do czego służy ten ekran
            iPhone leży na opasce, mierzy jej wibracje i sprawdza, czy zgadzają się z sygnałami timera. Mikrofon mierzy tylko siłę drgań, a dźwięk nie jest nagrywany.
            # Przygotowanie
            - Zdejmij opaskę i połóż ją na czymś miękkim, na przykład na złożonym ręczniku.
            - Przy opasce z Mi Fitness zamknij tę aplikację. Wstrzymaj muzykę i zadbaj o ciszę.
            - Wybierz ułożenie, potem test i połóż iPhone'a na miejscu.
            # Testy
            - Dobierz wibracje: tylko przy opaskach bez klucza. Sprawdza po kolei cztery sposoby i zapisuje najlepszy. Zrób go jako pierwszy.
            - Test timera: przyspieszona sesja timera, który wybierasz w pozycji Timer do testu.
            - Test zegara: opaska gra osiem sygnałów, od pierwszej do dwunastej i trzy kwadranse.
            - Pełny test automatyczny: tylko przy opaskach z kluczem. Sprawdza też pojedyncze sygnały według planu i wysyła wyniki.
            # Ułożenie
            - iPhone leży na opasce: opaska zdjęta, rozłożona na miękkim, tarczą do góry. Dolny brzeg iPhone'a, tam gdzie port ładowania, leży na tarczy.
            - Opaska zapięta na iPhonie: zapnij ją jak na nadgarstku, około dwóch centymetrów nad dolnym brzegiem telefonu, tarczą na jego plecach. Pasek nie może zakrywać portu ani otworów obok niego, bo jest tam mikrofon. Połóż telefon na miękkim, ekranem do góry.
            - Pasek na ekranie może wywoływać przypadkowe dotknięcia. Jeśli VoiceOver mówi sam, wróć do pierwszego ułożenia.
            - Żeby porównać oba sposoby, przy każdym uruchom Szukaj najlepszego miejsca. Wynik podaje siłę od 0 do 100.
            # Podczas testu
            - Niczego nie musisz dotykać. Pełny test trwa zwykle do pół godziny, test zegara kilka minut.
            - Gdy weźmiesz iPhone'a do ręki, pomiar się wstrzyma. Po odłożeniu ruszy dalej.
            - Stuknięcie ekranu dwa razy dwoma palcami zatrzymuje pomiar.
            # Po teście
            - Gra melodia: rosnąca, gdy się udało, opadająca, gdy nie. Milknie, gdy podniesiesz iPhone'a.
            - Potem słychać wynik. Po pełnym teście otwiera się strona GitHuba z gotowym raportem. Zatwierdź go przyciskiem Create.
            - Wyniki testu timera i zegara czekają na wysłanie z ekranu Wyniki testów.
            - Po powrocie do aplikacji usłyszysz, czy raport dotarł.
            # Co jest w raporcie
            Zgłoszenie jest publiczne. Zawiera pomiary, model iPhone'a i opaski oraz wersję iOS. Nie ma w nim klucza ani nazw urządzeń.
            # Więcej pomiarów
            - Szukaj najlepszego miejsca: im wyższy ton, tym lepiej leży iPhone. Podwójny ton to najlepsze miejsce do tej pory, a niski oznacza ruch.
            - Zmierz rytm opaski: przydaje się przy nowej opasce.
            # Ustawienia pomiarów
            - Tempo testu timera: ile razy szybciej biegnie czas w teście timera.
            - Tempo zegara na ekranie głównym: przyspiesza zwykłe sesje na próbę. Wyłącza się po zamknięciu aplikacji.
            - Czujnik i czułość: zostaw automatyczne, chyba że pomiary się nie udają.
            # Wysyłanie bez zatwierdzania
            Token GitHuba dodaje się w ustawieniach aplikacji.
            """
        case .gestures: """
            # Przypisane gesty
            Gesty przypisuje się w ustawieniach timera, stopera, zegara i dyktowania. Tu jest ich lista.
            # Kiedy działają gesty bez palców
            Wybiera się to w ustawieniach aplikacji. Dyktowanie i gesty z palcami zawsze wymagają otwartej aplikacji.
            # Usuwanie gestu
            Przy każdym przypisanym geście jest przycisk Usuń. Z VoiceOverem możesz też stanąć na nazwie gestu i wybrać czynność Usuń. Osobny przycisk na końcu listy usuwa wszystkie.
            # Gesty wspólne dla timerów
            Działają na trwający timer, a gdy żaden nie trwa, na ten, na którym ostatnio był fokus. Stoperów nie ruszają.
            # Gesty wspólne dla stoperów
            Działają na stoper, na którym jest fokus, a bez niego na ostatnio używany. Timerów nie ruszają.
            # Timery i stopery razem
            Jedna czynność: podaje czas trwającego timera i każdego biegnącego stopera.
            # Panel testowy
            Można go otworzyć własnym gestem, do sprawdzania gestów i pisania. Tylko mówi, co rozpoznał, a czynności wykonuje panel palców. Zamyka go przycisk Zamknij w lewym górnym rogu.
            # Szukanie iPhone'a
            iPhone dzwoni przez 20 sekund z własnego głośnika, także w trybie cichym i z podłączonymi słuchawkami. Muzyka na ten czas cichnie i też może zagrać z głośnika. Dzwonek jest tak głośny, jak ostatnio ustawiono głośnik iPhone'a.
            Dzwonienie kończy każda z tych rzeczy:
            - Przycisk Wyłącz dźwięk na całym ekranie, gdy tricky timer jest otwarty. Działa też stuknięcie dwa razy dwoma palcami i potarcie.
            - Przycisk głośności, w górę lub w dół. Gdy głośność jest już największa, naciśnij w dół.
            - Powiadomienie Tu jest iPhone: stuknij je dwukrotnie albo wybierz czynność Wyłącz dźwięk, także na zablokowanym ekranie.
            - Ponowne szukanie telefonu na opasce, ta sama czynność drugi raz albo otwarcie aplikacji.
            # Muzyka
            Steruje aplikacją Muzyka firmy Apple. Za pierwszym razem stuknij Pozwól na sterowanie muzyką. Innymi odtwarzaczami, na przykład Spotify, iOS nie pozwala sterować z naszej aplikacji.
            # Panel palców
            Na jednym panelu wykonuje się wszystkie gesty z palcami, zsuwa i rozsuwa palce oraz pisze znaki. Resztę ekranu obsługuje VoiceOver.
            - Otwórz go wybranym gestem albo przyciskiem Otwórz panel palców na karcie Więcej. Panel otworzy się nad każdym ekranem aplikacji. Wyjątkiem są ekrany testów.
            - Gest: połóż palce i wykonaj ruch. Dźwięk mówi, ile palców widzi aplikacja.
            - Znak: napisz go jednym palcem i oderwij palec. Po sekundzie aplikacja wykona jego czynność.
            - Czynności znaków wybierasz w pozycji Znaki pisane na panelu.
            - Panel zostaje otwarty do następnych gestów. Zamyka go potarcie dwoma palcami, przycisk Zamknij, ten sam gest albo minuta bez dotyku.
            # Zsuwanie i rozsuwanie palców
            - Przyłóż palce, chwilę odczekaj i zsuń je razem albo rozsuń. Jeden gest na jedno przyłożenie.
            - Z VoiceOverem te gesty działają tylko na panelu, bo poza nim dotyk należy do VoiceOvera.
            - Bez VoiceOvera zsunięcie i rozsunięcie dwóch palców działa na każdym ekranie aplikacji, bez otwierania panelu. Wyjątkiem są ekrany testów.
            - Na początku nie mają przypisanej czynności.
            # Próba liczby palców
            Gesty od dwóch do czterech palców są na listach od razu. Pięć palców nie na każdym iPhonie dociera do aplikacji, więc ich gesty pojawiają się dopiero po udanej próbie.
            - Na karcie Więcej otwórz Testy i stuknij Próba liczby palców.
            - Przyłóż pięć palców i oderwij je. Usłyszysz, ile palców dotarło i czy system przerwał dotyk.
            - Przyłóż pięć palców jeszcze raz i rozsuń je. Gdy usłyszysz nazwę gestu, próba się udała.
            - Zamknij panel potarciem dwoma palcami.
            # Testy i mimowolne gesty
            Są na karcie Więcej, w pozycji Testy i wysyłanie wyników.
            """
        case .tests: """
            # Do czego służy ten ekran
            Zbiera wszystkie testy: gesty bez dotykania ekranu, gesty na ekranie i osobną część dla każdej opaski.
            # Jak używać
            - Wybierz test i wykonaj go. Wyniki zapisują się same.
            - Wróć tutaj i zrób następny test, jeśli chcesz.
            - Na końcu wybierz Wyniki i wysyłanie, na samej górze ekranu Testy, i stuknij Wyślij wszystkie wyniki na GitHub.
            # Wysyłanie bez tokenu
            - Otworzy się strona GitHuba z gotowym raportem. Znajdź na niej przycisk Create i stuknij go.
            - Gdy raport jest długi, przycisków jest kilka: Wyślij część 1, część 2 i tak dalej. Wyślij każdą.
            - Wróć do aplikacji i stuknij Wyczyść wyniki, żeby następnym razem nie wysyłać tego samego.
            # Wysyłanie z tokenem
            Raport wysyła się od razu, a lista sama się czyści. Token dodaje się w ustawieniach aplikacji.
            # Co jest w raporcie
            Zgłoszenie jest publiczne. Zawiera próby, model iPhone'a i opaski oraz wersję iOS. Nie ma w nim tętna ani klucza opaski.
            """
        case .writing: """
            # Do czego służy ten ekran
            Każda litera, cyfra i znak może mieć swoją czynność, na przykład J może uruchamiać timer Gotowanie jajek. Machnięciem w górę lub w dół wybierasz czynność. Najpierw są Twoje timery i stopery, a potem czynności wspólne.
            # Jak pisać
            - Otwórz panel palców gestem, z karty Więcej albo z tego ekranu.
            - Napisz znak jednym palcem, na dużej części ekranu. Może mieć kilka kresek.
            - Oderwij palec. Sekunda bez dotyku kończy znak.
            - Znak z czynnością od razu ją wykonuje. Przy pozostałych aplikacja mówi tylko, co rozpoznała.
            # Podobne znaki
            Litera O i zero albo I i jedynka wyglądają tak samo. Wygrywa ten znak, który ma czynność. Dlatego z takiej pary przypisz tylko jeden.
            # Kropka i przecinek
            - Kropka to krótkie dotknięcie, a dwukropek to dwa dotknięcia, jedno nad drugim. Na panelu kropka działa dopiero wtedy, gdy ma czynność.
            - Przecinek to krótka kreska w dół i w lewo. Dłuższa to ukośnik.
            # Gdy aplikacja myli znaki
            Zrób próby po kolei: karta Więcej, Testy, Panel testowy. Aplikacja uczy się wtedy Twojego pisma.
            """
        case .padTest: """
            # Do czego służy ten ekran
            Sprawdza to samo, co rozumie panel palców: ruchy telefonu z trzymanymi palcami, zsuwanie i rozsuwanie oraz pisanie. Osobno są gesty TalkBacka z Androida, bo ich przesunięcia mylą się z pisaniem.
            # Jak zacząć
            - Wybierz pozycję z listy i stuknij dwukrotnie. Otworzy się panel na cały ekran, a aplikacja powie, co zrobić.
            - Na samej górze panelu są przyciski Zamknij i Następny. Cała reszta ekranu to panel, na którym dotyk trafia prosto do aplikacji.
            - Fokus od razu jest na panelu, więc możesz od razu wykonać gest. Usłyszysz Dobrze i liczbę palców albo Wyszło i nazwę tego, co aplikacja odczytała.
            - Gdy przytrzymasz palce przez pół sekundy, aplikacja powie, ile ich widzi.
            - Możesz powtarzać ten sam gest albo wybrać Następny, żeby przejść całą listę po kolei.
            # Zamykanie panelu
            Przycisk Zamknij jest w lewym górnym rogu. Poza samym pisaniem panel zamyka też potarcie dwoma palcami.
            # Obroty, odchylenia i pchnięcia z palcami
            - Połóż tyle palców, ile podaje nazwa. Usłyszysz tyle stuknięć, ile palców widzi aplikacja.
            - Nie odrywając ich, obróć telefon i wróć do pozycji początkowej.
            # Zsuwanie i rozsuwanie
            Przyłóż palce, chwilę odczekaj i dopiero wtedy je zsuń albo rozsuń.
            # Gesty TalkBacka
            - Przy gestach, które coś znaczą w TalkBacku, jest podane ich zwykłe działanie. Tutaj aplikacja tylko mówi, co rozpoznała.
            - Przesunięcie pod kątem, na przykład w górę, potem w prawo, wykonuje się jednym ruchem, bez odrywania palca.
            - Stuknięcia aplikacja ogłasza po krótkiej chwili, bo czeka, czy nie będzie następnego.
            - Cztery palce mogą uruchomić gest systemu iPhone'a. Usłyszysz wtedy, że system przerwał dotyk.
            # Pisanie
            - Pisz jednym palcem, dużą literę lub małą pisaną. Najlepiej na dużą część ekranu.
            - Znak można pisać kilkoma kreskami. Sekunda bez dotyku kończy znak.
            - Dowolna litera, cyfra lub znak: aplikacja mówi, co rozpoznała, na przykład A jak Adam.
            - Po kolei: aplikacja podaje, co napisać, i od razu przechodzi dalej. Wie, co miało powstać, więc zapamiętuje sześć ostatnich prób każdego znaku i uczy się Twojego pisma.
            - Zapomnij moje pismo: usuwa zapamiętane próby. Są tylko na tym iPhonie, a do raportu trafiają kreski z ostatnich prób.
            - Polskich liter, na przykład Ą i Ł, jeszcze nie ma.
            """
        case .diagnostics: """
            # Do czego służy ten ekran
            Sprawdza, które ruchy telefonu, używane jako gesty, zdarzają się same, gdy iPhone jest w kieszeni. Gesty wykonywane z iPhone'em w ręce się nie liczą.
            # Jak używać
            - Włącz przełącznik na górze. Może zostać włączony na stałe.
            - Przed włożeniem do kieszeni zablokuj iPhone'a i trzymaj go przez 3 sekundy portem ładowania do góry. Dźwięk oznacza, że liczenie trwa.
            - Włóż iPhone'a do kieszeni tak samo, portem do góry.
            - Po wyjęciu trzymaj go chwilę jak zwykle, portem w dół, albo go odblokuj. Drugi dźwięk oznacza koniec liczenia.
            - Nie zamykaj aplikacji w przełączniku aplikacji. Czekanie na włożenie też zużywa trochę baterii.
            # Co się nie liczy
            - Pierwsze i ostatnie 5 sekund, bo to ruchy przy wkładaniu i wyjmowaniu.
            - iPhone odłożony na stół: po minucie zupełnego bezruchu liczenie kończy się bez dźwięku.
            - Wyniki sprzed wersji 6.3, bo były w nich także gesty celowe.
            # Gesty w kieszeni
            Liczenie nie wyłącza gestów. Ruch w kieszeni może więc nadal wykonać przypisaną czynność.
            # Raport
            Gesty są ułożone od najczęstszych. Przełącznik przy geście decyduje, czy aplikacja ma na niego reagować.
            # Wysyłanie
            Wyślij raport na GitHub wysyła wyniki razem z pomiarami ruchów, bez godzin. Wspólny raport z ekranu Testy zawiera same liczby. Zgłoszenie jest publiczne.
            """
        case .gestureTest: """
            # Do czego służy ten ekran
            Sprawdza, czy aplikacja dobrze rozpoznaje ruchy telefonu bez palców na ekranie. Ruchy z palcami są w pozycji Panel testowy.
            # Jak używać
            - Włącz test i wybierz jeden gest albo Wszystkie gesty.
            - Kalibruj pozycję pionową, trzymając telefon tak, jak zwykle.
            - Wykonuj gesty. Liczba prób jest przy każdym z nich.
            # Praca w tle
            Na zablokowanym ekranie test działa dalej, dopóki go nie wyłączysz. Zużywa to baterię, a dźwięki słychać także w trybie cichym.
            # Wyniki
            Wysyła się je z ekranu Testy, razem z wynikami innych testów.
            """
        }
    }
}
