import Foundation

/// Pomoc do ekranów, pisana jak w Markdownie: „# ” to nagłówek, „- ” punkt, a reszta to akapity.
enum HelpPage: String, CaseIterable, Identifiable {
    case main, timer, band, bluetooth, measure, gestures, gestureTest

    enum Block: Equatable {
        case heading(String), item(String), paragraph(String)
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .main: "Pomoc: ekran główny"
        case .timer: "Pomoc: ustawienia timera"
        case .band: "Pomoc: opaska"
        case .bluetooth: "Pomoc: sterowanie przez Bluetooth"
        case .measure: "Pomoc: pomiary i testy"
        case .gestures: "Pomoc: gesty"
        case .gestureTest: "Pomoc: test gestów"
        }
    }

    var blocks: [Block] {
        text.split(separator: "\n").map { line in
            if line.hasPrefix("# ") { return .heading(String(line.dropFirst(2))) }
            if line.hasPrefix("- ") { return .item(String(line.dropFirst(2))) }
            return .paragraph(String(line))
        }
    }

    private var text: String {
        switch self {
        case .main: """
            # Do czego służy ten ekran
            Są tu trzy timery. Każdy ma własny czas, interwały i dźwięki.
            # Jak zacząć sesję
            - Stuknij timer, żeby go wybrać, a potem przycisk Rozpocznij.
            - Możesz też stuknąć ekran dwa razy dwoma palcami. Ten sam gest wstrzymuje i wznawia sesję.
            # Czynności timera
            Machnij na timerze w górę lub w dół, żeby wybrać czynność, i stuknij dwukrotnie.
            - Rozpocznij: wybiera timer i od razu zaczyna sesję.
            - Ustawienia timera: czas, interwały, finisz i dźwięki.
            - Test: automatyczne sprawdzenie wibracji opaski. Jest dostępny przy sterowaniu przez Bluetooth.
            - Wstrzymaj i Zakończ: podczas sesji.
            # Przyciski na górze
            - Opaska: wibracje na opasce lub zegarku.
            - Gesty: diagnostyka gestów wykonywanych telefonem.
            """
        case .timer: """
            # Jak zmieniać ustawienia
            Machnij na pozycji w górę lub w dół. Bez VoiceOvera stuknij ją i wybierz z listy. Zmiany zapisują się same.
            # Czas
            Machnięcie zmienia czas o 5 minut. Podwójne stuknięcie otwiera pokrętła z dokładnością do minuty.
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
            """
        case .band: """
            # Do czego służy ten ekran
            Opaska lub zegarek może wibrować razem z sygnałami timera. Tu wybierasz, jak wygląda każda wibracja.
            # Dwa sposoby działania
            - Przez powiadomienia: działa z opaskami różnych firm. Sygnały różnią się tylko liczbą wibracji.
            - Przez Bluetooth: działa z opaskami Xiaomi i Redmi, po podaniu klucza. Sygnały różnią się rodzajem wibracji. Włącza się go na ekranie Sterowanie przez Bluetooth.
            # Wibracje przy sterowaniu przez Bluetooth
            Są dwa rodzaje: krótkie stuknięcie i seria bzyknięć. Sygnał składa się z części od największej do najmniejszej.
            - Przykład: 16 minut to wibracja na dziesięć minut, potem na pięć i na minutę.
            - Finisz zaczyna się od stuknięcia, po którym są pary bzyknięć.
            - Koniec to jedna długa seria. Wybierasz jej czas.
            - Dłuższy czas ma zawsze więcej bzyknięć, żeby sygnały się nie myliły. Dlatego lista wyboru zależy od poprzednich pozycji.
            - Przerwa oddziela części jednego sygnału.
            Podwójne stuknięcie pozycji odtwarza jej wibrację na opasce.
            # Kiedy opaska wibruje
            O tym decydują interwały i finisz w ustawieniach timera.
            # Wibracje przez powiadomienia
            - Liczba wibracji to liczba powiadomień wysłanych na opaskę.
            - Gdy opaska gubi wibracje, zwiększ odstęp między nimi.
            - Zmiany działają od następnego rozpoczęcia lub wznowienia sesji.
            - Przy próbie zablokuj telefon. Pierwsza wibracja przyjdzie po 10 sekundach.
            # Gdy opaska nie wibruje przez powiadomienia
            - Połącz opaskę z iPhone'em w aplikacji jej producenta.
            - W Ustawieniach iPhone'a wybierz Bluetooth, Więcej informacji przy opasce i włącz „Udostępniaj powiadomienia systemowe”. Niektóre opaski nie mają tej pozycji.
            - W aplikacji producenta włącz powiadomienia i zaznacz tiny timer. Jeśli go tam nie ma, najpierw wyślij próbę.
            - Wyłącz tryb Nie przeszkadzać na opasce i tryb skupienia na iPhonie.
            # Gdy opaska nie wibruje przez Bluetooth
            - Zamknij aplikację producenta, bo może przejąć opaskę.
            - Na ekranie Sterowanie przez Bluetooth wybierz Połącz ponownie.
            - Nie zamykaj tiny timer w przełączniku aplikacji podczas sesji.
            """
        case .bluetooth: """
            # Do czego służy ten ekran
            Aplikacja może sterować wibracjami opaski Xiaomi lub Redmi bez powiadomień. Dzięki temu są różne rodzaje wibracji. Sprawdzono to na Redmi Band Pro.
            # Co się zmienia po włączeniu
            - Dźwięki sesji odtwarza sama aplikacja, także przy zablokowanym ekranie i w trybie cichym.
            - Nie zamykaj tiny timer w przełączniku aplikacji podczas sesji.
            - Gdy opaska się rozłączy, sygnały przychodzą jako zwykłe powiadomienia.
            # Klucz opaski
            Opaska przyjmuje polecenia tylko z kluczem. Ma go aplikacja Mi Fitness.
            - Wybierz Znajdź klucz w plikach Mi Fitness.
            - W oknie, które się otworzy, wybierz Przeglądaj, Na moim iPhonie, Mi Fitness i Otwórz.
            - Możesz też skopiować klucz i wybrać Wklej klucz ze schowka.
            Klucz zostaje tylko na tym iPhonie. Zmienia się, gdy usuniesz opaskę z aplikacji Xiaomi.
            # Pomiary i testy
            iPhone położony na opasce sprawdza jej wibracje i dobiera ustawienia.
            """
        case .measure: """
            # Do czego służy ten ekran
            iPhone leży na opasce, mierzy jej wibracje i sprawdza, czy zgadzają się z sygnałami timera. Mikrofon mierzy tylko siłę drgań, a dźwięk nie jest nagrywany.
            # Przygotowanie
            - Zdejmij opaskę i połóż ją na czymś miękkim, na przykład na złożonym ręczniku.
            - Zamknij Mi Fitness, wstrzymaj muzykę i zadbaj o ciszę.
            - Wybierz Test automatyczny i połóż iPhone'a na opasce.
            # Podczas testu
            - Niczego nie musisz dotykać. Test trwa zwykle do pół godziny.
            - Gdy weźmiesz iPhone'a do ręki, pomiar się wstrzyma. Po odłożeniu ruszy dalej.
            - Stuknięcie ekranu dwa razy dwoma palcami zatrzymuje pomiar.
            # Po teście
            - Gra melodia: rosnąca, gdy się udało, opadająca, gdy nie. Milknie, gdy podniesiesz iPhone'a.
            - Potem słychać wynik i otwiera się strona GitHuba z gotowym raportem. Zatwierdź go przyciskiem Create.
            - Po powrocie do aplikacji usłyszysz, czy raport dotarł.
            # Co jest w raporcie
            Zgłoszenie jest publiczne. Zawiera pomiary, model iPhone'a i opaski oraz wersję iOS. Nie ma w nim klucza ani nazw urządzeń.
            # Więcej pomiarów
            - Szukaj najlepszego miejsca: im wyższy ton, tym lepiej leży iPhone. Podwójny ton to najlepsze miejsce do tej pory, a niski oznacza ruch.
            - Test sesji: przyspieszona sesja timera wybranego na ekranie głównym.
            - Zmierz rytm opaski: przydaje się przy nowej opasce.
            # Ustawienia pomiarów
            - Tempo testu sesji: ile razy szybciej biegnie zegar w teście sesji.
            - Tempo zegara na ekranie głównym: przyspiesza zwykłe sesje na próbę. Wyłącza się po zamknięciu aplikacji.
            - Czujnik i czułość: zostaw automatyczne, chyba że pomiary się nie udają.
            # Wysyłanie bez zatwierdzania
            Nie jest konieczne. Wymaga jednorazowego tokenu GitHuba, który pozwala aplikacji dodawać raporty.
            - Wybierz Utwórz token na GitHubie.
            - Na stronie zaznacz Only select repositories i timer-masazysty.
            - Wybierz Generate token, skopiuj go, wróć tutaj i wybierz Wklej token ze schowka.
            """
        case .gestures: """
            # Do czego służy ten ekran
            Sprawdza, które gesty wykonywane telefonem zdarzają się same podczas zwykłego używania.
            # Jak używać
            - Włącz diagnostykę na kilka godzin i używaj telefonu jak zwykle.
            - Nie zamykaj aplikacji w przełączniku aplikacji. Diagnostyka zużywa baterię.
            # Raport
            Gesty są ułożone od najczęstszych. Przełącznik przy geście decyduje, czy aplikacja ma na niego reagować.
            # Wysyłanie
            Zgłoszenie na GitHubie jest publiczne. Zawiera raport i pomiary ruchów, bez godzin.
            """
        case .gestureTest: """
            # Do czego służy ten ekran
            Sprawdza, czy aplikacja dobrze rozpoznaje gesty, które wykonujesz celowo.
            # Jak używać
            - Włącz test i wybierz jeden gest albo Wszystkie gesty.
            - Kalibruj pozycję pionową, trzymając telefon tak, jak zwykle.
            - Wykonuj gesty. Liczba prób jest przy każdym z nich.
            # Praca w tle
            Na zablokowanym ekranie działają gesty bez palców, dopóki nie wyłączysz testu. Zużywa to baterię, a dźwięki słychać także w trybie cichym.
            # Log
            Zgłoszenie jest publiczne. Zawiera ruchy telefonu, jego model i wersję iOS. Gdyby opis na stronie był pusty, wklej go, bo log jest w schowku.
            """
        }
    }
}
