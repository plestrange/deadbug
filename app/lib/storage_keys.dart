/// Names of this device's stored settings that belong to the signed-in
/// account, kept here so LocalStore.useAccount clears the same keys the
/// screens write.
library;

/// kg or lb.
const weightUnitKey = 'weight_unit';

/// Kilometres or miles.
const distanceUnitKey = 'distance_unit';

/// Plates and bars owned.
const weightSettingsKey = 'weight_settings';

/// The bar picked for each exercise.
const barsByExerciseKey = 'bars_by_exercise';

/// Which folders are folded, followed by the list's name.
const foldedFoldersPrefix = 'folded_folders_';
