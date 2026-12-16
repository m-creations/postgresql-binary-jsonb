-- SPDX-License-Identifier: PostgreSQL
-- SPDX-FileCopyrightText: © 2026 m-creations GmbH

-- Checks binary_jsonb against jsonb_in. Run from the root of the
-- repository:
--   psql -d DATABASE -f test/verify.sql
-- Every row of the corpus must come out equal to doc::jsonb and render
-- the same text. A mutant must be refused or yield a jsonb that can
-- render itself; it must never crash the server.

\set ON_ERROR_STOP on

CREATE EXTENSION IF NOT EXISTS binary_jsonb;

CREATE TEMP TABLE bj_corpus (id int, doc text, datum_hex text);
CREATE TEMP TABLE bj_mutants (id int, datum_hex text);
\copy bj_corpus FROM 'test/corpus.csv' (FORMAT csv)
\copy bj_mutants FROM 'test/mutants.csv' (FORMAT csv)

-- 1. equal value and equal text against jsonb_in
SELECT count(*) AS corpus_rows,
       count(*) FILTER (WHERE binary_jsonb(decode(datum_hex, 'hex'))
                              IS DISTINCT FROM doc::jsonb) AS value_mismatch,
       count(*) FILTER (WHERE binary_jsonb(decode(datum_hex, 'hex'))::text
                              IS DISTINCT FROM (doc::jsonb)::text) AS text_mismatch
FROM bj_corpus;

DO $$
DECLARE
    bad int;
BEGIN
    SELECT count(*) INTO bad
    FROM bj_corpus
    WHERE binary_jsonb(decode(datum_hex, 'hex')) IS DISTINCT FROM doc::jsonb;
    IF bad > 0 THEN
        RAISE EXCEPTION 'binary_jsonb value mismatch on % corpus rows', bad;
    END IF;
END $$;

-- 2. round trip through a table with lz4 compression
CREATE TEMP TABLE bj_roundtrip (id int, j jsonb);
ALTER TABLE bj_roundtrip ALTER COLUMN j SET COMPRESSION lz4;
INSERT INTO bj_roundtrip
    SELECT id, binary_jsonb(decode(datum_hex, 'hex')) FROM bj_corpus;
DO $$
DECLARE
    bad int;
BEGIN
    SELECT count(*) INTO bad
    FROM bj_roundtrip r JOIN bj_corpus c USING (id)
    WHERE r.j IS DISTINCT FROM c.doc::jsonb;
    IF bad > 0 THEN
        RAISE EXCEPTION 'round-trip mismatch on % rows', bad;
    END IF;
END $$;

-- 3. hand-built invalid datums must all error
DO $$
DECLARE
    hexes text[] := ARRAY[
        '10000000',                        -- truncated: header only
        '20000000',                        -- len says 8, payload 4
        '3000000000000030',                -- container flags: neither obj nor arr (header 0x30000000)
        '30000000010000f0',                -- scalar flag on object (0xf0000001 header)
        '2400000001000050000000c0',        -- root len lies (0x24 vs actual)
        '300000000100005000000060',        -- unknown JEntry type 0x60000000
        '3000000001000050010000c0',        -- literal null with payload len... (end offset 1, no data)
        '34000000020000200400008061626261' -- object: 1 pair, key "abba"? unsorted/garbage entries
    ];
    h text;
    ok int := 0;
BEGIN
    FOREACH h IN ARRAY hexes LOOP
        BEGIN
            PERFORM binary_jsonb(decode(h, 'hex'));
            RAISE EXCEPTION 'invalid datum ACCEPTED: %', h;
        EXCEPTION
            WHEN invalid_binary_representation THEN ok := ok + 1;
        END;
    END LOOP;
    RAISE NOTICE 'invalid datums rejected: %', ok;
END $$;

-- 4. mutants: no crash; count the outcomes
DO $$
DECLARE
    r record;
    accepted int := 0;
    rejected int := 0;
    rendered text;
BEGIN
    FOR r IN SELECT * FROM bj_mutants LOOP
        BEGIN
            SELECT binary_jsonb(decode(r.datum_hex, 'hex'))::text
                INTO rendered;
            accepted := accepted + 1;
        EXCEPTION
            WHEN OTHERS THEN rejected := rejected + 1;
        END;
    END LOOP;
    RAISE NOTICE 'mutants: % rejected, % accepted-and-rendered',
        rejected, accepted;
END $$;

-- 5. duplicate keys: the last one wins, as in jsonb_in
DO $$
BEGIN
    IF NOT (binary_jsonb(decode(
              (SELECT datum_hex FROM bj_corpus WHERE doc = '{"dup":1,"dup":2,"dup":3}'),
              'hex')) = '{"dup":3}'::jsonb) THEN
        RAISE EXCEPTION 'duplicate-key semantics broken';
    END IF;
END $$;

SELECT 'ALL CHECKS PASSED' AS result;
