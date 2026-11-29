"""Migration 003 must keep existing rows and fill the new column from the data already there."""
import os

import db
import migrate
from matchmaking import repository as repo

MIGRATION_003 = os.path.join(migrate.MIGRATIONS_DIR, "003_player_games_played.sql")


def test_every_migration_is_recorded_once(migrated):
    versions = [row["version"] for row in db.fetch_all("SELECT version FROM schema_migrations ORDER BY version")]
    assert versions == [version for version, _ in migrate.migration_files()]
    assert migrate.apply_pending() == []


def test_003_backfills_games_played_from_finished_games_and_keeps_rows(clean_db):
    finished = repo.create_game(booking_id=1)
    still_open = repo.create_game(booking_id=2)
    ids = [repo.get_or_create_player(user_id=i, name=f"Player {i}")["id"] for i in range(1, 6)]
    for player_id in ids[:4]:
        repo.add_player_to_game(finished, player_id)
    repo.assign_teams(finished, ids[:2], ids[2:4])
    db.execute("UPDATE games SET status = 'finished', winning_team = 1 WHERE id = %s", (finished,))
    repo.add_player_to_game(still_open, ids[4])
    repo.add_player_to_game(still_open, ids[0])
    db.execute("UPDATE players SET games_played = 0")  # the rows as they were before 003

    backfill = migrate.split_batches(open(MIGRATION_003, encoding="utf-8").read())[-1]
    db.execute(backfill)

    played = {row["id"]: row["games_played"] for row in db.fetch_all("SELECT id, games_played FROM players")}
    assert [played[player_id] for player_id in ids] == [1, 1, 1, 1, 0]
    assert len(played) == 5
