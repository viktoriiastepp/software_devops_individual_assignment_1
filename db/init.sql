-- Local development only: creates one database and one login per service, plus a
-- separate *_test database per service that only the test suite uses.
-- Safe to run many times: every statement checks first whether the object exists.
-- Passwords come in as sqlcmd variables from docker-compose.yml, never hardcoded here.

IF DB_ID('bookings') IS NULL CREATE DATABASE bookings;
GO
IF DB_ID('matchmaking') IS NULL CREATE DATABASE matchmaking;
GO
IF DB_ID('bookings_test') IS NULL CREATE DATABASE bookings_test;
GO
IF DB_ID('matchmaking_test') IS NULL CREATE DATABASE matchmaking_test;
GO

IF SUSER_ID('bookings_app') IS NULL
    CREATE LOGIN bookings_app WITH PASSWORD = '$(BOOKINGS_DB_PASSWORD)';
GO
IF SUSER_ID('matchmaking_app') IS NULL
    CREATE LOGIN matchmaking_app WITH PASSWORD = '$(MATCHMAKING_DB_PASSWORD)';
GO

-- Each login becomes a user of its own databases only, with the same least-privilege roles as
-- on Azure (ADR-7, ADR-8): db_ddladmin to run its own migrations, db_datareader and db_datawriter
-- for the app, REFERENCES so its migrations can declare foreign keys. Not db_owner, and it cannot
-- even open the other service's databases. Re-running this file also removes an old db_owner grant.
USE bookings;
IF USER_ID('bookings_app') IS NULL CREATE USER bookings_app FOR LOGIN bookings_app;
IF IS_ROLEMEMBER('db_owner', 'bookings_app') = 1 ALTER ROLE db_owner DROP MEMBER bookings_app;
ALTER ROLE db_ddladmin ADD MEMBER bookings_app;
ALTER ROLE db_datareader ADD MEMBER bookings_app;
ALTER ROLE db_datawriter ADD MEMBER bookings_app;
GRANT REFERENCES ON SCHEMA::dbo TO bookings_app;
GO
USE bookings_test;
IF USER_ID('bookings_app') IS NULL CREATE USER bookings_app FOR LOGIN bookings_app;
IF IS_ROLEMEMBER('db_owner', 'bookings_app') = 1 ALTER ROLE db_owner DROP MEMBER bookings_app;
ALTER ROLE db_ddladmin ADD MEMBER bookings_app;
ALTER ROLE db_datareader ADD MEMBER bookings_app;
ALTER ROLE db_datawriter ADD MEMBER bookings_app;
GRANT REFERENCES ON SCHEMA::dbo TO bookings_app;
GO

USE matchmaking;
IF USER_ID('matchmaking_app') IS NULL CREATE USER matchmaking_app FOR LOGIN matchmaking_app;
IF IS_ROLEMEMBER('db_owner', 'matchmaking_app') = 1 ALTER ROLE db_owner DROP MEMBER matchmaking_app;
ALTER ROLE db_ddladmin ADD MEMBER matchmaking_app;
ALTER ROLE db_datareader ADD MEMBER matchmaking_app;
ALTER ROLE db_datawriter ADD MEMBER matchmaking_app;
GRANT REFERENCES ON SCHEMA::dbo TO matchmaking_app;
GO
USE matchmaking_test;
IF USER_ID('matchmaking_app') IS NULL CREATE USER matchmaking_app FOR LOGIN matchmaking_app;
IF IS_ROLEMEMBER('db_owner', 'matchmaking_app') = 1 ALTER ROLE db_owner DROP MEMBER matchmaking_app;
ALTER ROLE db_ddladmin ADD MEMBER matchmaking_app;
ALTER ROLE db_datareader ADD MEMBER matchmaking_app;
ALTER ROLE db_datawriter ADD MEMBER matchmaking_app;
GRANT REFERENCES ON SCHEMA::dbo TO matchmaking_app;
GO
