export interface Env {
  DB: D1Database;
  /** Bundle IDs whose Sign in with Apple tokens are accepted, comma separated. */
  APPLE_BUNDLE_IDS: string;
  /** Claude API key (a Worker secret). Without it, workouts are read with simple rules instead. */
  ANTHROPIC_API_KEY?: string;
  /** "1" only when testing locally: allows signing in by name, with no Apple account. */
  DEV_AUTH?: string;
  /**
   * SHA-256 (hex) of a one-time key that opens POST /admin/import, for loading data from
   * elsewhere. Unset (the normal state), the route doesn't exist.
   */
  IMPORT_KEY_SHA256?: string;
}
