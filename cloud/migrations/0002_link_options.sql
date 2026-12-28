-- Optional expiry and password of a link. NULL means the link has neither.
ALTER TABLE uploads ADD COLUMN expires_at INTEGER;
ALTER TABLE uploads ADD COLUMN password_hash TEXT;
ALTER TABLE uploads ADD COLUMN password_salt TEXT;
