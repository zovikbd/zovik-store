-- Remove the default anonymous table grants for future tables created by postgres
-- in the public schema. Public catalogue access is granted explicitly per table.
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
REVOKE ALL ON TABLES FROM anon;
