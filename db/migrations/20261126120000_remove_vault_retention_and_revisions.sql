-- ============================================
-- Migration: 20261126120000_remove_vault_retention_and_revisions
-- Description: A deleted vault is deleted for good, and the previous bytes of a vault are not kept any more:
--              nothing could restore a deleted vault nor bring a revision back.
--              Removes the retention delay of the vaults (deleted_at) and their revisions (vault_revisions).
-- Author: Floris Robart
-- ============================================



-- migrate:up

-- ------------------------------------------
-- Table: vaults
-- ------------------------------------------

-- The vaults marked as deleted were only waiting for the end of their retention delay
DELETE FROM vaults WHERE deleted_at IS NOT NULL;

-- The name of a vault is now unique among every vault of a user: no deleted vault keeps a name any more
DROP INDEX vaults_user_id_name_active_unique;

ALTER TABLE vaults DROP COLUMN deleted_at;

CREATE UNIQUE INDEX vaults_user_id_name_unique ON vaults (user_id, name);



-- ------------------------------------------
-- Table: vault_revisions
-- ------------------------------------------

DROP TABLE vault_revisions;



-- migrate:down

-- ------------------------------------------
-- Table: vault_revisions
-- ------------------------------------------

-- The revisions deleted by the "up" section do not come back: the table is created empty
CREATE TABLE vault_revisions (
    id INTEGER PRIMARY KEY GENERATED ALWAYS AS IDENTITY,
    vault_id UUID NOT NULL,
    version INTEGER NOT NULL,

    content BYTEA NOT NULL,
    content_sha256 CHAR(64) NOT NULL,
    size_bytes INTEGER NOT NULL,

    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,

    -- The revisions of a vault go away with it
    CONSTRAINT vault_revisions_vault_id_fkey FOREIGN KEY (vault_id) REFERENCES vaults(id) ON DELETE CASCADE,
    CONSTRAINT vault_revisions_vault_id_version_unique UNIQUE (vault_id, version)
);



-- ------------------------------------------
-- Table: vaults
-- ------------------------------------------

DROP INDEX vaults_user_id_name_unique;

ALTER TABLE vaults ADD COLUMN deleted_at TIMESTAMPTZ;

CREATE UNIQUE INDEX vaults_user_id_name_active_unique ON vaults (user_id, name) WHERE deleted_at IS NULL;
