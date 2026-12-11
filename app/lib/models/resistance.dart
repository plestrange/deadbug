/// What an exercise is done with. One you could just pick up instead (a
/// kettlebell for a dumbbell) is a resistance of the same exercise; barbell,
/// cable and machine versions are exercises of their own. Many exercises have
/// no resistances to choose from. See the API's resistance.py.
library;

/// Every resistance, in the order they're offered.
const allResistances = [
  'bodyweight',
  loadedBodyweight,
  'dumbbell',
  'kettlebell',
  'band',
  'plate',
  'medicine_ball',
  'weight',
];

/// A bodyweight lift such as a pull-up, with weight added or, below zero,
/// assistance. It takes the place of bodyweight and added weight.
const loadedBodyweight = 'loaded_bodyweight';

/// Logged with a weight.
bool isWeighted(String? resistance) =>
    resistance != null && resistance != 'bodyweight' && resistance != 'band';

/// e.g. "Kettlebell", "Added weight"
String resistanceLabel(String resistance) => switch (resistance) {
  'medicine_ball' => 'Medicine ball',
  'weight' => 'Added weight',
  loadedBodyweight => 'Bodyweight ±',
  _ => resistance[0].toUpperCase() + resistance.substring(1),
};

/// What was lifted, in words: "35 lb kettlebell", "Kettlebell" with no weight
/// known, "Bodyweight", or a band's name. Null with nothing to say.
String? loadLabel(String? resistance, {String? weight, String? band}) {
  if (resistance == null || band != null) return weight ?? band;
  // That says it all: "BW + 25 lb".
  if (resistance == loadedBodyweight) return weight;
  final label = resistanceLabel(resistance);
  return weight == null ? label : '$weight ${label.toLowerCase()}';
}
