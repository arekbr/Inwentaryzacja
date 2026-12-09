# ZADANIA — paczki macOS dla macOS 14 (Sonoma)

## CO

Paczki macOS (Intel i ARM) uruchamiają się na macOS 14. Każdy plik Mach-O w aplikacji ma minimalną wersję systemu (`minos`) nie wyższą niż 14.0. Powód: Maki Intel, które kończą się na macOS 14.8, nie uruchamiają wydań do 1.7.2.

Pomiar 1.7.2 (opublikowane ZIP-y, `llvm-objdump --private-headers`): Qt 12.0, ale `minos 15.0` mają program, wtyczka QMYSQL, `libssl` i `libcrypto` (Intel; `libmariadb` 14.0), w ARM pięć plików, w tym OpenSSL 4. Przyczyny: CI nie ustawia celu wdrożenia, a biblioteki z brew na runnerze `macos-15` są zbudowane pod macOS 15.

## GOTOWE GDY

1. W pobranej paczce Intel i ARM każdy plik Mach-O ma `minos` ≤ 14.0.
2. Pakowanie przerywa się z listą plików, gdy którykolwiek składnik ma `minos` wyższy niż `MACOSX_DEPLOYMENT_TARGET` albo ładuje bibliotekę spoza paczki i systemu (np. z katalogu runnera).
2a. `libmariadb` zachowuje się jak w 1.7.2: bez wymuszonego TLS (`DEFAULT_SSL_VERIFY_SERVER_CERT=OFF`, w 1.7.2 brak napisu `MARIADB_TLS_DISABLE_PEER_VERIFICATION` w binarce). Przy `ON` Connector/C 3.4 sam włącza TLS z weryfikacją certyfikatu (`plugins/auth/my_auth.c`), czyli zmienia zachowanie wobec istniejących serwerów.
3. OpenSSL i MariaDB Connector/C powstają ze źródeł o przypiętej sumie SHA-256; zła suma przerywa budowanie.
4. Sonda QMYSQL w CI łączy się z prawdziwym serwerem MariaDB przez biblioteki zbudowane w tym przebiegu (nie z brew).
5. Biblioteki z pobranej paczki (Intel pod Rosettą i ARM) łączą się z bazą produkcyjną; notaryzacja i `stapler` przechodzą jak w 1.7.1.

## SPRAWDZĘ TAK

| Punkt | Sprawdzenie |
|---|---|
| 1 | `llvm-objdump --macho --private-headers` na ZIP-ach z CI i z wydania |
| 2 | Bramka uruchomiona na paczce 1.7.2 ma być czerwona (5 plików), na nowej zielona; kopia 1.7.2 z zależnością przestawioną na katalog runnera ma być czerwona |
| 2a | Skrypt odrzuca `libmariadb` z napisem `MARIADB_TLS_DISABLE_PEER_VERIFICATION`; mała sonda z kopii paczki łączy się z bazą produkcyjną bez TLS, jak biblioteka z 1.7.2 |
| 3 | Skrypt sprawdza sumę `shasum -a 256 -c`; próba ze złą sumą lokalnie |
| 4 | Dziennik kroku: `PASS` sondy, linia „Połączono z serwerem … TLS: …”, `otool -L` wtyczki i `libmariadb` bez ścieżek brew |
| 5 | Mały program w kopii paczki (`Contents/MacOS`, więc `@executable_path` jak w aplikacji) łączy się z bazą; `spctl` i `stapler validate` na pobranym DMG |

## BRZEGI

- Uruchomienia na żywym macOS 14 nie ma czym zrobić: GitHub wycofał runnery `macos-14` 2.11.2026, a maszyny z 14 nie mamy. Dowód = punkt 1 i 2 oraz test na nowszym systemie (punkt 5). Pierwsze uruchomienie na 14.8 robi odbiorca.
- ARM przechodzi z OpenSSL 4 (butelka brew w 1.7.2) na OpenSSL 3.5 LTS — obie architektury dostają tę samą wersję.
- `libmariadb` ze źródeł: domyślne ustawienia Connector/C 3.4 poza `DEFAULT_SSL_VERIFY_SERVER_CERT=OFF` (punkt 2a). `mysql_native_password` jest wbudowane jak dotąd; wtyczki dynamiczne (np. `caching_sha2_password`) nie trafiają do paczki, tak jak przy brew.
- Wkompilowany katalog wtyczek `libmariadb` wskazuje katalog runnera, jak przy brew — u użytkownika nie istnieje.

- Bramka ścieżek pomija nieużywane sterowniki Qt SQL z aqt (ODBC, PostgreSQL, Mimer): od dawna wskazują biblioteki z maszyny budującej Qt, a aplikacja ich nie ładuje.

## ROZSZERZENIE ZAKRESU

- CI Windows: kontrola negatywna importów usuwała `z.dll`, którego od zlib 1.4 w vcpkg (12.2026) w paczce nie ma — krok padał i blokował wydanie. Teraz usuwa `Qt6Core.dll`. Sama paczka Windows bez zmian w skryptach; przebudowa idzie na bieżącym vcpkg.

## POZA

- Cel 12.0 lub 13.0 (Qt 6.8 pozwala na 12.0).
- Pamięć podręczna zbudowanych bibliotek w CI (+ok. 5 min na zadanie macOS).
- TLS w połączeniach z bazą na macOS (wymaga decyzji i testu wobec certyfikatu serwera).
- Usunięcie nieużywanych sterowników SQL z paczki.
- Debian.

## ZAŁOŻENIA

- Brew na runnerze zostaje tylko do serwera testowego MariaDB w sondzie, nie do bibliotek w paczce.

## Warstwy dodawane

| CO dodaję | PO CO dziś | PROSTSZE ODRZUCONE, BO |
|---|---|---|
| Budowanie OpenSSL 3.5.10 i Connector/C 3.4.11 ze źródeł w `ci/build-qt-mysql-plugin-macos.sh` | Butelki brew na runnerze `macos-15` mają `minos 15.0` (pomiar 1.7.2) | Butelki brew dla Sonomy: Homebrew wycofuje wsparcie Sonomy i Intela, nie przypniemy sumy. Przepisanie `minos` w gotowej binarce: dyld uwierzy, a biblioteka może wołać API z 15. `WITH_SSL=OFF`: połączenia bez TLS dla wszystkich |
| Serwer MariaDB na runnerze macOS dla sondy | Zachowanie nowych bibliotek (TLS, uwierzytelnianie), nie samo ładowanie | Sama sonda ładowania wtyczki nie dotyka OpenSSL ani protokołu |

## Przyrosty

| # | Zakres | Sprawdzenie |
|---|---|---|
| P1 | Zależności ze źródeł, cel 14.0 w workflow, wtyczka na nowych bibliotekach | CI gałęzi zielone, `minos` w artefaktach (punkt 1) |
| P2 | Bramka `minos` w `ci/package-macos.sh` | Punkt 2 |
| P3 | Sonda z serwerem MariaDB w CI | Punkt 4 |
| P4 | `workflow_dispatch` z notaryzacją, test na maku | Punkt 5 |
| P5 | Wydanie 1.7.3 | Tag, kontrola opublikowanych plików (punkt 1 i 5) |

## Stan 08.12.2026 20:1x (punkt wznowienia)

- Gałąź `fix/macos-14` (7 commitów nad `origin/dev`, wersja 1.7.3 w `version.txt`), nic nie scalone, brak tagu i wydania.
- Przebieg 48132474023 (`87a8978`): Debian, Windows, macOS Intel zielone (Intel z notaryzacją); ARM padł na sondzie: `Access denied for user 'inw'@'localhost'` (anonimowe konto z `mariadb-install-db`) — środowisko testowe, nie produkt. Poprawka `9ba7ca7`, przebieg 48138327584.
- Paczka Intel z 48132474023 sprawdzona na maku (macOS 27, kopia z flagą kwarantanny): DMG i aplikacja `accepted`, `Notarized Developer ID`, Team ID zgodny; bramka: 26 plików Mach-O, `minos` ≤ 14.0, zależności tylko z paczki i systemu; 0 importów słabych w programie, wtyczce, `libmariadb`, `libssl`, `libcrypto` (kontrola pozytywna: QtCore ma 5); `libmariadb` 3.4.11 bez napisu weryfikacji TLS.
- Do zrobienia: (1) sonda C z kopii paczki Intel do bazy produkcyjnej pod Rosettą, porównanie 1:1 z 1.7.2 (1.7.2: klient 3.4.10, bez TLS, 1871 eksponatów); (2) prawdziwa aplikacja pod Rosettą (OK w oknie konfiguracji przez API dostępności procesu, odczyt listy z drzewa dostępności); (3) po zielonym 48138327584: PR do `dev`, PR `dev` → `main`, tag `v1.7.3`, kontrola opublikowanych plików; (4) wpisanie wyniku w tę kartę.

## Stan 08.12.2026 20:3x

- (1) zrobione, punkt 5 dla Intela: ten sam program sondy (x86_64, pod Rosettą), te same zapytania, konto tylko do odczytu. Biblioteki 1.7.2: klient 3.4.10, serwer 11.8.9, bez TLS, 1871. Biblioteki 1.7.3 Intel z 48132474023: klient 3.4.11, serwer 11.8.9, bez TLS, 1871. Różni się tylko wersja klienta.
- (2) zrobione, z zastrzeżeniem metody: aplikacja 1.7.3 Intel (kopia z 48132474023, bez kwarantanny, podpis `codesign --verify --deep --strict` OK) pod Rosettą, ustawienia z kopii (`CFFIXED_USER_HOME`). Drzewo dostępności Qt nie pokazuje okien (aplikacja jest własnym dzieckiem, `AXFocusedWindow` = aplikacja), więc przycisku OK nie dało się znaleźć ani odczytać listy. Zamiast tego Return wysłany do procesu (`CGEventPostToPid`). Dowód: przed Return 0 połączeń z bazą, po Return połączenie TCP z serwerem bazy `ESTABLISHED`; proces ma załadowane z paczki `libqsqlmysql`, `libmariadb`, `libssl`, `libcrypto`; główny wątek przeszedł z `QDialog::exec` do `QCoreApplication::exec` (brak okna błędu); po zamknięciu w kopii ustawień zapisał się stan okna listy (`splitter`). Liczby eksponatów w oknie nie odczytano (brak drzewa dostępności i zgody na nagrywanie ekranu); 1871 z tymi bibliotekami daje sonda z (1).
- 48138327584: Debian i Windows zielone, ARM anulowany przez GitHub („not acquired by Runner … capacity constraints” dla macOS arm64), czyli bez wyniku sondy ARM. Sondę ARM sprawdza CI pull requestu do `dev`.

## Wynik — wydanie 1.7.3 (09.12.2026)

- PR #51 → `dev` (`1762cf3`), PR #52 `dev` → `main` (`331f8c1`), tag `v1.7.3`, wydanie opublikowane 09.12 07:54 UTC, 7 plików. Zadania macOS ARM pięć razy nie dostały maszyny od GitHuba („not acquired by Runner … capacity constraints”) i raz `hdiutil verify` dało „Resource temporarily unavailable”; każde przeszło po ponowieniu, bez zmian w kodzie.
- Punkt 1: opublikowane ZIP-y Intel i ARM, `llvm-objdump --macho --private-headers`: po 26 plików Mach-O, najwyższy `minos` 14.0 (21 × 12.0, 5 × 14.0). Ta sama metoda na ZIP-ach 1.7.2: Intel 4 pliki, ARM 5 plików z `minos 15.0`.
- Punkt 2: bramka na aplikacji z opublikowanych DMG Intel i ARM: 26 plików, wszystkie ≤ 14.0, zależności tylko z paczki i systemu.
- Punkt 2a i 5: biblioteki z opublikowanych DMG (Intel pod Rosettą, ARM natywnie), ten sam program sondy, konto tylko do odczytu: klient 3.4.11, bez TLS, 1871 eksponatów, jak 1.7.2.
- Punkt 4: sonda ARM w CI: `PASS`, „Połączono z serwerem 11.8.10-MariaDB — TLS: brak”.
- Punkt 5: oba DMG pobrane z flagą kwarantanny: `spctl` `accepted`, `Notarized Developer ID`, `stapler validate` OK, aplikacja w DMG `accepted`, Team ID zgodny.
- Na żywym macOS 14 nieuruchomione (brak maszyny i runnerów). Pierwsze uruchomienie na 14.8 robi odbiorca.

| # | Stan |
|---|---|
| P1 | zrobione |
| P2 | zrobione |
| P3 | zrobione |
| P4 | zrobione (Intel z notaryzacją, `workflow_dispatch` 48132474023; ARM z notaryzacją w wydaniu) |
| P5 | zrobione |
