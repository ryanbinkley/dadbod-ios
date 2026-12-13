-- Codes that let someone take over a placeholder account: a person added before they had
-- the app (for example by importing old workouts). Entering the code after signing in moves
-- everything of the placeholder's into their own account. Deleted with the placeholder.
CREATE TABLE claims (
  code        TEXT PRIMARY KEY,
  user_id     TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at  TEXT NOT NULL
);
