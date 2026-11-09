/// Customer-facing wording only; never changes stored operating states.
String smartBinStatusLabel(String status) => switch (status) {
  'normal' => 'Normal',
  'almost_full' => 'Almost full',
  'full' => 'Full',
  'offline' || 'maintenance' => 'Unavailable',
  _ => 'Unavailable',
};
