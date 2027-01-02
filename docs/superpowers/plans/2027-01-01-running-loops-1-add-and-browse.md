# Running loops, part 1: add and browse — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a loop from a GPX file, and see your loops with a street map, on the phone and the web.

**Architecture:** A `loops` table behind `/loops`. The app reads the GPX on the device and sends only the name, distance and points. Maps are `flutter_map` with Stadia tiles; the loop's line draws with or without them. The API gives the phone the map key after sign-in. Two pull requests: the key (Task 1), then loops (Tasks 2–6).

**Tech Stack:** FastAPI, SQLAlchemy, Alembic, Postgres; Flutter, Riverpod, go_router, `flutter_map` 8.4, `latlong2`, `file_selector` 1.1, `xml` 7.

**Spec:** `docs/superpowers/specs/2027-01-01-running-loops-design.md`. This is part 1 of its "Order". Parts 2 (loop on a run, reminder, charts) and 3 (choosing from Plan) get their own plans once this is merged. Until part 2, loops show no run counts, last run, best time or charts.

## Global Constraints

- Made-up routes only in tests, renders and docs, near latitude 0, longitude 0. Never commit or copy anything from `tmp/loops/*.gpx`.
- Coordinates, tile addresses and file contents never reach the error log.
- From a file, only points and the route's name (to prefill the name field) are used. Times, heart rate and elevation never leave the device.
- A loop's points can't be changed after saving.
- Tiles are cached only on the device, at most 100 MB, for as long as their headers allow.
- Every map shows "© Stadia Maps © OpenMapTiles © OpenStreetMap", linked to `https://stadiamaps.com/attribution/`, `https://openmaptiles.org/` and `https://www.openstreetmap.org/copyright`.
- The Stadia key is only in Secret Manager, the API and signed-in phones: never in the repo, GitHub, Terraform's state, any build, or a log. On the phone it's sent as a header, never in an address.
- `flutter test` and `flutter build` run through `heavy`, in the background, one at a time.

## Review Focus

- A file that isn't a route (a photo, an empty file, only waypoints): a clear message, nothing saved. Task 3, 5.
- Save tapped twice, or retried after a timeout: one loop. Task 2, 5.
- Distance shown rounded and left alone: the exact distance is saved, not the rounded one. Task 5.
- Tiles fail (no signal, no key, monthly limit reached): the line still shows, and nothing is logged. Task 4.
- A watch file with thousands of points: it's accepted and thinned, and its distance is from every point. Task 3.

## Files

| File | Holds |
|---|---|
| `api/src/deadbug_api/models/loops.py` | `Loop` |
| `api/src/deadbug_api/schemas/loops.py` | `LoopIn`, `LoopUpdate`, `LoopOut` |
| `api/src/deadbug_api/routers/loops.py` | `/loops` |
| `app/lib/loops/gpx.dart` | Reading a GPX file |
| `app/lib/loops/loop.dart` | `Loop`, `loopsProvider`, saving |
| `app/lib/loops/map_tiles.dart` | The map provider: addresses, key, attribution |
| `app/lib/loops/loop_map.dart` | `LoopMap` |
| `app/lib/loops/loops_screen.dart`, `loop_screen.dart`, `add_loop_screen.dart` | The three screens |

---

### Task 1: The map key from the API (its own pull request)

Branch `feature/map-key`, merged and live before the loops pull request.

**Files:**
- Create: `infra/maps.tf`, `api/src/deadbug_api/routers/map_key.py`, `api/src/deadbug_api/schemas/map_key.py`, `api/tests/test_api_map_key.py`
- Modify: `infra/api.tf`, `infra/README.md`, `api/src/deadbug_api/config.py`, `api/src/deadbug_api/main.py`, `api/src/deadbug_api/schemas/__init__.py`, `docs/architecture.md`

**Interfaces:**
- Produces: `GET /map-key` → `MapKey {key: str | null}`, null when none is set; `settings.map_key: SecretStr | None`, from `DEADBUG_MAP_KEY`

- [ ] **Step 1: Write the failing tests:** signed in → 200 with the key and `Cache-Control: no-store`; no key set, or an empty one → `{"key": null}`; not signed in → 401; signed in with Firebase but without an account, sign-ups closed → 403; the key isn't in `repr(settings)`.
- [ ] **Step 2: Run:** `cd api && uv run pytest tests/test_api_map_key.py`. Expected: fails with 404.
- [ ] **Step 3: Implement** the setting, schema and router, using `CurrentUser`. Strip whitespace from the key: a pasted one often ends in a newline.
- [ ] **Step 4: Run everything.** `uv run pytest && uv run ruff check . && uv run ruff format --check . && uv run mypy`. Expected: all pass.
- [ ] **Step 5: Write the Terraform.** `maps.tf`: an empty secret `stadia-map-key`, and `secretAccessor` on it for the API's service account only. `api.tf`: the env `DEADBUG_MAP_KEY` from its latest version, with the service depending on that access. No secret version in Terraform, so the key stays out of its state. Check with `terraform fmt -check` and `terraform validate`.
- [ ] **Step 6: Document it.** The secrets tables in `docs/architecture.md` and `infra/README.md`, with the commands from Step 9 and how to change the key.
- [ ] **Step 7: Commit:** `The map key, for signed-in phones`
- [ ] **Step 8: Review the branch** as in Task 6, ask the user, push, open the pull request, and merge once it passes. The API works without the key, so this is safe to deploy first.
- [ ] **Step 9: Turn it on, with the user's OK for each apply.** The order matters: Cloud Run won't start a version that names a secret with no value.
  1. Plan and apply only the secret and its access: `terraform plan -target=google_secret_manager_secret.stadia_map_key -target=google_secret_manager_secret_iam_member.api_reads_stadia_map_key -out=change.tfplan`, then `terraform apply change.tfplan`.
  2. The user makes the Stadia account, allows the live site's domain, and adds the key in their own terminal: `read -rs KEY && printf %s "$KEY" | gcloud secrets versions add stadia-map-key --project <project> --data-file=-; unset KEY`. Claude never sees it.
  3. Plan and apply the rest. The plan should show only the new env on the API.
- [ ] **Step 10: Check it.** `/health` is fine, `/map-key` without signing in gives 401, and the version serving traffic has `DEADBUG_MAP_KEY` (check the name only). The user tries the key with one tile request in their own terminal.

### Task 2: Loops in the API

**Files:**
- Create: `models/loops.py`, `schemas/loops.py`, `routers/loops.py` (under `api/src/deadbug_api/`), `api/migrations/versions/2027_01_02_0900-f2b7d4a91c36_loops.py`, `api/tests/test_api_loops.py`
- Modify: `models/__init__.py`, `schemas/__init__.py`, `main.py`, `api/tests/test_api_isolation.py`, `api/tests/test_constraints.py`, `docs/data-model.md`

**Interfaces:**
- Produces:
  - `GET /loops` → `LoopOut[]`, live ones, by name ignoring case
  - `POST /loops` with `LoopIn` → 201 `LoopOut`
  - `PATCH /loops/{loop_id}` with `LoopUpdate` → `LoopOut`
  - `DELETE /loops/{loop_id}` → 204
  - `LoopIn {id: UUID, name: str, distance_m: float, points: [[lat, lon], ...]}`; `LoopUpdate {name?, distance_m?}`; `LoopOut` has `LoopIn`'s fields

- [ ] **Step 1: Write the failing tests** in `test_api_loops.py`, using `client`, and a helper `loop(**changes)` returning a valid body named "Park loop", 4440.0 m, points `[[0, 0], [0, 0.01], [0.01, 0.01], [0, 0]]`.

| Test | Asserts |
|---|---|
| `test_add_and_list` | 201; `GET /loops` returns the same id, name, distance and points |
| `test_sorted_by_name_ignoring_case` | "b", "A", "c" list as A, b, c |
| `test_sending_the_same_id_again_adds_nothing` | the second POST is 201 with the first's loop; one in the list |
| `test_name_taken` | POST " park LOOP " → 409, detail `You already have a loop called “Park loop”`; PATCH to a taken name → 409 too |
| `test_a_removed_loops_name_can_be_used_again` | DELETE, then POST with a new id → 201 |
| `test_rename_and_correct_the_distance` | PATCH each alone; the other field and the points are unchanged |
| `test_points_cant_be_changed` | PATCH `{"points": [...]}` → 422 |
| `test_refused` (parametrized) | 422 for: blank name, 201-character name, distance 0, distance 1_000_001, 1 point, 5_001 points, latitude 91, longitude 181, a 3-number point |
| `test_remove` | 204; gone from the list; the row has `deleted_at` and its points; a second DELETE → 404 |

- [ ] **Step 2: Add the isolation cases.** In `test_api_isolation.py`, own a loop, add `"loop_id": "loop"` to `PARAMS`, `"loops": client.get("/loops").json()` to `snapshot`, and `PATCH` (`{"name": "Renamed"}`) and `DELETE` on `/loops/{loop}` to `CASES`, `DELETE` last. Also test that POSTing someone else's loop id → 404 and leaves theirs as it was.
- [ ] **Step 3: Add the constraint tests** in `test_constraints.py`: two live loops for one user whose names differ only in case are refused; `distance_m = 0` is refused.
- [ ] **Step 4: Run them.** `cd api && uv run pytest tests/test_api_loops.py tests/test_api_isolation.py tests/test_constraints.py`. Expected: the new tests fail (404, no `Loop`).
- [ ] **Step 5: Add the model and migration.** `Loop(UUIDPk, Timestamps, Base)`, table `loops`: `user_id` (FK `users.id`), `name` Text, `distance_m` Double, `points` JSONB. Unique index `uq_loops_user_id_name` on `(user_id, lower(name))` where `LIVE`; check `distance_positive`: `distance_m > 0`. Migration `down_revision = "e7a3c5f1b8d2"`; the downgrade drops the table.
- [ ] **Step 6: Add the schemas and router.** Names are trimmed. `LoopUpdate` forbids extra fields and refuses null. POST looks the id up first: yours and live → return it unchanged; anyone else's, or removed → 404. A taken name is caught from the unique index, so two requests at once can't give a 500.
- [ ] **Step 7: Run everything.** `uv run pytest && uv run ruff check . && uv run ruff format --check . && uv run mypy`. Expected: all pass.
- [ ] **Step 8: Document it.** `docs/data-model.md`: a `## Running loops` section with the `loops` table, the diagram, and the unique rule.
- [ ] **Step 9: Commit:** `Loops in the API`

### Task 3: Reading a GPX file

**Files:**
- Create: `app/lib/loops/gpx.dart`, `app/test/gpx_test.dart`
- Modify: `app/pubspec.yaml` (`flutter pub add latlong2 xml`)

**Interfaces:**
- Produces: `GpxRoute readGpx(Uint8List bytes)`; `class GpxRoute {String? name; List<LatLng> points; double distanceM}`; `class GpxException implements Exception {String message}`; `const gpxMaxBytes = 10 * 1024 * 1024`; `const gpxMaxPoints = 2000`

- [ ] **Step 1: Write the failing tests.** The route is a square from (0, 0) with sides of 0.01°.

| Test | Asserts |
|---|---|
| a track, as MapMyRun writes it | 5 points, the track's `<name>`, `distanceM` `closeTo(4438, 15)` |
| a track in two segments | the segments are joined in order |
| a route (`rtept`) with no track | read the same way |
| any namespace prefix, a byte-order mark, times and heart rate | read; only points and the name come out |
| several tracks | the first with at least 2 points is used |
| a point with a missing or impossible latitude | left out |
| 5,000 points | at most 2,000, first and last kept, `distanceM` equal to the distance of all 5,000 |
| not XML; empty; random bytes | `GpxException('This file isn\'t a GPX file.')` |
| only waypoints; one point; every point the same | `GpxException('There\'s no route in this file.')` |
| over `gpxMaxBytes` | `GpxException('This file is too big. The most is 10 MB.')` |

- [ ] **Step 2: Run:** `heavy flutter test test/gpx_test.dart`. Expected: fails to compile, no `gpx.dart`.
- [ ] **Step 3: Implement `readGpx`.** Match elements by local name. Distance uses `Distance(roundResult: false)` over every point, before thinning. Thin by keeping evenly spaced points.
- [ ] **Step 4: Run it again.** Expected: pass.
- [ ] **Step 5: Commit:** `Read a route from a GPX file`

### Task 4: The map

**Files:**
- Create: `app/lib/loops/map_tiles.dart`, `app/lib/loops/loop_map.dart`, `app/test/loop_map_test.dart`
- Modify: `app/pubspec.yaml` (`flutter pub add flutter_map`), `app/lib/sessions/local_store.dart`, `app/test/account_data_test.dart`, `app/README.md`, `docs/architecture.md`

**Interfaces:**
- Consumes: `GET /map-key`
- Produces:
  - `class MapTiles {String urlTemplate; List<(String, Uri)> credits; TileProvider Function() provider}`
  - `final mapTilesProvider = Provider.family<MapTiles?, Brightness>(...)`; null means no street map
  - `LoopMap({required List<LatLng> points, bool interactive = true})`, sized by its parent
  - `final mapKeyProvider = StreamProvider<String?>`, phone only, through `savedThenFetched`
  - `LocalStore.mapKey()` and `saveMapKey(String?)`, key `map_key`, in `_isAccountCopy`

- [ ] **Step 1: Write the failing tests.**

| Test | Asserts |
|---|---|
| line without tiles | with `mapTilesProvider` null: one polyline with the given points, no `TileLayer`, no credits |
| credits | with tiles: the three names show, and tapping each opens its address |
| tiles that fail | a provider whose images all fail: the line shows, and `tester.takeException()` and the error log are empty |
| still map | `interactive: false`: dragging doesn't move it, and a tap reaches the card around it |
| tile addresses | light uses `osm_bright`, dark `alidade_smooth_dark`; on Android the key is in the `Authorization` header and not in the address; without a key Android gets null |
| the key | asked for once and saved; the saved one is used when the API can't be reached; a changed or removed key replaces it; never asked for on the web; cleared on switching account |
| the API can't give a key | the line shows, with no error on screen |

- [ ] **Step 2: Run:** `heavy flutter test test/loop_map_test.dart`. Expected: fails to compile.
- [ ] **Step 3: Implement both files.** Address: `https://tiles.stadiamaps.com/tiles/{style}/{z}/{x}/{y}{r}.png`, with the header `Authorization: Stadia-Auth <key>` on Android only; on the web the domain is what's allowed. Cache: `BuiltInMapCachingProvider.getOrCreateInstance(maxCacheSize: 100000000)`. The camera fits the points with 24 px around them. Line: the theme's primary colour, 4 px, with a white-filled dot at the start. Tile errors go to an `errorTileCallback` that does nothing.
- [ ] **Step 4: Run the test again, with `test/account_data_test.dart`.** Expected: pass.
- [ ] **Step 5: Document it.** `docs/architecture.md`: Stadia as a piece, what it can see, and how the phone gets the key. `app/README.md`: local web needs no key; a phone build on a local API shows the line only, unless `DEADBUG_MAP_KEY` is in `api/.env`.
- [ ] **Step 6: Commit:** `A street map with a loop's line`

### Task 5: The screens

**Files:**
- Create: `app/lib/loops/loop.dart`, `loops_screen.dart`, `loop_screen.dart`, `add_loop_screen.dart`, `app/test/loops_test.dart`
- Modify: `app/pubspec.yaml` (`flutter pub add file_selector`), `app/lib/router.dart`, `app/lib/plan/plan_screen.dart:39`, `app/lib/sessions/local_store.dart`, `app/test/account_data_test.dart`

**Interfaces:**
- Consumes: Task 2's endpoints, `readGpx`, `LoopMap`
- Produces:
  - `class Loop {String id, name; double distanceM; List<LatLng> points}` with `fromJson`
  - `final loopsProvider = StreamProvider<List<Loop>>`, through `savedThenFetched`
  - `final pickGpxProvider = Provider<Future<Uint8List?> Function()>`, null when cancelled, so tests can supply a file
  - `LocalStore.loops()` and `saveLoops(List<dynamic>)`, key `loops`, in `_isAccountCopy`
  - Routes `/plan/loops`, `/plan/loops/new`, `/plan/loops/:id`, with `new` before `:id`

- [ ] **Step 1: Write the failing tests.**

| Test | Asserts |
|---|---|
| Plan has a Loops button | tooltip "Loops"; opens `/plan/loops` |
| the list | each loop's name, distance in your unit and map; tapping opens it |
| no loops yet | "Add your first loop from a GPX file. MapMyRun and Garmin Connect can both export one." and "Add a loop" |
| without signal | the saved list shows |
| adding | pick a file: map shows, name prefilled, distance "2.76 mi"; Save sends the name, exact `distance_m` and points, then opens the loop |
| a corrected distance | typing 2.5 sends 4023.36 |
| a bad file | `GpxException`'s message shows; Save stays off; nothing is sent |
| cancelling the file chooser | nothing changes |
| Save tapped twice | one request |
| Save fails, then is tapped again | the same id is sent |
| a taken name | the server's message shows under the name; what was entered stays |
| a loop's page | map, distance, and a menu with Rename, Correct distance, Remove |
| removing | asks "Remove Park loop?" first; then back to the list without it |
| an unknown id | "This loop isn't here any more." and a way back |
| switching account | `account_data_test.dart`: the saved loops are cleared |

- [ ] **Step 2: Run:** `heavy flutter test test/loops_test.dart test/account_data_test.dart`. Expected: fails to compile.
- [ ] **Step 3: Implement the data side** (`loop.dart`, `local_store.dart`). The file chooser has no type filter: Android doesn't know `.gpx`, so a filter would hide the files.
- [ ] **Step 4: Implement the screens and routes.** Layout as in `tmp/loops/mockups.png`, without the parts that need runs. The loop's id is made when the screen opens. The distance field shows 2 decimals; unless edited, the exact value is sent. Typed distances convert with `value / metersTo(1, unit)`. Name fields use `nameLimit`.
- [ ] **Step 5: Run the tests again, then** `flutter analyze` and `heavy flutter test`. Expected: all pass.
- [ ] **Step 6: Render** the list, add screen and loop page, light and dark, at phone and laptop widths, into `tmp/loops/part-1/`, with made-up loops. Look at each.
- [ ] **Step 7: Commit:** `Loops: add, browse and view`

### Task 6: Try it for real, then ship

- [ ] **Step 1: Check Task 1 is live:** merged, applied, and the key added.
- [ ] **Step 2: Run the local web app** and add the loop in `tmp/loops/`. Check the distance matches MapMyRun's, the line follows the streets, and the browser console has no errors. Keep any screenshot in `tmp/`.
- [ ] **Step 3: Review the branch** with a fresh Opus reviewer, fix Critical and Important findings test first, and repeat, at most 3 rounds.
- [ ] **Step 4: Ask the user, then push and open the pull request.** It includes the design and this plan.
- [ ] **Step 5: After merging,** check that the API and web deploys passed and that the map loads on the live site. Delete the branch locally and on GitHub. The user checks the map and file chooser on the phone.
