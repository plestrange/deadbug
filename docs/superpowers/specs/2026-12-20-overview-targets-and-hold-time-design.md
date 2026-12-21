# Targets in the Overview, and changing a hold mid-workout

## Why

Mid-exercise, you can't see what the remaining exercises need, so you can't gather weights early. And a timed hold's length can't be changed during a workout.

## Targets in the Overview

- Each exercise still in the workout gets a line with its reps, hold, sides and load, under its name. The "1 of 3 done" status stays. Skipped and swapped-out exercises get no such line.
- The load is what the exercise screen will start at: already used today, else the target, else last time. It's in your default unit, rounded the same way. For the current exercise it includes a change not logged yet.
- Reps show the target (a range stays a range), else the number the screen will start at.
- Bands follow the same order, ending with the lightest of the set.
- The "Next block" list during a block rest uses the same line, so the two never disagree.

## Changing a hold

- A Seconds card (−5/+5, −1/+1, tap to type), like the one for reps, on timed holds:
  - before Start
  - during the rest or side switch before the hold, including a block rest, where it sits under the Next block list
  - while the count-in is paused
- A running hold can't be changed. Done still ends it early.
- The change sets this session's target for the exercise. It applies to every set still to do, survives Pause for later and moving to another device, and leaves the saved workout alone. Sets already logged keep their times.
- The shortest hold is 1 second; clearing the number changes nothing.
- "Hold each rep" exercises already have a control, but it resets to the target each round. It will carry on to the next round, as reps do.

## Not included

- Editing from the Overview
- Changing the saved workout
- A list of what's coming on the exercise screen

## Approaches

1. **Overview (picked by the user):** the whole workout in one tap, with the exercise screen left uncluttered.
2. "Coming up" list on the exercise screen: no tap, but needs scrolling and covers only the current block.

## How

App only: the session already saves and uploads its own hold target, so no API or database change. Tests cover the line's text and load order, the hold control in each state, and the change carrying to later sets and surviving a save. Renders go in `tmp/`.
