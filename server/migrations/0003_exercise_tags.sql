-- Tags for sorting and filtering the exercise list. Each is one word from a fixed list (see
-- TAGS in src/text.ts), or NULL when not set yet.
ALTER TABLE exercises ADD COLUMN body_part TEXT;
ALTER TABLE exercises ADD COLUMN movement TEXT;
ALTER TABLE exercises ADD COLUMN role TEXT;
ALTER TABLE exercises ADD COLUMN equipment TEXT;

-- How one line of a workout is logged, when it differs from the exercise's usual kind
-- (a Copenhagen done for time one day and with a weight the next). NULL: the exercise's kind.
ALTER TABLE workout_items ADD COLUMN kind TEXT;
ALTER TABLE session_items ADD COLUMN kind TEXT;
