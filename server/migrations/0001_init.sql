-- DadBod's database (Cloudflare D1, which is SQLite).
-- Times are ISO 8601 text in UTC; workout dates are plain YYYY-MM-DD in the lifter's own day.
-- Weights are pounds.

CREATE TABLE users (
  id          TEXT PRIMARY KEY,
  apple_sub   TEXT UNIQUE,              -- Sign in with Apple's stable user ID
  name        TEXT NOT NULL DEFAULT '',
  created_at  TEXT NOT NULL
);

-- Sign-in tokens the app keeps in the Keychain. Only a SHA-256 hash is stored.
CREATE TABLE auth_tokens (
  token_hash   TEXT PRIMARY KEY,
  user_id      TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at   TEXT NOT NULL,
  last_used_at TEXT
);

-- Codes that link two people. kind is what the person who uses the code becomes
-- to the person who made it: 'client' (made by a trainer) or 'trainer' (made by a client).
CREATE TABLE invites (
  code        TEXT PRIMARY KEY,
  from_user   TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind        TEXT NOT NULL CHECK (kind IN ('client', 'trainer')),
  created_at  TEXT NOT NULL,
  expires_at  TEXT NOT NULL,
  used_by     TEXT REFERENCES users(id) ON DELETE SET NULL,
  used_at     TEXT
);

-- Who trains whom. A trainer sees and logs for their clients.
CREATE TABLE coaching (
  trainer_id  TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  client_id   TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at  TEXT NOT NULL,
  PRIMARY KEY (trainer_id, client_id)
);

-- One shared exercise list, so "Smith squat" means the same thing in every workout.
--   weight:     sets x reps x pounds (counts toward max weight and estimated 1-rep max)
--   bodyweight: sets x reps
--   timed:      sets x seconds
--   checkoff:   warm-ups and mobility, just ticked off
CREATE TABLE exercises (
  id          TEXT PRIMARY KEY,
  name        TEXT NOT NULL,
  kind        TEXT NOT NULL CHECK (kind IN ('weight', 'bodyweight', 'timed', 'checkoff')),
  created_by  TEXT REFERENCES users(id) ON DELETE SET NULL,
  created_at  TEXT NOT NULL
);
CREATE UNIQUE INDEX exercises_name ON exercises (lower(name));

-- Other ways of writing an exercise ("smith squats", "smith machine squat"), normalized.
-- Learned from every workout that's saved, so the same line never needs the AI twice.
CREATE TABLE exercise_aliases (
  alias        TEXT PRIMARY KEY,
  exercise_id  TEXT NOT NULL REFERENCES exercises(id) ON DELETE CASCADE
);

-- A workout as written ("Leg day A"). saved = 1 keeps it in the library to reuse.
CREATE TABLE workouts (
  id          TEXT PRIMARY KEY,
  author_id   TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  title       TEXT NOT NULL,
  text        TEXT NOT NULL,
  saved       INTEGER NOT NULL DEFAULT 0,
  created_at  TEXT NOT NULL,
  updated_at  TEXT NOT NULL
);
CREATE INDEX workouts_author ON workouts (author_id, saved);

CREATE TABLE workout_items (
  workout_id    TEXT NOT NULL REFERENCES workouts(id) ON DELETE CASCADE,
  position      INTEGER NOT NULL,
  exercise_id   TEXT NOT NULL REFERENCES exercises(id),
  line          TEXT NOT NULL,          -- as written
  prescription  TEXT,                   -- "3x10", "30s", if the line said
  PRIMARY KEY (workout_id, position)
);

-- One time doing a workout, by one or more people together.
CREATE TABLE sessions (
  id          TEXT PRIMARY KEY,
  workout_id  TEXT REFERENCES workouts(id) ON DELETE SET NULL,
  title       TEXT NOT NULL,
  date        TEXT NOT NULL,
  created_by  TEXT REFERENCES users(id) ON DELETE SET NULL,
  created_at  TEXT NOT NULL,
  finished_at TEXT
);

-- The exercise list is copied at the start, so editing or deleting the workout later
-- never changes a past session, and an exercise can be added mid-session.
CREATE TABLE session_items (
  session_id    TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
  position      INTEGER NOT NULL,
  exercise_id   TEXT NOT NULL REFERENCES exercises(id),
  line          TEXT NOT NULL,
  prescription  TEXT,
  PRIMARY KEY (session_id, position)
);

CREATE TABLE session_people (
  session_id  TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
  user_id     TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  PRIMARY KEY (session_id, user_id)
);
CREATE INDEX session_people_user ON session_people (user_id);

-- Each person's own sets. exercise_id and date are copied in so progress queries are simple.
CREATE TABLE sets (
  session_id   TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
  user_id      TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  position     INTEGER NOT NULL,         -- which session item
  set_no       INTEGER NOT NULL,         -- 1, 2, 3...
  exercise_id  TEXT NOT NULL REFERENCES exercises(id),
  date         TEXT NOT NULL,
  weight       REAL,
  reps         INTEGER,
  seconds      INTEGER,
  done         INTEGER NOT NULL DEFAULT 1,
  updated_at   TEXT NOT NULL,
  PRIMARY KEY (session_id, user_id, position, set_no)
);
CREATE INDEX sets_progress ON sets (user_id, exercise_id, date);
