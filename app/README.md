# Dead Bug app

Flutter app for Android (the phone, for logging workouts) and the web (the laptop, for
building plans). App ID `com.plestrange.deadbug`.

So far:
- **Workouts:** your plans, and the workout builder (new, edit). Everything on the editor
  screen saves together as a new version; editing a shared block updates the other
  workouts using it, unless you make a separate copy. Archive a workout to hide it from the
  list (it's kept, under Archived), or delete it; history keeps the sessions that used it.
- **Exercises:** search the library, view instructions, add your own note. New custom
  exercises can be created from the builder's exercise picker.

- **Running a workout:** a guided screen, one step at a time, with automatic timers and
  sound cues that keep going with the screen locked; skip, swap and reorder on the fly.
- **History:** finished workouts by week, or on a month calendar on wide screens. Log a past
  workout as planned, edit one afterwards, or delete one (with signal).

Sessions are saved on the phone first (as JSON documents via shared_preferences) and uploaded
from an outbox when there's signal, so a workout survives losing signal or the app being
killed. Workouts seen once with signal can start offline. See
[../docs/architecture.md](../docs/architecture.md) for how this fits with the API.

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

Maps work on a local web build without a key. A phone build that uses a local API shows a
loop's line without the streets, unless the map key is in `../api/.env` as `DEADBUG_MAP_KEY`.

## App icon

The icon's SVG sources and the script that renders its Android and web PNGs are in
[icon/](icon/README.md).

## Production

Production builds sign in with Google and use the deployed API. Their settings are in
`prod.json` (not committed; it names the Firebase project), made from Terraform's outputs:

```sh
./tool/make_prod_config.sh                  # writes prod.json
./tool/deploy_web.sh                        # the laptop app → Firebase Hosting
flutter build apk --debug --dart-define-from-file=prod.json
adb install -r build/app/outputs/flutter-apk/app-debug.apk   # -r keeps the phone's data
```

A push to `main` that changes `app/` is tested and the laptop app published by GitHub Actions
(`.github/workflows/app.yml`). The phone app is always installed by hand.

Never use `flutter install` to update the phone: it uninstalls first, deleting anything not
yet uploaded.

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
| `lib/editor/` | The workout builder: editable drafts, pickers, the editor screen |
| `lib/sessions/` | Workouts as performed: the session model, the step-by-step flow, local storage, the upload outbox, and the workout screen |
| `lib/timer/` | The automatic timer, sound cues, and keeping it running with the screen locked |
| `lib/history/` | History (week list and calendar), logging and editing past workouts |
| `lib/router.dart` | Routes and the bottom tabs (go_router) |
| `lib/names.dart` | Exercise name matching, the Dart twin of the API's |
