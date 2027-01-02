# Running loops

Items marked **(call)** were proposed while designing or settled while writing this, not asked for.

## Why

Most runs are loops that start and end at home, chosen to fit the day's planned distance. The app doesn't know which loop a run was, so you can't:

- see how you're doing on the same loop over time
- look through your loops to choose the next run

There are fewer than 10 loops today. New ones are planned in MapMyRun when the current ones get boring or a distance isn't covered.

## Goals

- Add a loop from a MapMyRun file, and see it on a street map.
- Choose a loop for a planned run, with those near the target distance first.
- Know which loop each run was, with little effort and a reminder when it's forgotten.
- See time, pace and average heart rate on a loop over time.

## Not included

- Recognising the loop from GPS: Garmin doesn't pass the route to Health Connect.
- Recording or drawing routes, or directions while running.
- Rides.
- Runs made of several loops, or splits within a loop.

## What would make it a failure

- Progress wording spreading to weekly mileage. Comparing times is for a single loop; weekly totals stay neutral.
- A pile of reminders about old runs.
- Real routes in this public repo: they show where home is.
- Choosing a loop stopping later running plan edits from reaching that day.

## Screens

### Loops

Opened from a button at the top of Plan, beside Running plans **(call)**.

- Each loop shows its name and map, then distance, number of runs and when it was last run.
- "Add a loop": choose a GPX file, name it, check the distance and the map, save. Works on the phone and the laptop.
- The distance is worked out from the file and can be corrected.
- A file that can't be read, or has no route in it, says so and saves nothing.

### A loop's page

- Map that zooms and moves, then distance, number of runs and best time.
- Chart 1, time and pace: one line, with time on the left axis and pace on the right. Pace is time divided by the loop's distance, so both axes always agree.
- Chart 2, average heart rate. Runs without a heart rate are left out of this chart only.
- Tap or hover for a run's date, time, pace and heart rate.
- Every run, newest first; tapping one opens it.
- With no runs yet, a short line replaces the charts. With one run, its numbers show without a line.
- Menu: rename, correct the distance, remove. A removed loop leaves the list and suggestions, but its runs keep its name **(call)**. Changing the distance updates the pace of all its runs.
- A loop's route can't be replaced. A changed route is added as a new loop, so every time on a loop is for the same route.
- Both directions count as the same loop. Direction isn't recorded.

### Choosing for a planned run

- A planned run offers "Pick a loop". Loops within 0.5 miles of the target come first, closest at the top; the rest follow under "Other loops".
- A run without a target distance lists every loop, longest since last run first **(call)**.
- The planned run then shows the loop's name. The choice can be changed or cleared.
- Only a planned run can have a loop chosen ahead. An unplanned run gets its loop afterwards, from the reminder or its page.

### After the run

- A run that arrives on a day with a chosen loop gets that loop. With several runs in a day, they match in order, as planned runs already do.
- The run's page shows its loop, links to it, and lets you change or clear it. Any older run can be given a loop there.
- "Not a clean lap" on the run's page keeps the run in the loop's list but out of its charts and best time, for the rare double lap or added distance **(call)**.

### The reminder

- A banner at the top of History and on the run's page: "Which loop was this?", with the three loops closest to the distance run, "Other loop" and "Not a loop".
- Any answer clears it for good.
- In History it shows one run at a time, newest first **(call)**.
- It covers only runs that started after the first loop was added, so older runs never ask **(call)**.

## Approaches

1. **Live street map (picked by the user).** The loop is drawn over map tiles in the app. It can be zoomed, which helps tell apart loops that share streets. It needs a map account and a signal for the streets.
2. **Saved picture per loop.** Fast, but can't be zoomed. Stadia's free plan doesn't include map pictures, and MapTiler lists them as a paid feature.
3. **Line only.** Simplest and fully private, but harder to recognise.

## Map provider

[Stadia Maps](https://stadiamaps.com/pricing/), free plan (read 2027-01-01):

- 200,000 credits a month, one per map tile. Past that, requests are refused; the free plan can't run up a bill.
- Non-commercial use only. Publishing the app for money, with ads or through a company needs a paid plan. The terms don't mention personal phone apps specifically.
- The website is allowed by its domain. The Android app needs a key. It lives in Secret Manager, and the API gives it to the phone after sign-in, so it isn't in the repo or any build. New sign-ups are closed, so only existing accounts can get it.
- Tiles may be cached on the device for as long as their headers allow, or 7 days if there's none. Never on our server.
- The map must show "© Stadia Maps © OpenMapTiles © OpenStreetMap", with their links.

If tiles don't load, for any reason, the loop's line still shows on a plain background. The provider's address and key sit in one place, so it can be swapped.

## Data

Settled with the user on 2027-01-01. Two new tables, `loops` and `loop_choices`, and three new columns on `activities`:

- **`loops`:** `name` (unique among current loops), `distance_m`, and `points` (latitude and longitude only, never changed once saved). Removing one sets `deleted_at`, as everywhere else. No notes, direction or elevation. Times, heart rate and anything else in the file are dropped on the device.
- **`activities`:** `loop_id`, `loop_irregular` ("Not a clean lap") and `no_loop` ("Not a loop"). Importing the run again never changes these, like feeling and notes today.
- **`loop_choices`:** `date`, `run_number` (which planned run that day) and `loop_id`, stored on their own. It can't go on the planned item: saving a running plan replaces its items, and saving a day marks it as changed by hand, which cuts it off from later plan edits. Moving a planned run moves its choice.

The server applies the choice when a run is first imported, since imports also happen in the background.

## Privacy

- Routes are stored in the account's data and its private backups, and only that user can read them.
- The map company sees which area is being viewed, not the loop's line or any run.
- Tests, renders and docs use made-up routes. Error reports never include coordinates or file contents.

## Order

1. Add, list and view loops, with the map. The map key comes first, in its own small pull request. Needs the Stadia account, the allowed web domain and the phone key, which the user sets up.
2. Loop on a run, the reminder, and the charts.
3. Choosing a loop from Plan, and passing it to the imported run.

Each of the three is its own pull request and useful alone.

## To check first

A real MapMyRun export. Guides say it offers GPX with a free account, but this hasn't been tried. If it doesn't work, the backup is exporting a past run of the loop from Garmin Connect's website, also as GPX.

## Left to the builder

- Packages for the map and choosing a file (the app has neither yet).
- How far to thin out a route's points, and the largest file accepted.
- Map style, including dark mode.
- What's available without a signal, beyond showing the loops last loaded.
