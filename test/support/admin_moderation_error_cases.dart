/// Stable moderation errors exercised at transport, ViewModel and UI
/// boundaries.
const adminModerationErrorCases = <(String, int, String)>[
  ('START_DATE_REQUIRED', 422, 'Imposta una data di inizio'),
  ('PROMOTION_INVALID_DATE_RANGE', 422, 'Correggi le date'),
  ('SUBMISSION_CHANGED', 409, 'I dati sono cambiati'),
  ('PROMOTION_CITY_NOT_FOUND', 422, 'La città non corrisponde'),
  ('PROMOTION_ASSETS_CHANGED', 409, 'Le foto del contributo sono cambiate'),
  ('PROMOTION_TARGET_CONFLICT', 409, 'già stato pubblicato'),
];
