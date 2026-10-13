# Dead Bug app

Flutter app for Android (the phone, for logging workouts) and the web (the laptop, for
building plans). App ID `com.plestrange.deadbug`.

So far: a Workouts tab (your plans, read-only) and an Exercises tab (search the library,
view instructions, add your own note). The workout builder and workout logging come next.

## Run it

Start the API first (see `../api/README.md`), then:

```sh
cp dev.example.json dev.json   # once; put the API's dev key in it
flutter run -d chrome --dart-define-from-file=dev.json
```

or, to open it in any browser at http://localhost:5050:

```sh
flutter run -d web-server --web-port 5050 --dart-define-from-file=dev.json
```

Avoid port 5000 on a Mac (AirPlay uses it).

## Checks

```sh
flutter test
dart analyze
dart format lib test
```

`test/names_test.dart` checks exercise name matching against the same cases as the API
(`../shared/exercise-name-key-cases.json`).

## Layout

| Path | What |
|---|---|
| `lib/api/` | HTTP client for the API |
| `lib/models/` | Exercises and workouts, parsed from the API's JSON |
| `lib/providers.dart` | Riverpod providers that load data |
| `lib/screens/` | One file per screen |
| `lib/router.dart` | Routes and the bottom tabs (go_router) |
| `lib/names.dart` | Exercise name matching, the Dart twin of the API's |
