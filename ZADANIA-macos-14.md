# ZADANIA — paczki macOS dla macOS 14 (Sonoma)

## CO

Paczki macOS (Intel i ARM) uruchamiają się na macOS 14. Każdy plik Mach-O w aplikacji ma minimalną wersję systemu (`minos`) nie wyższą niż 14.0. Powód: Maki Intel, które kończą się na macOS 14.8, nie uruchamiają wydań do 1.7.2.

Pomiar 1.7.2 (opublikowane ZIP-y, `llvm-objdump --private-headers`): Qt 12.0, ale `minos 15.0` mają program, wtyczka QMYSQL, `libssl` i `libcrypto` (Intel; `libmariadb` 14.0), w ARM pięć plików, w tym OpenSSL 4. Przyczyny: CI nie ustawia celu wdrożenia, a biblioteki z brew na runnerze `macos-15` są zbudowane pod macOS 15.

## GOTOWE GDY

1. W pobranej paczce Intel i ARM każdy plik Mach-O ma `minos` ≤ 14.0.
2. Pakowanie przerywa się z listą plików, gdy którykolwiek składnik ma `minos` wyższy niż `MACOSX_DEPLOYMENT_TARGET`.
3. OpenSSL i MariaDB Connector/C powstają ze źródeł o przypiętej sumie SHA-256; zła suma przerywa budowanie.
4. Sonda QMYSQL w CI łączy się z prawdziwym serwerem MariaDB przez biblioteki zbudowane w tym przebiegu (nie z brew).
5. Biblioteki z pobranej paczki (Intel pod Rosettą i ARM) łączą się z bazą produkcyjną; notaryzacja i `stapler` przechodzą jak w 1.7.1.

## SPRAWDZĘ TAK

| Punkt | Sprawdzenie |
|---|---|
| 1 | `llvm-objdump --macho --private-headers` na ZIP-ach z CI i z wydania |
| 2 | Bramka uruchomiona na paczce 1.7.2 ma być czerwona (5 plików), na nowej zielona |
| 3 | Skrypt sprawdza sumę `shasum -a 256 -c`; próba ze złą sumą lokalnie |
| 4 | Dziennik kroku: `PASS` sondy, linia „Połączono z serwerem … TLS: …”, `otool -L` wtyczki i `libmariadb` bez ścieżek brew |
| 5 | Mały program w kopii paczki (`Contents/MacOS`, więc `@executable_path` jak w aplikacji) łączy się z bazą; `spctl` i `stapler validate` na pobranym DMG |

## BRZEGI

- Uruchomienia na żywym macOS 14 nie ma czym zrobić: GitHub wycofał runnery `macos-14` 2.11.2026, a maszyny z 14 nie mamy. Dowód = punkt 1 i 2 oraz test na nowszym systemie (punkt 5). Pierwsze uruchomienie na 14.8 robi odbiorca.
- ARM przechodzi z OpenSSL 4 (butelka brew w 1.7.2) na OpenSSL 3.5 LTS — obie architektury dostają tę samą wersję.
- `libmariadb` ze źródeł ma domyślne ustawienia Connector/C 3.4. `mysql_native_password` jest wbudowane jak dotąd; wtyczki dynamiczne (np. `caching_sha2_password`) nie trafiają do paczki, tak jak przy brew.
- Wkompilowany katalog wtyczek `libmariadb` wskazuje katalog runnera, jak przy brew — u użytkownika nie istnieje.

## POZA

- Cel 12.0 lub 13.0 (Qt 6.8 pozwala na 12.0).
- Pamięć podręczna zbudowanych bibliotek w CI (+ok. 5 min na zadanie macOS).
- Windows i Debian.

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
