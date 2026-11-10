-- ============================================
-- Migration: 20261110120000_add_deleted_at_to_vaults
-- Description: Deletion of a vault with a retention delay (deleted_at): a deleted vault is kept,
--              with its revisions, until the API restores it or purges it. The name of a vault
--              only has to be unique among the vaults that are not deleted.
-- Author: Floris Robart
-- ============================================



-- migrate:up

-- ------------------------------------------
-- Table: vaults
-- ------------------------------------------

-- A deleted vault is only marked with the date of its deletion. The API keeps it, with its revisions,
-- during a retention delay (30 days by default) in which the user can restore it. Once the delay is
-- over, the API deletes the row for good, and its revisions with it (ON DELETE CASCADE).
ALTER TABLE vaults ADD COLUMN deleted_at TIMESTAMPTZ;

-- A deleted vault keeps its name, and the user may create a new vault with it in the meantime:
-- the name only has to be unique among the vaults that are not deleted. Restoring a vault whose
-- name was taken again breaks this index, which the API answers with a conflict.
ALTER TABLE vaults DROP CONSTRAINT vaults_user_id_name_unique;
CREATE UNIQUE INDEX vaults_user_id_name_active_unique ON vaults (user_id, name) WHERE deleted_at IS NULL;



-- migrate:down

-- Without deleted_at, the deleted vaults would come back as if they had never been deleted, and two
-- vaults of a user could share a name: the deleted vaults are deleted for good first.
DELETE FROM vaults WHERE deleted_at IS NOT NULL;

DROP INDEX IF EXISTS vaults_user_id_name_active_unique;
ALTER TABLE vaults ADD CONSTRAINT vaults_user_id_name_unique UNIQUE (user_id, name);

ALTER TABLE vaults DROP COLUMN deleted_at;
