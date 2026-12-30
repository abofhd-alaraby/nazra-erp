BEGIN;
SET TRANSACTION READ ONLY;
-- No-op rollback: the gate only probes and rolls back its own test data.
ROLLBACK;
