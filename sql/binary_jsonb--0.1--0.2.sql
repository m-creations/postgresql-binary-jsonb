-- SPDX-License-Identifier: PostgreSQL
-- SPDX-FileCopyrightText: © 2026 m-creations GmbH

-- A jsonb value as bytea: the datum as it is stored.
CREATE FUNCTION binary_jsonb_out(jsonb) RETURNS bytea
AS 'MODULE_PATHNAME', 'binary_jsonb_out'
LANGUAGE C STRICT IMMUTABLE PARALLEL SAFE;
