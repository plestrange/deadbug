# Data model

Postgres schema for Dead Bug, the workout tracker: 12 tables in 4 zones. The phone keeps a SQLite copy of the same shape (via drift) for offline logging. This file is the durable, versionable record. The [data model page](https://claude.ai/artifact/7Nwzgkai3qCiGw81QWZeZR) is the live working copy used while designing it; its source is `docs/data-model.html`.

The diagram below is a [Mermaid](https://mermaid.js.org/) `erDiagram` in a plain `` ```mermaid `` fence, which GitHub renders directly. Mermaid can't color tables by zone, so the live page has a hand-laid-out, color-coded version of the same diagram.

_Last updated: 2026-10-12_

## Conventions

- **IDs are UUIDs generated on the device**, so the phone can create records offline without asking the server. The one exception is `users.id`, which is the Firebase user ID (text).
- **Every table has `created_at`, `updated_at` and `deleted_at`** (timestamptz). Nothing is hard-deleted; a delete sets `deleted_at`. This keeps full offline-first sync possible later. These columns are left out of the table specs below.
- **Everything a person owns carries `user_id`** (the Firebase user ID), so opening the app to other users needs no schema change.
- **Foreign keys are named `<singular of target table>_id`**, so the target is obvious from the name: `workout_id → workouts`, `session_block_id → session_blocks`. Same rule as cash-flow-state.
  - When a table needs a second link to the same table, or a link back to itself, a role goes in front and the target stays at the end: `source_block_id`, `based_on_exercise_id`, `replaces_session_exercise_id`, `resume_session_exercise_id`.
  - The one exception is `superseded_by`, named for its role as in cash-flow-state. It always points to its own table.
- **A version never changes.** `workouts` and `blocks` are versioned with `superseded_by` and a generated `is_current` (`GENERATED ALWAYS AS (superseded_by IS NULL) STORED`), as in cash-flow-state.
  - Saving an edited workout creates a new workout row plus its placements (`workout_blocks`) and points the old row at it.
  - Saving an edited block creates a new block row plus its `block_exercises`, then creates a new version of every current workout that uses the old block version, all in one transaction. Archived workouts are included, so un-archiving one gives you the latest blocks.
- **Each metric gets its own typed column**: `reps`, `duration_s`, `weight_kg`, `distance_m`. Four `tracks_*` booleans say which metrics an exercise uses, in any combination. Booleans rather than an array, because they work the same in Postgres and SQLite. A new metric means one migration.
- **Stored in standard units: seconds, kilograms, metres**, with the unit as the column suffix.
  - Each weight or distance has a matching `*_unit` column recording the unit it was entered in, so 45 lb shows back as 45 lb while charts and comparisons use kg.
  - Weight is `numeric(9,4)` so values round-trip exactly at display precision. Conversion lives in one shared function in the app (Dart) and one in the API (Python).
- **Units can be switched per set during a workout.** The phone defaults each exercise to the unit last used for it (read from `set_logs`), else the account default.
- **Timer settings fall back from exercise to block to account.** An empty value in a plan means "use the level above." Two settings belong to a block's place in a workout instead: rounds and rest after the block.
- **One base name per setting, with its role in the name:**

  | Where | Pattern | Example | Meaning |
  |---|---|---|---|
  | `users` | `default_<name>` | `default_lead_in_s` | Account default |
  | Plans (`blocks`, `block_exercises`, `workout_blocks`) | `<name>_override` | `lead_in_s_override` | Nullable; null falls back to the level above |
  | Sessions (`session_blocks`, `session_exercises`) | `<name>` | `lead_in_s` | Resolved when the session starts; never null |

  A block's own `rounds` stays plain because it isn't an override.
- **Sessions copy the plan when they start.** Today's swaps, skips and reordering change only the copy. History therefore always shows what was actually done, whatever later happens to the plan.

## Entity relationship diagram

Relationships to `users` are left out to keep the diagram readable. Every table with a `user_id` column belongs to a user.

```mermaid
erDiagram
    WORKOUTS |o--o| WORKOUTS : "superseded by"
    WORKOUTS ||--o{ WORKOUT_BLOCKS : places
    BLOCKS ||--o{ WORKOUT_BLOCKS : "placed in"
    BLOCKS |o--o| BLOCKS : "superseded by"
    BLOCKS ||--o{ BLOCK_EXERCISES : contains

    EXERCISES ||--o{ BLOCK_EXERCISES : "used in"
    EXERCISES ||--o{ EXERCISE_MEDIA : "illustrated by"
    EXERCISES ||--o{ EXERCISE_NOTES : "annotated by"
    EXERCISES |o--o{ EXERCISES : "based on"

    WORKOUTS |o--o{ SESSIONS : "started as"
    SESSIONS ||--o{ SESSION_BLOCKS : "copies the plan into"
    BLOCKS |o--o{ SESSION_BLOCKS : "copied into"
    SESSION_BLOCKS ||--o{ SESSION_EXERCISES : contains
    BLOCK_EXERCISES |o--o{ SESSION_EXERCISES : "copied into"
    EXERCISES ||--o{ SESSION_EXERCISES : "done as"
    SESSION_EXERCISES |o--o| SESSION_EXERCISES : "swapped for"
    SESSION_EXERCISES ||--o{ SET_LOGS : records
```

## Enum values

| Enum | Values | Used by |
|---|---|---|
| `weight_unit` | `kg`, `lb` | `users.default_weight_unit`, `*.target_weight_unit`, `set_logs.weight_unit` |
| `distance_unit` | `km`, `mi`, `m` | `users.default_distance_unit` (`km` or `mi` only), `*.target_distance_unit`, `set_logs.distance_unit` |
| `sides` | `both_together`, `each_side`, `alternating` | `exercises.default_sides`, `block_exercises.sides`, `session_exercises.sides` |
| `side` | `left`, `right` | `set_logs.side`, `sessions.resume_side` |
| `block_flow` | `circuit`, `straight_sets`. Later: `amrap`, `emom`, `for_time`, `intervals` | `blocks.flow`, `session_blocks.flow` |
| `session_status` | `in_progress`, `paused`, `completed`, `abandoned` | `sessions.status` |
| `session_exercise_status` | `pending`, `done`, `skipped`, `swapped_out` | `session_exercises.status` |
| `media_kind` | `image`, `video` | `exercise_media.kind` |
| `exercise_source` | `free_exercise_db`, `custom` | `exercises.source` |

What the `sides` values mean:

- `both_together`: both sides at once, or no sides at all (bridge, squat, plank). One timer, one `set_logs` row per round.
- `each_side`: left, then the switch-sides countdown, then right. Always starts with the left. Two `set_logs` rows per round.
- `alternating`: one continuous set with no switch pause; reps are counted across both sides (bird dog, alternating lunges). One `set_logs` row per round.

## Users

### `users`

One row per Firebase account, created the first time someone signs in with Google. Holds the account-level defaults that plan settings fall back to.

| Column | Type | Notes |
|---|---|---|
| `id` | text | PK. Firebase user ID, not a UUID, so it matches the sign-in token directly |
| `email` | text | |
| `display_name` | text | |
| `default_weight_unit` | `weight_unit` | Used when an exercise has no unit history yet |
| `default_distance_unit` | `distance_unit` | `km` or `mi`. Separate from weight, e.g. lift in lb, run in km |
| `default_lead_in_s` | int | Get-ready countdown before a timed hold, e.g. 5 |
| `default_switch_sides_s` | int | Pause between left and right, e.g. 5 |
| `default_rest_after_exercise_s` | int | e.g. 30 |
| `default_rest_between_rounds_s` | int | e.g. 60. Circuits only |
| `default_rest_between_sets_s` | int | Default 150. Straight sets' rest between sets of one exercise, where a block doesn't set its own (added 2026-11-14) |
| `default_rest_after_block_s` | int | e.g. 90 |

## Exercise library

Built-in exercises seeded from [free-exercise-db](https://github.com/yuhonas/free-exercise-db) (876 exercises, text only: its images may be copyrighted, so they aren't used), plus each user's custom exercises. The import guesses metrics and sides, since the source has neither: stretches, cardio and static holds track duration; loaded equipment tracks weight; "Alternating ..." is `alternating` and "One-arm" / "Single-leg" is `each_side`. Built-in rows have no owner and are read-only. To change one, you duplicate it into a custom exercise, or attach a personal note.

### `exercises`

| Column | Type | Notes |
|---|---|---|
| `id` | uuid | PK |
| `user_id` | text, null | FK → `users`. Null for built-in exercises |
| `based_on_exercise_id` | uuid, null | FK → `exercises`. Set when you duplicate an exercise to make your own version |
| `name` | text | e.g. Clamshell, Bird dog, Hamstring stretch |
| `name_key` | text | Matching key for the name: lowercase, letters and digits only, simple plurals made singular. "Bird dogs", "bird-dog" and "Birddog" are all `birddog`. Set by the API from `name`; see Constraints |
| `description` | text | |
| `instructions` | text | Step-by-step how-to |
| `tracks_reps` | boolean | Default metrics. These pre-fill a new entry in a workout, e.g. a plank tracks duration, a goblet squat tracks reps + weight |
| `tracks_duration` | boolean | |
| `tracks_weight` | boolean | |
| `tracks_distance` | boolean | |
| `band_kind_id` | uuid, null | FK → `band_kinds`. Done with a band from this set: each set logs which colour. Own exercises only, and not with `tracks_weight` (added 2026-12-01) |
| `band_assists` | boolean | The band helps (e.g. assisted pull-ups), so a lighter one is progress |
| `default_sides` | `sides` | Pre-fills a new entry in a workout, e.g. clamshell = `each_side`, bird dog = `alternating` |
| `equipment` | text | e.g. band, dumbbell, none |
| `resistances` | text[] | What it can be done with: `bodyweight`, `dumbbell`, `kettlebell`, `band`, `plate`, `medicine_ball`, `weight`. Empty when there's no choice (added 2026-12-07) |
| `default_resistance` | text, null | What it usually is. On a merged exercise, what it was done with |
| `merged_into_id` | uuid, null | FK → `exercises`. Only the resistance differed: show that one instead. Nothing that points here is rewritten, so clearing it undoes the merge |
| `link_group` | text, null | Shared with the same movement on other equipment (barbell, cable, machine), which Swap offers first |
| `muscles` | text[] | Stored as JSON text in the phone's SQLite copy |
| `source` | `exercise_source` | |
| `source_ref` | text, null | The ID in the source dataset, used for re-imports. A re-import never touches custom exercises or notes |

### `exercise_media`

Images and videos for an exercise. A separate table because an exercise can have several.

| Column | Type | Notes |
|---|---|---|
| `id` | uuid | PK |
| `exercise_id` | uuid | FK → `exercises` |
| `kind` | `media_kind` | |
| `url` | text | |
| `position` | int | Display order |
| `attribution` | text, null | Credit line, if the license requires one |

### `exercise_notes`

A user's personal note on any exercise, built-in or custom. Survives library re-imports.

| Column | Type | Notes |
|---|---|---|
| `id` | uuid | PK |
| `user_id` | text | FK → `users` |
| `exercise_id` | uuid | FK → `exercises`. Unique together with `user_id`: one note per user per exercise |
| `note` | text | e.g. PT: keep hips stacked, don't roll back |

## Workout plans

What you intend to do; built mostly on the laptop. Workouts and blocks are both versioned (see Conventions). Blocks are shared: one block can be placed in many workouts, and editing it updates all of them.

### `workouts`

One version of a named plan, e.g. "PT routine".

| Column | Type | Notes |
|---|---|---|
| `id` | uuid | PK. Identifies one version |
| `user_id` | text | FK → `users` |
| `name` | text | |
| `notes` | text, null | |
| `superseded_by` | uuid, null | FK → `workouts`. The next version. Null on the latest |
| `is_current` | boolean, generated | `= superseded_by IS NULL`. Lists filter on this |
| `archived_at` | timestamptz, null | Hides a plan you're done with. Separate from versioning |
| `folder_id` | uuid, null → `folders` | Where it's listed. Not part of the plan: moving changes it in place, and new versions carry it (added 2026-11-27) |

### `workout_blocks`

Places a block in a workout version, in order. Also holds the two settings that depend on the workout rather than the block.

| Column | Type | Notes |
|---|---|---|
| `id` | uuid | PK |
| `workout_id` | uuid | FK → `workouts`. One specific version |
| `block_id` | uuid | FK → `blocks`. One specific block version, pinned |
| `position` | int | Order within the workout |
| `rounds_override` | int, null | For this workout only, e.g. 1 round as a warm-up. Null = the block's `rounds` |
| `rest_after_block_s_override` | int, null | Rest before the next block in this workout. Null = `users.default_rest_after_block_s` |

### `blocks`

One version of a reusable block: a circuit repeated for N rounds, or straight sets.

| Column | Type | Notes |
|---|---|---|
| `id` | uuid | PK. Identifies one version |
| `user_id` | text | FK → `users` |
| `name` | text | e.g. Static stretching |
| `flow` | `block_flow` | `circuit`: A, B, C, then repeat. `straight_sets`: all sets of A, then B |
| `rounds` | int | Circuit rounds, or sets per exercise for straight sets |
| `lead_in_s_override` | int, null | Null = account default |
| `switch_sides_s_override` | int, null | Null = account default |
| `rest_after_exercise_s_override` | int, null | Applies to every exercise in the block. Null = account default |
| `rest_between_rounds_s_override` | int, null | Replaces the last exercise's rest at the end of each round. Null = account default |
| `superseded_by` | uuid, null | FK → `blocks`. The next version |
| `is_current` | boolean, generated | `= superseded_by IS NULL` |
| `based_on_block_id` | uuid, null | FK → `blocks`. Set when you fork a shared block into an independent one |
| `archived_at` | timestamptz, null | |
| `folder_id` | uuid, null → `folders` | As on `workouts` (added 2026-11-27) |

CrossFit phase (added by migration then): `time_cap_s`, `interval_s`, `work_s`, `rest_s` (int, null) for AMRAP length or For Time cap, EMOM interval, and Tabata work/rest.

### `folders`

Groups workouts and blocks in their lists (added 2026-11-27). One set of folders serves both lists; each workout or block is in one folder or none. A folder is removed when the last current workout or block in it moves out or is deleted; deleting a folder leaves what was in it in no folder.

| Column | Type | Notes |
|---|---|---|
| `user_id` | text → `users` | |
| `name` | text | Unique per user, ignoring case, among live folders |

### `block_exercises`

One exercise inside a block version, with its targets and timing.

| Column | Type | Notes |
|---|---|---|
| `id` | uuid | PK |
| `block_id` | uuid | FK → `blocks`. One specific block version |
| `exercise_id` | uuid | FK → `exercises` |
| `position` | int | Order within the block |
| `tracks_reps`, `tracks_duration`, `tracks_weight`, `tracks_distance` | boolean | Which metrics this entry uses. Copied from the exercise when added; editable |
| `target_reps` | int, null | Exact target, or the low end of a range |
| `target_reps_max` | int, null | High end of a range, e.g. 10–15 reps. Null means exact |
| `target_duration_s` | int, null | A hold or a timed effort. Always exact, because the timer counts down from it |
| `sides` | `sides` | Copied from `exercises.default_sides` when added; editable |
| `lead_in_s_override` | int, null | Null = the block's override, then the account default |
| `switch_sides_s_override` | int, null | Same fallback |
| `rest_after_exercise_s_override` | int, null | Same fallback |
| `notes` | text, null | e.g. keep knee soft |

Added 2026-10-13 (migration `add weight columns`, brought forward from phase 2): `target_weight_kg` (numeric(9,4), null) and `target_weight_unit` (`weight_unit`, null), the unit the target was written in. Both or neither. The API takes and returns the weight in the entered unit and converts with `deadbug_api.units`.
Added 2026-12-01: `tracks_band` (boolean; defaults to whether the exercise has a set of bands) and `target_band_id` (uuid, null → `bands`), the band this workout starts at, from the exercise's set.

Added 2026-12-07: `resistance` (text, null), what the workout starts with. It decides `tracks_weight` and `tracks_band`, and the target weight is for it.
Phase 3 (running and cycling): `target_distance_m` (int, null) and `target_distance_unit` (`distance_unit`, null). Pace is calculated, not stored.

## Sessions and logs

What actually happened. Written on the phone and uploaded from the outbox when there's signal. Only the phone edits a session, so there are no sync conflicts. Starting a session copies the workout version's blocks and exercises, with every timer setting resolved to a number.

A run or ride logged after the fact is an ad-hoc session: `workout_id` is null, with one block holding one exercise ("Run", "Ride") that tracks distance and duration. Splits, if entered, are `set_logs` rows.

### `sessions`

One workout as performed on a given day. Also stores where you are, so a paused workout can resume.

| Column | Type | Notes |
|---|---|---|
| `id` | uuid | PK |
| `user_id` | text | FK → `users` |
| `workout_id` | uuid, null | FK → `workouts`. The exact version you started from. Null for an ad-hoc session |
| `name` | text | Copied from the workout |
| `status` | `session_status` | |
| `started_at` | timestamptz | |
| `ended_at` | timestamptz, null | |
| `resume_session_exercise_id` | uuid, null | FK → `session_exercises`. Where to pick up |
| `resume_round` | int, null | |
| `resume_side` | `side`, null | |
| `notes` | text, null | |

### `session_blocks`

Copy of a block, made when the session starts. Blocks can be reordered for today by changing `position`.

| Column | Type | Notes |
|---|---|---|
| `id` | uuid | PK |
| `session_id` | uuid | FK → `sessions` |
| `source_block_id` | uuid, null | FK → `blocks`. The exact block version it came from. Null for ad-hoc blocks |
| `position` | int | Today's order. Starts as the plan's order |
| `name` | text | |
| `flow` | `block_flow` | |
| `rounds` | int | Resolved: `workout_blocks.rounds_override`, else `blocks.rounds` |
| `rest_between_rounds_s` | int | Resolved: block override, else the account default: `default_rest_between_sets_s` for straight sets, `default_rest_between_rounds_s` for circuits |
| `rest_after_block_s` | int | Resolved: `workout_blocks` override, else account default |

CrossFit phase: the resolved block timing columns (`time_cap_s`, `interval_s`, `work_s`, `rest_s`), plus block-level scores `result_rounds`, `result_reps`, `result_time_s` (int, null) for AMRAP rounds + reps and For Time results.

### `session_exercises`

Copy of a block exercise for today. Swaps, skips and reordering change this row, never the plan.

| Column | Type | Notes |
|---|---|---|
| `id` | uuid | PK |
| `session_block_id` | uuid | FK → `session_blocks`. Change it to move an exercise to another block for today |
| `exercise_id` | uuid | FK → `exercises` |
| `source_block_exercise_id` | uuid, null | FK → `block_exercises`. Null if added today |
| `position` | int | Today's order within the block. Reorder by renumbering |
| `tracks_reps`, `tracks_duration`, `tracks_weight`, `tracks_distance` | boolean | Copied from the plan; editable for today |
| `target_reps`, `target_reps_max`, `target_duration_s` | int, null | Copied from the plan; editable for today. Also `target_weight_kg` and `target_weight_unit`, as on `block_exercises`; phase 3 adds distance |
| `tracks_band`, `band_kind_id`, `target_band_id` | boolean / uuid, null | Copied when the workout starts: the exercise's set of bands (so the phone offers its colours offline) and the workout's band (added 2026-12-01) |
| `resistance` | text, null | What it's being done with now; switching lasts for the rest of the workout. `set_logs.resistance` records each set's (added 2026-12-07) |
| `sides` | `sides` | Copied from the plan; editable for today |
| `lead_in_s` | int | Resolved: exercise override → block override → account default |
| `switch_sides_s` | int | Resolved, same chain |
| `rest_after_exercise_s` | int | Resolved, same chain. At the end of a circuit round, the round rest replaces it |
| `first_round` | int, default 1 | Added during the workout partway through a circuit: it joins from the round you were on, with no steps in the rounds before. Its timer settings are the account defaults, carried in the session template |
| `notes` | text, null | |
| `status` | `session_exercise_status` | |
| `replaces_session_exercise_id` | uuid, null | FK → `session_exercises`. Set on the replacement when you swap; the original gets status `swapped_out` |

### `set_logs`

One row per completed piece of work: a round of reps, or one side of a hold. Progress charts are calculated from this table on the fly (best and total reps, longest hold, heaviest set, volume, estimated one-rep max, distance and pace). Nothing derived is stored.

| Column | Type | Notes |
|---|---|---|
| `id` | uuid | PK |
| `session_exercise_id` | uuid | FK → `session_exercises` |
| `round` | int | 1, 2, 3… |
| `side` | `side`, null | Set for `each_side` (two rows per round, left first). Null for `both_together` and `alternating` |
| `reps` | int, null | Actual reps done |
| `duration_s` | int, null | Actual hold or effort time |
| `completed_at` | timestamptz | Also records the order things were actually done in, even after reordering |

Added 2026-10-13: `weight_kg` (numeric(9,4), null), always kg, and `weight_unit` (`weight_unit`, null), the unit it was entered in, switchable per set. Both or neither.
Added 2026-12-01: `band_id` (uuid, null → `bands`), the band used. Prefilled like weight: earlier this session, then the workout's band, then last time's, then the lightest in the set.
Phase 3: `distance_m` (int, null), always metres, and `distance_unit` (`distance_unit`, null).

## The plan (schedule)

The Plan tab (added 2026-11-30). Named `schedule_*` because "plans" already means workouts and blocks. The API only stores it; the phone fills in days from the template and matches what was done (a finished session of any version of the workout, or any run or ride that day). Dates are the phone's local dates.

### `schedule_slots`

One item in the weekly template, e.g. "PT + Legs on Mondays". Saving the template ends the current slots on that day (`active_until`) and starts new ones, so earlier days keep what they were planned as; slots that would only have started that day or later are soft-deleted instead.

| Column | Type | Notes |
|---|---|---|
| `user_id` | text → `users` | |
| `weekday` | int | 0 = Monday … 6 = Sunday |
| `position` | int | Order within the weekday |
| `kind` | text | `workout`, `running` or `cycling` |
| `workout_id` | uuid, null → `workouts` | Any version; shown and started as the current one. Set only for a workout |
| `target_distance_m` / `target_duration_s` | double / int, null | A run's or ride's target; at most one |
| `active_from` / `active_until` | date / date, null | In force from `active_from` up to, not including, `active_until` |

### `schedule_days`

A day changed by hand. From then on it shows exactly its own items, whatever the template says; deleting it (items null in the API) makes it follow the template again. Unique per user and date among live rows.

### `schedule_items`

What's planned on a changed day, in order (`day_id`, `position`), with the same `kind`, `workout_id` and target columns as slots, plus:

| Column | Type | Notes |
|---|---|---|
| `slot_id` | uuid, null → `schedule_slots` | The template slot it came from |
| `skipped` | bool | Still listed, faded, so it can be brought back |
| `moved_to` / `moved_from` | date, null | A move leaves a marker on the old day and a copy on the new one |
| `dismissed` | bool | Missed, and not to be offered again |

## Bands

Resistance bands (added 2026-12-01). A colour only ranks a band within one set (a red mini loop isn't a red power band), so an exercise names a set and each set log names a band from it. The Bands screen saves every set whole (PUT /bands). Removing a band or a set soft-deletes it, so workouts logged with it still show its colour; a set an exercise uses can't be removed. A new account starts with mini loops (yellow, green, blue, black, red), power bands (red, black, purple) and an empty therapy set.

### `band_kinds`

| Column | Type | Notes |
|---|---|---|
| `user_id` | text → `users` | |
| `name` | text | e.g. Mini loops. Unique per user, ignoring case, among live rows |
| `position` | int | Order on the Bands screen |

### `bands`

| Column | Type | Notes |
|---|---|---|
| `user_id` | text → `users` | |
| `kind_id` | uuid → `band_kinds` | |
| `colour` | text | One of yellow, green, blue, black, red, purple, tan, orange, pink, grey, silver, gold. The app draws each |
| `note` | text, null | e.g. "long", for two bands of one colour |
| `position` | int | Lightest first. Progress by band ranks on it: the heaviest band (the lightest, if the band assists), then the most reps or longest hold on it |

## Running loops

Routes you run again and again (added 2027-01-02). A loop comes from a GPX file, read on the device: only the route's points, its distance and a name are sent. Its points never change once saved, so every time on a loop is for the same route; a changed route is a new loop. Removing one soft-deletes it, which frees its name. The design is in [superpowers/specs/2027-01-01-running-loops-design.md](superpowers/specs/2027-01-01-running-loops-design.md); which loop a run was comes later.

```mermaid
erDiagram
    USERS ||--o{ LOOPS : has
    LOOPS {
        uuid id
        text user_id
        text name
        float distance_m
        jsonb points
    }
```

### `loops`

| Column | Type | Notes |
|---|---|---|
| `user_id` | text → `users` | |
| `name` | text | Unique per user, ignoring case, among live rows |
| `distance_m` | double | Above 0. Worked out from every point in the file, or corrected by hand |
| `points` | jsonb | `[[latitude, longitude], ...]`, 2 to 5,000 of them. Never changed. Personal: they show where someone runs |

## Constraints and indexes

Decided 2026-10-12. Every rule here has a test in `api/tests/test_constraints.py`.

**Unique rules ignore deleted rows.** Each one is a partial unique index `... WHERE deleted_at IS NULL`, so deleting something and creating it again just works. Postgres and SQLite both support this.

| Rule | Enforced by |
|---|---|
| One note per user per exercise | `UNIQUE (user_id, exercise_id)` on `exercise_notes` |
| No two blocks in the same place in a workout version | `UNIQUE (workout_id, position)` on `workout_blocks` |
| No two exercises in the same place in a block version | `UNIQUE (block_id, position)` on `block_exercises` |
| Versions form a straight line | `UNIQUE (superseded_by)` and `CHECK (superseded_by <> id)` on `workouts` and `blocks` |
| Each built-in exercise is imported once | `UNIQUE (source, source_ref)` on `exercises` |
| Built-in exercises have no owner; custom ones always do | `CHECK ((source = 'custom') = (user_id IS NOT NULL))`, and built-ins need a `source_ref` |
| Custom exercise names are unique per user | `UNIQUE (user_id, name_key)` on custom `exercises`, plus `CHECK (name_key <> '')` |
| Loop names are unique per user, ignoring case | `UNIQUE (user_id, lower(name))` on `loops`, plus `CHECK (distance_m > 0)` |
| One log per exercise, round and side | `UNIQUE NULLS NOT DISTINCT (session_exercise_id, round, side)` on `set_logs`. An empty side counts as a value, so a double-tap on "done" can't log a round twice |
| One running workout per user | `UNIQUE (user_id) WHERE status = 'in_progress'` on `sessions`. Any number can be paused; starting a new one pauses the running one |

Positions in the editable lists (`session_blocks`, `session_exercises`, `exercise_media`) are **not** unique. They're reordered in place on the phone, and a swap passes through a moment where two rows share a number. The app renumbers when you reorder, and lists sort by `position`, then `created_at`.

**Name matching.** `name_key` lowercases the name, splits it into words of letters and digits, makes each word singular, and joins them. Words of one or two letters are left alone. Otherwise the plural rules, checked in order, are:

| Word ending | Rule | Example |
|---|---|---|
| `-ss` | unchanged | press |
| `-ies` | → `-y` | flies → fly |
| `-ches`, `-shes`, `-xes`, `-sses` | drop `-es` | crunches → crunch |
| other `-s` | drop `-s` | dogs → dog, ups → up |

Irregular plurals (calves) and accents aren't merged. The rules live in code: Python in the API (`deadbug_api.names`) and Dart in the app. Both are tested against the same cases in `shared/exercise-name-key-cases.json`.

**Saving a stale version is rejected.** Saving an edited workout or block marks the old version replaced only if it's still current (`UPDATE ... SET superseded_by = :new WHERE id = :old AND superseded_by IS NULL`). If no row matches, someone else saved first: the whole save rolls back, and the editor says "This workout changed since you opened it" and reloads. The new workout versions a block edit creates follow the same rule.

**Other checks.** Counts and times can't be negative, rounds start at 1, a rep range's top can't be below its bottom (`target_reps_max >= target_reps`), a swapped-in exercise can't replace itself, and `users.default_distance_unit` is `km` or `mi`.

**Indexes.**

- Every foreign key column has an index, because Postgres doesn't add them automatically. Where a unique index already starts with that column, it serves as the index.
- Plan lists: `workouts (user_id)` and `blocks (user_id)` `WHERE is_current AND archived_at IS NULL AND deleted_at IS NULL`.
- History: `sessions (user_id, started_at DESC)`.
- Left out until a query needs them: a fuzzy-search index on exercise names (`pg_trgm`) and `updated_at` indexes for sync pulls.

## Planned later

| When | Change |
|---|---|
| Phase 3: running and cycling | Distance columns on the same three tables. Structured runs need nothing else, e.g. 6 × 400 m is a `straight_sets` block with 6 rounds and a 400 m target |
| CrossFit | New `block_flow` values, timing columns on `blocks` and `session_blocks`, block-level results on `session_blocks` |
| Garmin / Strava import | New `external_activities` table: source, the activity's ID there, the raw file, and the `session_id` it belongs to |
| Full offline-first sync | No schema change; device UUIDs, `updated_at` and soft deletes are already in place |

## Not yet decided

- Where custom exercise images and videos are stored (likely a Cloud Storage bucket)

## Decision log

| Date | Decision |
|---|---|
| 2026-10-09 | Sessions copy the plan when they start; today's order, swaps and skips change only the copy |
| 2026-10-09 | Typed columns per metric, in standard units, with `tracks_*` flags |
| 2026-10-09 | Rep ranges via `target_reps_max`; durations stay exact for the timer |
| 2026-10-09 | Timer settings fall back exercise → block → account; added lead-in and rest after a block |
| 2026-10-09 | Built-in exercises are read-only; added `exercise_notes` and `based_on_exercise_id` |
| 2026-10-09 | Whole-workout versioning with `superseded_by` / `is_current`, plus `archived_at` |
| 2026-10-09 | Blocks are shared between workouts; workouts pin exact block versions, and block edits create new workout versions |
| 2026-10-09 | Rounds and rest after a block can be set per workout on `workout_blocks` |
| 2026-10-10 | CrossFit formats planned as block flows with block-level results; no change until that phase |
| 2026-10-10 | Units switchable per set; stored in kg and metres plus the unit entered |
| 2026-10-10 | Running and cycling logged as ad-hoc sessions; no schema change |
| 2026-10-10 | Progress calculated from `set_logs`; no effort rating |
| 2026-10-10 | Naming rule `default_<name>` / `<name>_override` / `<name>`; `rounds` → `rounds_override` |
| 2026-10-10 | `per_side` replaced by `sides`: `both_together`, `each_side`, `alternating` |
| 2026-10-10 | Foreign key naming: `<target>_id`, a role prefix for second or self links, `superseded_by` as the one exception |
| 2026-10-12 | Unique rules ignore deleted rows (partial unique indexes) |
| 2026-10-12 | Positions unique only in plan tables; session lists and media are reordered in place |
| 2026-10-12 | Saving a stale workout or block version is rejected and the editor reloads; versions form a straight line |
| 2026-10-12 | Custom exercise names unique per user, ignoring case, punctuation and simple plurals (`name_key`) |
| 2026-10-12 | One set log per exercise, round and side |
| 2026-10-12 | One running session per user; any number paused |
| 2026-10-12 | Indexes on every foreign key plus the plan-list and history screens |
| 2026-10-12 | A workout save is one transaction that also saves blocks edited inside it and updates other workouts using them; a block can be forked instead |
| 2026-10-13 | Weight columns brought forward from phase 2: target weight in plans, actual weight on set logs |
| 2026-11-14 | Straight sets fall back to a separate `default_rest_between_sets_s` (2:30), since heavier lifts rest longer than a circuit's rounds |
| 2026-11-18 | Runs and rides can be added by hand (POST /activities), for ones done without the watch or that Garmin never wrote to Health Connect. They're `activities` rows with `source_app` = `deadbug` and a generated `source_record_id`; only these can have their measurements edited or be deleted, while imported ones are hidden |
| 2026-12-01 | Resistance bands: sets of bands (`band_kinds`, `bands`) lightest first, an exercise names its set, workouts set a target band and each set logs its band. Colours rank only within a set. Progress by band goes band first, then reps; an assisting band counts lighter as better |
| 2026-12-07 | Exercises that differ only by something you could pick up instead are one exercise with a choice of `resistances`; each set logs its own, and each has its own last weight and progress line. Barbell, cable and machine versions stay separate, linked by `link_group`. Merging is resolved when reading, never by rewriting rows |
| 2026-12-10 | Bodyweight lifts are one resistance, `loaded_bodyweight`, whose weight is what's added or, below zero, assistance. For exercises that offer it, it takes over from `bodyweight` and `weight` when read; old rows aren't rewritten. Your own weight isn't recorded, so no estimated 1RM or volume |
| 2026-12-10 | Maxes added by hand are in `rep_maxes`; everything else in the rep-max table comes from logged sets. The gym's bars and plates are `users.weight_settings` (JSON, lb) |
| 2026-11-30 | The Plan tab: a weekly template (`schedule_slots`, each in force for a date range) and days changed by hand (`schedule_days`/`schedule_items`), stored whole so template edits leave them alone. The phone does the filling-in and matching, so it works offline from its saved copy |
| 2026-11-27 | Folders group workouts and blocks in their lists: one shared set, one folder per item, collapsible headings A–Z. `folder_id` sits on each version but isn't plan content, so a move needs no new version |
| 2026-10-12 | Built-in library imported from free-exercise-db as text only; its images have unknown origin and aren't used |
