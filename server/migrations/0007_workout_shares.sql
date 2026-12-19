-- A workout shows only for the person who wrote it and the people they share it with
-- (before, everyone linked as trainer or client saw all of each other's workouts).
CREATE TABLE workout_shares (
  workout_id  TEXT NOT NULL REFERENCES workouts(id) ON DELETE CASCADE,
  user_id     TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at  TEXT NOT NULL,
  PRIMARY KEY (workout_id, user_id)
);
CREATE INDEX workout_shares_user ON workout_shares (user_id);

-- Keep what people already did together: a workout is shared with everyone who did it.
INSERT OR IGNORE INTO workout_shares (workout_id, user_id, created_at)
SELECT DISTINCT s.workout_id, sp.user_id, strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
FROM sessions s
JOIN session_people sp ON sp.session_id = s.id
JOIN workouts w ON w.id = s.workout_id
WHERE sp.user_id != w.author_id;
