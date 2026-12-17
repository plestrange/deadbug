# ruff: noqa: E501
"""Built-in exercises that can be done with several things, merged or linked.

The rule: if you could just pick up something else and carry on, it's a resistance of one
exercise. If you'd go to different equipment (barbell, cable, machine), it stays a separate
exercise, linked so Swap offers it first. Grips, stances, one arm or two, and Olympic lifts
stay separate. See deadbug_api.resistance for what the columns mean.

Names are the tidied ones. Taking an entry out and re-importing undoes it.
"""

from typing import Any

from deadbug_api.resistance import WEIGHTED

# New name | link group | what it can be done with | the exercise it's made from = what that
# was done with, then any merged into it.
_MERGES = """
Arnold press | | dumbbell kettlebell | Arnold dumbbell press = dumbbell; Kettlebell Arnold press = kettlebell
Standing shoulder press | standing shoulder press | dumbbell kettlebell band | Standing dumbbell press = dumbbell; Two-arm kettlebell military press = kettlebell; Shoulder press (with bands) = band
Alternating shoulder press | | dumbbell kettlebell | Standing alternating dumbbell press = dumbbell; Alternating kettlebell press = kettlebell
See-saw press | | dumbbell kettlebell | See-saw press (alternating side press) = dumbbell; Kettlebell seesaw press = kettlebell
Seated shoulder press | seated shoulder press | dumbbell kettlebell | Seated dumbbell press = dumbbell; Dumbbell shoulder press = dumbbell
Overhead triceps extension | overhead triceps extension | dumbbell kettlebell band | Standing dumbbell triceps extension = dumbbell; Kettlebell overhead triceps extension = kettlebell; Speed band overhead triceps = band
Lying triceps extension | lying triceps extension | dumbbell kettlebell band | Lying dumbbell tricep extension = dumbbell; Band skull crusher = band
Upright row | upright row | dumbbell kettlebell band | Standing dumbbell upright row = dumbbell; Upright row (with bands) = band
Lateral raise | | dumbbell kettlebell band | Side lateral raise = dumbbell; Lateral raise (with bands) = band
Front raise | | dumbbell kettlebell band plate | Front two-dumbbell raise = dumbbell; Front dumbbell raise = dumbbell; Front plate raise = plate
Squat | squat | bodyweight dumbbell kettlebell band | Bodyweight squat = bodyweight; Dumbbell squat = dumbbell; Squat (with bands) = band
Crunch | | bodyweight dumbbell kettlebell plate medicine_ball | Crunch = bodyweight; Weighted crunch = medicine_ball
Bench dip | | loaded_bodyweight | Bench dip = loaded_bodyweight; Weighted bench dip = loaded_bodyweight
Pull-up | | loaded_bodyweight band | Pull-up = loaded_bodyweight; Weighted pull-up = loaded_bodyweight; Band assisted pull-up = band
Dumbbell bench press | bench press | dumbbell kettlebell band | Dumbbell bench press = dumbbell; Bench press (with bands) = band
Bent-over row | bent-over row | dumbbell kettlebell band | Bent over two-dumbbell row = dumbbell; Two-arm kettlebell row = kettlebell
One-arm row | | dumbbell kettlebell band | One-arm dumbbell row = dumbbell; One-arm kettlebell row = kettlebell
Reverse curl | reverse curl | dumbbell kettlebell band plate | Standing dumbbell reverse curl = dumbbell; Reverse plate curl = plate
Standing calf raise | standing calf raise | bodyweight dumbbell kettlebell band | Standing dumbbell calf raise = dumbbell; Calf raise (with bands) = band
Goblet squat | squat | dumbbell kettlebell plate | Goblet squat = kettlebell
Split squat | | bodyweight dumbbell kettlebell | Split squat with dumbbells = dumbbell; Split squat = bodyweight
Rear lunge | | bodyweight dumbbell kettlebell | Dumbbell rear lunge = dumbbell
Lunge | lunge | bodyweight dumbbell kettlebell | Dumbbell lunge = dumbbell
Walking lunge | walking lunge | bodyweight dumbbell kettlebell | Bodyweight walking lunge = bodyweight
Step-up | step-up | bodyweight dumbbell kettlebell | Dumbbell step-up = dumbbell
Squat to a bench | squat to a bench | bodyweight dumbbell kettlebell | Dumbbell squat to a bench = dumbbell
Plie squat | | bodyweight dumbbell kettlebell | Plie dumbbell squat = dumbbell
Jump squat | jump squat | bodyweight dumbbell kettlebell | Freehand jump squat = bodyweight
Good morning | good morning | bodyweight dumbbell kettlebell band plate medicine_ball | Good morning = bodyweight; Band good morning = band
Glute bridge | glute bridge | bodyweight dumbbell kettlebell band plate medicine_ball | Butt lift (bridge) = bodyweight
Single-leg glute bridge | | bodyweight dumbbell kettlebell plate | Single-leg glute bridge = bodyweight
One-legged deadlift | | bodyweight dumbbell kettlebell | Kettlebell one-legged deadlift = kettlebell
Stiff-legged deadlift | stiff-legged deadlift | dumbbell kettlebell band | Stiff-legged dumbbell deadlift = dumbbell
One-arm swing | swing | dumbbell kettlebell | One-arm kettlebell swing = kettlebell
One-arm push press | push press | dumbbell kettlebell | One-arm kettlebell push press = kettlebell
One-arm shoulder press | | dumbbell kettlebell band | Dumbbell one-arm shoulder press = dumbbell
Thruster | | dumbbell kettlebell | Kettlebell thruster = kettlebell
Halo | | dumbbell kettlebell plate | Kettlebell halo = kettlebell
Russian twist | russian twist | bodyweight dumbbell kettlebell plate medicine_ball | Russian twist = bodyweight
Biceps curl | biceps curl | dumbbell kettlebell band | Dumbbell bicep curl = dumbbell
Hammer curl | hammer curl | dumbbell kettlebell band | Hammer curl = dumbbell
Concentration curl | | dumbbell kettlebell band | Concentration curl = dumbbell
Shrug | shrug | dumbbell kettlebell band | Dumbbell shrug = dumbbell
Side bend | side bend | dumbbell kettlebell plate | Dumbbell side bend = dumbbell
Dumbbell floor press | floor press | dumbbell kettlebell | Dumbbell floor press = dumbbell
One-arm kettlebell floor press | one-arm floor press | dumbbell kettlebell | One-arm kettlebell floor press = kettlebell
"""

# Link group: exercises that stay as they are.
_LINKS = """
bench press: Barbell bench press (medium grip); Smith machine bench press; Machine bench press
incline bench press: Barbell incline bench press (medium grip); Incline dumbbell press; Smith machine incline bench press
decline bench press: Decline barbell bench press; Decline dumbbell bench press; Smith machine decline press
close-grip bench press: Close-grip barbell bench press; Close-grip EZ-bar press; Close-grip dumbbell press; Smith machine close-grip bench press
floor press: Floor press
one-arm floor press: One-arm floor press
bent-over row: Bent over barbell row; Smith machine bent over row
standing shoulder press: Standing military press; Cable shoulder press
seated shoulder press: Barbell shoulder press
push press: Push press; Double kettlebell push press
upright row: Upright barbell row; Upright cable row
shrug: Barbell shrug; Cable shrug
side bend: Barbell side bend
biceps curl: Barbell curl; EZ-bar curl; Standing biceps cable curl
preacher curl: Preacher curl; Two-arm dumbbell preacher curl; Cable preacher curl; Machine preacher curl
hammer curl: Cable hammer curl (rope attachment)
reverse curl: Reverse barbell curl; Reverse cable curl
wrist curl over a bench (palms up): Palms-up barbell wrist curl over a bench; Palms-up dumbbell wrist curl over a bench
wrist curl over a bench (palms down): Palms-down wrist curl over a bench; Palms-down dumbbell wrist curl over a bench
seated wrist curl (palms up): Seated palm-up barbell wrist curl; Seated dumbbell palms-up wrist curl
seated wrist curl (palms down): Seated palms-down barbell wrist curl; Seated dumbbell palms-down wrist curl
incline shoulder raise: Barbell incline shoulder raise; Dumbbell incline shoulder raise; Smith incline shoulder raise
overhead triceps extension: Standing overhead barbell triceps extension
lying triceps extension: EZ-bar skullcrusher; Lying triceps press; Cable lying triceps extension
seated lateral raise: Seated side lateral raise; Cable seated lateral raise
deadlift: Barbell deadlift; Trap bar deadlift; Cable deadlift
stiff-legged deadlift: Stiff-legged barbell deadlift; Smith machine stiff-legged deadlift
good morning: Stiff leg barbell good morning; Good morning off pins
swing: Pull through; Band good morning (pull through)
lunge: Barbell lunge
walking lunge: Barbell walking lunge
jump squat: Weighted jump squat
step-up: Barbell step-up
squat: Barbell squat; Smith machine squat; Weighted squat
squat to a bench: Barbell squat to a bench
glute bridge: Barbell glute bridge
standing calf raise: Standing barbell calf raise; Standing calf raise; Smith machine calf raise
seated calf raise: Barbell seated calf raise; Seated calf raise
internal rotation: Internal rotation with band; Cable internal rotation
external rotation: External rotation; External rotation with band; External rotation with cable
hip adduction: Band hip adduction; Cable hip adduction
chest crossover: Cross over (with bands); Cable crossover
pullover: Bent-arm dumbbell pullover; Bent-arm barbell pullover
russian twist: Cable Russian twist
reverse fly: Reverse fly; Back fly (with bands)
"""

# The source's Good morning is a barbell one; this one is held in your hands.
_GOOD_MORNING = "\n".join(
    [
        "Stand with your feet hip-width apart and your knees slightly bent. Hold the weight"
        " against your chest, or put your hands behind your head.",
        "Brace your core and keep your back flat.",
        "Push your hips back and lean forward until your torso is nearly parallel to the floor,"
        " or as far as your back stays flat.",
        "Drive your hips forward to stand back up, squeezing your glutes at the top.",
    ]
)

# Bodyweight lifts people add weight to, or take some off with a machine.
_LOADED = [
    "Chin-up",
    "One-arm chin-up",
    "Mixed-grip chin",
    "Side to side chins",
    "V-bar pull-up",
    "Wide-grip rear pull-up",
    "Dip (chest version)",
    "Dip (triceps version)",
    "Parallel bar dip",
    "Ring dip",
]

# The plain name went to the version you can pick up.
_RENAMED = {
    "Standing calf raise": "Machine standing calf raise",
}


def _parse() -> tuple[dict[str, dict[str, Any]], dict[str, str]]:
    fields: dict[str, dict[str, Any]] = {}
    into: dict[str, str] = {}

    def add(name: str, values: dict[str, Any]) -> None:
        if name in fields:
            raise ValueError(f"{name} is listed twice")
        fields[name] = values

    for line in _MERGES.strip().splitlines():
        new_name, group, offered, sources = (part.strip() for part in line.split("|"))
        first = None
        for source in sources.split(";"):
            name, usual = (part.strip() for part in source.split("="))
            values: dict[str, Any] = {
                "default_resistance": usual,
                "tracks_weight": usual in WEIGHTED,
            }
            if first is None:
                first = name
                values |= {
                    "name": new_name,
                    "resistances": offered.split(),
                    "link_group": group or None,
                    # Pull-ups: the band helps.
                    "band_assists": new_name == "Pull-up",
                }
            else:
                into[name] = first
            add(name, values)
    for name in _LOADED:
        add(
            name,
            {
                "resistances": ["loaded_bodyweight"],
                "default_resistance": "loaded_bodyweight",
                "tracks_weight": True,
            },
        )
    fields["Good morning"] |= {"instructions": _GOOD_MORNING, "equipment": None}
    for name, new_name in _RENAMED.items():
        add(name, {"name": new_name})
    for line in _LINKS.strip().splitlines():
        group, names = line.split(": ", 1)
        for name in names.split("; "):
            if name in _RENAMED:
                fields[name]["link_group"] = group
            else:
                add(name, {"link_group": group})
    return fields, into


# Columns that differ from the source's, by name; and which exercise each was merged into.
FIELDS, MERGED_INTO = _parse()
