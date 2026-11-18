/// Four-state display vocabulary. Legacy values safely display Unavailable.
String smartBinStatusLabel(String status) => switch (status) {
  'normal' => 'Normal',
  'almost_full' => 'Almost full',
  'full' => 'Full',
  'unavailable' || 'offline' || 'maintenance' => 'Unavailable',
  _ => 'Unavailable',
};
