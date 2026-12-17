export interface Env {
  DB: D1Database;
  /** Bundle IDs whose Sign in with Apple tokens are accepted, comma separated. */
  APPLE_BUNDLE_IDS: string;
  /** Claude API key (a Worker secret). Without it, workouts are read with simple rules instead. */
  ANTHROPIC_API_KEY?: string;
  /** The contact address on the privacy and support pages (a Worker secret, kept out of the code). */
  SUPPORT_EMAIL?: string;
  /** "1" only when testing locally: allows signing in by name, with no Apple account. */
  DEV_AUTH?: string;
}
