-- Which part of the workout a line is in: 'warmup', or NULL for the working sets.
ALTER TABLE workout_items ADD COLUMN section TEXT;
ALTER TABLE session_items ADD COLUMN section TEXT;
