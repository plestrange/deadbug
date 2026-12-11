# Workout Tracker — Requirements & Research

_Last updated: 2026-12-09_

## Status

- **Name (decided 2026-10-12):** Dead Bug, after the core exercise. Repo: github.com/plestrange/deadbug (private). App ID `com.plestrange.deadbug`.
- **Phase:** Requirements, research, tech stack and data model done → **building** (started 2026-10-12: repo layout, API skeleton, local Postgres)
- **Direction:** Build our own. Borrow exercise data and UX ideas from existing tools.
- **App framework (decided 2026-10-09):** Flutter (Dart). Android app plus a macOS/web build for the laptop from one codebase. Locked-screen timers via an Android foreground service.
- **Backend (decided 2026-10-09):** own Python API with FastAPI + Postgres (chosen over Supabase for control, Python, no lock-in). The phone writes to local SQLite first and syncs when it has signal.
- **Hosting (decided 2026-10-09):** GCP Cloud Run for the API + Neon serverless Postgres (free tier), all provisioned with Terraform. Target about $0/month. Connection string stored in GCP Secret Manager. If Neon's terms change, migrate to Cloud SQL with pg_dump.
- **Auth (decided 2026-10-09):** Firebase Authentication with Google sign-in. FastAPI verifies the ID token with `firebase-admin`; the Firebase user ID is the `user_id` on all data. Set up in GCP with Terraform. A single shared-secret key is acceptable during early local development only.
- **Sync (decided 2026-10-09):** v1 = offline logging only. Plans and the exercise library are cached on the phone; session logs are written to local SQLite and uploaded from an outbox when online. Editing plans requires a connection. To keep full offline-first sync possible later: device-generated UUIDs, `updated_at` on every record, soft deletes.
- **Laptop (decided 2026-10-09):** Flutter web build in the browser, hosted on Firebase Hosting.
- **Deploy setup (2026-10-20):** a dedicated GCP project with billing attached and a $5/month budget alert (emails at 50%, 90% and 100%; nothing is capped). Regions: Oregon for both, Cloud Run `us-west1` and Neon `aws-us-west-2`, to keep the API's database round trips short. The Neon API key lives outside the repo (`~/.config/deadbug/neon_api_key`, readable only by its owner); account and project IDs go in an untracked Terraform variables file, not in the code. Neon's API needs the organization ID on each call.

### Next up (2026-12-09)
Done since the last plan (all merged to main and deployed):
- **Folders** for workouts and blocks (2026-11-28).
- **Plan tab** (PR #3, 2026-12-01): a weekly plan fills the days ahead; days can be changed by hand; missed items offered as *Do today* / *Dismiss*; a morning reminder; Cardio folded into History as *Totals*. Reverses the 2026-11-11 "cardio is history only" decision.
- **Resistance bands** (PR #4, 2026-12-01): sets of bands lightest first, a band per set, lighter/heavier during a workout, Progress by band then reps.
- **Running plans** (PR #7, 2026-12-04): several weeks of runs and rides laid out week by week, Sun–Sat (PR #8).
- **Account menu on every tab** (PR #6).
- **Error log** on the phone (PR #8), uploaded to the API automatically (PR #13, 2026-12-09), to chase the freezes.
- **Slim rest card** for every rest, phone copies shown before the server answers, Missed card and date fixes (PR #9, 2026-12-07).
- **Resistance types** (PR #10, 2026-12-09): one exercise, switch between bodyweight, dumbbell, kettlebell and so on; barbell, cable and machine versions linked instead.
- **One Start** (PR #12, 2026-12-09): repeated Start taps no longer make copies of a workout; deeper Undo; screen stays on during holds.
- **Web layout** (PR #14, 2026-12-09): screens in a centred column, tabs in a side rail on wide screens.

Not yet tried on the phone: the morning reminder, running plans, the slim rest card, resistance types, One Start, and the background run-import notification (next run is its first real test).

To pick up next (parked 2026-11-24; together the first heavier-lifting release):
1. **Lifting progress:** an estimated 1RM line on a lift's Progress page (one point per workout, labelled "estimated"); a **rep-max table** below it (every rep count you've done, from logged sets plus manual entries with a date; a heavier set at more reps raises the rows for fewer reps you already have, never adds new ones; "+ Add a max"); a **Rep maxes** screen reached from Progress listing every lift with a max, most recent first, maxes as chips, tap for the lift's page; session volume. Bodyweight lifts use the added or assisted amount (less assistance is better).
2. **Plate and weight helpers:** a plate calculator with a configurable gym set (bars 45 lb by default and 35 lb; plates 45, 25, 15, 10, 5, 2.5, 1, 0.5 lb); dumbbell steps of 2.5 lb at the light end and 5 lb above, with the switch point a setting (suggest 25 lb); bodyweight lifts as added (BW + 25) or assisted (BW − 40).
Not now: suggested next weight and progression rules (no program chosen yet); tracking warm-up sets. Ideas, not ordered: exercise images (parked under the tag `archive/exercise-images`; restore with `git checkout -b feature/exercise-images archive/exercise-images`); faster run notifications through a Strava webhook that nudges the phone to import (if the 15-minute check feels too slow); find the cause of the freezes once the uploaded error log catches one.

### Library defaults (confirmed 2026-10-09)
| Area | Default |
|---|---|
| Flutter state management | Riverpod |
| Flutter routing | go_router |
| Local database | drift (SQLite) |
| Locked-screen timer service | flutter_foreground_task |
| Audio cues | just_audio (tones), flutter_tts (optional spoken cues) |
| Auth (app) | firebase_auth + google_sign_in |
| API | FastAPI, Pydantic v2 |
| ORM / migrations | SQLAlchemy 2.0 / Alembic |
| Python tooling | uv, pytest, ruff |
| Infra | Terraform (state in a GCS bucket), Artifact Registry |
| CI/CD | GitHub Actions, authenticating to GCP with Workload Identity Federation (no stored keys) |
| Repo layout | Monorepo: `app/` (Flutter), `api/` (FastAPI), `infra/` (Terraform) |
| Local dev tools | Flutter SDK, Android Studio (SDK + emulator), VS Code, Docker (local Postgres) |
| License | Decide before open-sourcing (MIT vs AGPL) |

---

## Requirements

### Training context
- Current: a mix, mostly light weightlifting + stretching for physical therapy.
- PT program comes from the physical therapist by email as a plain list; it rarely changes, so fast program import is low priority.
- Future: heavier lifting, running/cycling, CrossFit.

### Workout structure (v1)
A workout is a sequence of **blocks**; each block is a **circuit** of a few **exercises** repeated for N **rounds**.

Typical PT workout:
1. Static stretching circuit
2. Dynamic stretching + mobility circuit
3. Strength circuit

Each circuit has a few exercises done 2–3 rounds at set rep counts.

The model must also support (later) straight sets, i.e. one exercise for several sets, and timed CrossFit-style blocks.

### Exercise measures
- Reps
- Timed holds
- Per side (left/right)
- _Later:_ weight/resistance (heavier lifting), distance/pace/duration (running and cycling)

### During the workout (top priority)
- Big buttons, few taps
- **Fully automatic timer flow** with pause: e.g. left hold → switch → right hold → rest → next exercise
- Audio cues are enough (phone may not be in view)
- Edit on the fly: remove or swap an exercise (e.g. something hurts today). Changes apply to **today's session only**.
- **Save place and resume later** after an interruption
- Must work with mixed reps and timed work, in both circuits and one-exercise-at-a-time flows

### After the workout
- History of what was done and when
- Progress per exercise over time
- Not wanted: streaks/gamification

### Exercise library
- Built-in library with descriptions + images/videos
- Custom exercises (PT-specific moves often aren't in standard libraries)
- Seed from open-source data (see Research)

### Devices & sync
- **Android phone:** logging and running workouts
- **Mac laptop:** building/editing workouts on a bigger screen
- One central, synced database shared by both
- **Must-have:** an in-progress workout keeps working without signal and syncs afterwards
- **Nice-to-have:** full offline use, including editing workouts
- Locations: mostly home, sometimes a CrossFit gym; signal usually available

### Data, cost, users
- No historical data to import
- Sensitive to vendor pricing changes / lock-in
- Budget: a small monthly subscription or hosting fee is fine
- Single user for now; **may open-source later**. Keep that easy:
  - No secrets or personal data in the code
  - Open-source-friendly dependencies and licenses
  - Data model tagged by user ID from day one

### Builder profile
- Strong Python; has built Flask web apps; no mobile app experience
- Enjoys building; willing to do ongoing upkeep and add features

### Roadmap
1. **v1 — PT-focused:** circuits, reps/holds/per-side, automatic timers, on-the-fly edits, resume, history, progress, exercise library
2. Heavier lifting (weights, sets, progression)
3. Running / cycling
4. Later / optional:
   - CrossFit formats (AMRAP, EMOM, For Time)
   - Pain/injury notes when swapping exercises
   - Strava / Garmin import
   - Full offline-first sync

### Pain points from past apps (things to avoid)
- Forced either one-exercise-at-a-time **or** circuit flow, not both
- Building workouts was cumbersome
- Switching between rep-based and timed exercises was awkward
- Not configurable enough
- Hard to use mid-workout

---

## Research (first pass)

### Apps to buy

| Option | Fits | Gaps |
|---|---|---|
| **Hevy** (Android + web, free tier + paid) | Closest overall. Web routine builder for laptop, supersets extend into circuits, timed sets, automatic rest timer | Circuits are a lifting "superset" concept; fully automatic per-side hold → switch → rest flow not confirmed |
| **Exercise Timer** (Android) | Best automatic circuit timer: reps-or-time modes, grouping/repeats, spoken announcements | A timer, not a tracker: weak history/progress, no laptop editing |
| **PT-Helper Pro / PhysiApp** | PT-specific hold, rest, and per-side timers | Programs mainly delivered via clinic systems/codes; won't grow into lifting or running |
| **Strong / FitNotes / Fitbod** | Solid lifting logs | One-exercise-at-a-time design; FitNotes is phone-only; Fitbod is AI-planned rather than user-configured |

**Optional check:** run one PT session in Hevy's free tier (about 30 minutes) to sharpen what not to build.

### Open-source bases

| Project | Stack / license | Notes |
|---|---|---|
| **wger** | Python/Django, AGPL-3.0; Flutter mobile app; CC-BY-SA exercise data | Best match for Python skills; multi-user and REST API built in. "Gym mode" is weight-focused; no evidence of circuits or automatic per-side timers. Forking means learning a large codebase plus Flutter and inheriting AGPL. Better as a data and design reference than as a base. |
| **openGym** | React/Node, AGPL-3.0; PWA + standalone Android APK | Popular but new (launched July 2026); lifting-focused; not Python |
| **Liftosaur** | TypeScript; web editor + mobile | Strong desktop editor, but lifting-centric and built around its own scripting language |

### Exercise data sources

| Source | Size | License | Notes |
|---|---|---|---|
| **free-exercise-db** | 800+ exercises, with instructions + images | Code & data: Unlicense (public domain) | **Top pick.** Image licensing not explicitly stated; confirm before redistributing |
| **wger exercise data** | Large, multilingual | CC-BY-SA | Share-alike applies to anything built from it |
| **RepDB free tier** | 400 illustrated exercises | Free with attribution | Fallback/supplement |

### Conclusion
Nothing on the market meets the core needs together:
- Mixed circuit and straight-set flow
- Automatic per-side timers
- Resume a paused workout
- Laptop editing on Android + Mac

Build our own, seed the library from free-exercise-db, and use Hevy and Exercise Timer as UX references.

---

## Open questions / next steps

1. **Tech stack:** this is the biggest decision. **Decided 2026-10-09:** timers and audio cues **must keep working with the screen locked**, so a plain web app (PWA) is out. The user also wants to **learn app development**, so a native-capable framework is a goal in itself, not just a cost. Options:
   - Web app installed on the phone (PWA) with a Flask/FastAPI backend: most familiar, but locked-screen timers/audio are the risk
   - Flutter or React Native: reliable background timers and audio, but a new skill
   - Hybrid: Python backend + web UI wrapped in a native shell (e.g. Capacitor) for background timers and audio
2. **Data model:** first full pass done 2026-10-10 (12 tables). Live page: https://claude.ai/artifact/7Nwzgkai3qCiGw81QWZeZR; its source is `docs/data-model.html`. Durable record written 2026-10-11: `docs/data-model.md`. Next: start building.
3. Data model: Workout → Block (circuit/sets, rounds) → Exercise entry (reps/time/per-side targets) → Session log
4. ~~Confirm free-exercise-db image licensing~~ Checked 2026-10-12: the images' origin is unknown and they may be copyrighted (project issues #2 and #13), so only the text is imported. Images come later per exercise: wger (CC-BY-SA, with attribution), our own photos or videos, or placeholders.
5. Dealbreakers list (top 2–3) — not yet confirmed

---

## Sources
- [Garage Gym Reviews – Best Workout Apps 2026](https://www.garagegymreviews.com/best-workout-apps)
- [Exercise Timer – Circuit Training](https://exercisetimer.net/circuit-training)
- [Hevy – Build a Workout Program](https://help.hevyapp.com/hc/en-us/articles/34953606698903-Build-a-Workout-Program-Create-Organize-Routines)
- [Hevy – Circuits, Intervals and Supersets](https://help.hevyapp.com/hc/en-us/articles/36954623739415-Circuits-Intervals-and-Supersets-Explained-How-to-Build-Them-in-the-Hevy-App)
- [Hevy – Rest Between Sets](https://www.hevyapp.com/rest-between-sets/)
- [PT-Helper Pro](https://www.bluestacks.com/campaign/com.itransition.android.pthelper/en)
- [PhysiApp](https://www.apkmirror.com/apk/physitrack-plc/physiapp/physiapp-4-34-1-release/)
- [wger on GitHub](https://github.com/wger-project/wger)
- [wger documentation](https://wger.readthedocs.io/en/2.0/)
- [openGym](https://www.opensourcealternatives.to/item/opengym)
- [AlternativeTo – Fitness Trackers](https://www.alternativeto.net/category/sport-and-health/fitness-tracker/)
- [Liftosaur](https://liftosaur.com/)
- [free-exercise-db](https://github.com/yuhonas/free-exercise-db)
- [RepDB Free Exercise Dataset](https://repdb-repdb-exercise-dataset-explorer.static.hf.space/index.html)
