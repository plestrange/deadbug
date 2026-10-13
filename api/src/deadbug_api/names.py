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
