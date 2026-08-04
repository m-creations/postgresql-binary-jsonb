\echo Use "CREATE EXTENSION binary_jsonb" to load this file. \quit

-- A jsonb datum built by the client, as bytea, to jsonb after validation.
CREATE FUNCTION binary_jsonb(bytea) RETURNS jsonb
AS 'MODULE_PATHNAME', 'binary_jsonb_in'
LANGUAGE C STRICT IMMUTABLE PARALLEL SAFE;
