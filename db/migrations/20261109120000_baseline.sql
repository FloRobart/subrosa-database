-- ============================================
-- Migration: 20261109120000_baseline
-- Description: Initial schema of the SubRosa database
--              (vaults with their retention delay, their revisions, updated_at function and trigger).
-- Author: Floris Robart
-- ============================================



-- migrate:up

-- ------------------------------------------
-- Functions
-- ------------------------------------------

-- Function to update the updated_at field
-- This function will be called by a trigger before each update
CREATE OR REPLACE FUNCTION update_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = CURRENT_TIMESTAMP;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;



-- ------------------------------------------
-- Table: vaults
-- ------------------------------------------

-- Create the vaults table to store the vault files of the users.
-- The server never decrypts a file: content holds its bytes as the client sent them, an
-- encrypted envelope the server cannot read.
-- version grows by one at every update of the bytes. A client sends the version it last saw
-- to update them, so that a change made on another device is never overwritten unseen.
-- A deleted vault is only marked with the date of its deletion (deleted_at). The API keeps it,
-- with its revisions, during a retention delay (30 days by default) in which the user can
-- restore it. Once the delay is over, the API deletes the row for good, and its revisions
-- with it (ON DELETE CASCADE). The API also deletes it earlier, from the one deleted first,
-- when the user creates a vault while already having 20 of them, the deleted ones included.
CREATE TABLE vaults (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id INTEGER NOT NULL,
    name VARCHAR(255) NOT NULL,

    content BYTEA NOT NULL,
    content_sha256 CHAR(64) NOT NULL,
    size_bytes INTEGER NOT NULL,
    version INTEGER NOT NULL DEFAULT 1,

    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    deleted_at TIMESTAMPTZ,

    -- validations
    CONSTRAINT check_vaults_version_positive CHECK (version >= 1),
    CONSTRAINT check_vaults_size_positive CHECK (size_bytes > 0)
);

-- Every query of the API filters the vaults by user
CREATE INDEX vaults_user_id_idx ON vaults (user_id);

-- A user cannot have two files with the same name. A deleted vault keeps its name, and the
-- user may create a new vault with it in the meantime: the name only has to be unique among
-- the vaults that are not deleted. Restoring a vault whose name was taken again breaks this
-- index, which the API answers with a conflict.
CREATE UNIQUE INDEX vaults_user_id_name_active_unique ON vaults (user_id, name) WHERE deleted_at IS NULL;



-- ------------------------------------------
-- Table: vault_revisions
-- ------------------------------------------

-- Create the vault_revisions table to keep the bytes of a vault before each of its updates.
-- The API keeps the 10 most recent revisions of a vault, to get a previous version back.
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
-- Triggers: keep updated_at up to date
-- ------------------------------------------

CREATE TRIGGER update_vaults_updated_at
BEFORE UPDATE ON vaults
FOR EACH ROW
EXECUTE FUNCTION update_updated_at();



-- migrate:down

-- Dropping a table also drops its triggers, its indexes and its constraints
DROP TABLE IF EXISTS vault_revisions;
DROP TABLE IF EXISTS vaults;

DROP FUNCTION IF EXISTS update_updated_at();
