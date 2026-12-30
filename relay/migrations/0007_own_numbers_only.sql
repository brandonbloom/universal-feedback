-- Reports from before 0006 keep the number they had. After this, nothing uses the
-- shared `number`. A later migration can drop it, once no running Worker needs it.
-- Rows without an own number are from before 2026.12.22, and stay out of sight.
-- Reviewed UPDATE: fills only empty own numbers, and changes nothing else.
UPDATE reports SET own_number=number WHERE own_number IS NULL AND number IS NOT NULL;
