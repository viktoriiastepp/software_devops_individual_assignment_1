-- 003: count each player's finished games. The players table already holds data in production, so
-- this changes it in place: the column is added with a default (every existing row gets 0) and then
-- backfilled from the finished games each player took part in. Nothing is dropped or recreated.
ALTER TABLE players ADD games_played INT NOT NULL CONSTRAINT df_players_games_played DEFAULT 0;
GO
-- A separate batch, because SQL Server compiles a batch before running it and the new column
-- would not exist yet in the same batch.
UPDATE p
SET games_played = finished.games
FROM players AS p
JOIN (
    SELECT gp.player_id, COUNT(*) AS games
    FROM game_players AS gp
    JOIN games AS g ON g.id = gp.game_id
    WHERE g.status = 'finished'
    GROUP BY gp.player_id
) AS finished ON finished.player_id = p.id;
