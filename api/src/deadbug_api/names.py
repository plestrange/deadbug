"""Exercise name matching.

Two custom exercises clash when their names have the same key: case, spaces, punctuation
and simple plurals are ignored, so "Bird dogs", "bird-dog" and "Birddog" all match.
The app has the same function in Dart; both are tested against
shared/exercise-name-key-cases.json.
"""

import re

_WORD = re.compile(r"[^\W_]+")


def _singular(word: str) -> str:
    if len(word) <= 2 or word.endswith("ss"):
        return word
    if word.endswith("ies"):
        return word[:-3] + "y"
    if word.endswith(("ches", "shes", "xes", "sses")):
        return word[:-2]
    if word.endswith("s"):
        return word[:-1]
    return word


def exercise_name_key(name: str) -> str:
    return "".join(_singular(word) for word in _WORD.findall(name.lower()))


# Tidying: one style for every name. Sentence case, keeping proper names and acronyms;
# the movement in the singular; standard hyphens ("push-up", "close-grip"); and a variant
# after " - " in parentheses. "Barbell Bench Presses - Medium Grip" becomes
# "Barbell bench press (medium grip)".

# Lower case, these would lose their meaning.
_PROPER = {
    word.lower(): word
    # One string is easier to read and edit than 24 quoted words.
    for word in (  # noqa: SIM905
        "Achilles Arnold BOSU Bradford Conan Cuban Frankenstein Gironda Janda Jefferson London "
        "Olympic Otis Pallof Rocky Romanian Russian Smith StairMaster Svend Tate Turkish "
        "Zercher Zottman"
    ).split()
}
# Plurals that are the exercise's name, and words that only look plural.
_KEEP_S = {
    "abs",
    "arms",
    "biceps",
    "cross",
    "elbows",
    "feet",
    "hands",
    "jacks",
    "knees",
    "legs",
    "mornings",
    "pass",
    "press",
    "quadriceps",
    "ropes",
    "scissors",
    "series",
    "stairs",
    "triceps",
    "wipers",
}
_IRREGULAR = {"calves": "calf", "flyes": "fly"}
# Words that end the movement's name: "Box squat with bands" is a squat.
_PREPOSITIONS = {
    "above",
    "across",
    "against",
    "at",
    "behind",
    "below",
    "between",
    "from",
    "into",
    "off",
    "on",
    "through",
    "to",
    "with",
}
_UP = re.compile(r"\b(push|pull|sit|chin|step|get|body|butt|muscle|leg|otis)[\s-]?(ups?)\b", re.I)
_SIDED = re.compile(r"\b(one|single|two)[\s-]?(arm|arms|leg|legged)\b", re.I)
_GRIP = re.compile(
    r"\b(close|wide|medium|narrow|neutral|reverse|mixed|clean)[\s-]?grip\b(\s+\w)?", re.I
)
_VARIANT = re.compile(r"\s+[-–—]\s*|\s*[-–—]\s+|-(?=SMR\b)")
_LETTERS = re.compile(r"[A-Za-z][A-Za-z']*")


def _standard_hyphens(text: str) -> str:
    text = _UP.sub(lambda m: f"{m[1]}-{m[2]}", text)
    text = _SIDED.sub(lambda m: f"{m[1]}-{m[2]}", text)
    # "Close-grip bench press", but "bench press (close grip)".
    return _GRIP.sub(lambda m: f"{m[1]}-grip{m[2]}" if m[2] else f"{m[1]} grip", text)


def _singular_word(word: str) -> str:
    """ "Push-Ups" -> "Push-Up"; only the last part of a hyphenated word changes."""
    *start, last = word.split("-")
    lower = last.lower()
    # Latin muscle names (tibialis, latissimus) aren't plurals.
    if not last.isalpha() or lower in _KEEP_S or lower.endswith(("is", "us")):
        return word
    singular = _IRREGULAR.get(lower) or _singular(lower)
    if singular == lower:
        return word
    if last[:1].isupper():
        singular = singular[:1].upper() + singular[1:]
    return "-".join([*start, singular])


def _singular_head(main: str) -> str:
    """The movement in the singular: the last word before any preposition, outside
    parentheses. Each of "Pull-Ups/Pulldowns" changes."""
    outside = re.sub(r"\([^)]*\)", lambda m: " " * len(m[0]), main)
    words = list(re.finditer(r"[\w'-]+(?:/[\w'-]+)*", outside))
    head = words[-1] if words else None
    for i, word in enumerate(words):
        if i > 0 and word[0].lower() in _PREPOSITIONS:
            head = words[i - 1]
            break
    if head is None:
        return main
    singular = "/".join(_singular_word(w) for w in head[0].split("/"))
    return main[: head.start()] + singular + main[head.end() :]


def _case(text: str) -> str:
    def word(m: re.Match[str]) -> str:
        w = m[0]
        base, s = (w[:-2], w[-2:]) if w.lower().endswith("'s") else (w, "")
        if base.lower() in _PROPER:
            return _PROPER[base.lower()] + s
        # Acronyms (EZ, SMR) and lettered bars (T-bar).
        if w.isupper() and (len(w) > 1 or text[m.end() : m.end() + 1] == "-"):
            return w
        return w.lower()

    text = _LETTERS.sub(word, text)
    return text[:1].upper() + text[1:]


def tidy_exercise_name(name: str) -> str:
    text = " ".join(name.split())
    if text.isupper():  # all in capitals: no acronyms to keep
        text = text.lower()
    parts = [part for part in _VARIANT.split(text) if part]
    if not parts:
        return text
    main, *variants = parts
    main = _standard_hyphens(main)
    # A foam-rolling (SMR) name is a muscle, not a movement: "Calves (SMR)".
    if "SMR" not in variants and "(SMR)" not in main:
        main = _singular_head(main)
    variants = [_standard_hyphens(v) for v in variants]
    if variants:
        main = f"{main} ({', '.join(variants)})"
    return _case(main)
