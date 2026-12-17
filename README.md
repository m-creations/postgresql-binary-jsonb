<!--
SPDX-FileCopyrightText: © 2026 m-creations GmbH
SPDX-License-Identifier: PostgreSQL
-->

# binary_jsonb

A PostgreSQL extension that takes a `jsonb` value in its binary form.

`binary_jsonb(bytea) returns jsonb` accepts a complete `jsonb` datum
that the client built (the 4-byte varlena header and the container
tree), checks its structure, and returns it as `jsonb`. The server
parses no JSON text. `binary_jsonb_out(jsonb) returns bytea` gives the
stored datum back as it is.

The check makes the bytes safe to store: offsets and lengths stay in
bounds, object keys are sorted and unique, strings are valid UTF-8,
numerics are in their canonical form, padding is zeroed. A datum that
fails it is refused with an error. The database must be UTF-8.

```sql
CREATE EXTENSION binary_jsonb;
INSERT INTO t (j) VALUES (binary_jsonb($1));   -- $1: bytea
SELECT binary_jsonb_out(j) FROM t;
```

## Building

```sh
make && make install        # PGXS; needs the server headers, PostgreSQL 16 or later
```

`Dockerfile` builds an image of the official `postgres` image with the
extension installed. `.github/workflows/images.yml` builds one for
each supported PostgreSQL version and runs the tests in it, on every
push and pull request; on a tag it pushes them as
`ghcr.io/<owner>/postgres:<PostgreSQL version>`.

`debian/` builds one package per PostgreSQL major,
`postgresql-<major>-binary-jsonb`, against the packages of
apt.postgresql.org (`dpkg-buildpackage -b` after
`pg_buildext updatecontrol`). `make installcheck` runs the tests below
against an installed extension, in a database it creates.

## Tests

```sh
psql -d DATABASE -f test/verify.sql     # from the root of the repository
```

It compares the function with `jsonb_in` over a corpus of documents
and checks that damaged datums are refused. `test/gen-corpus.lisp`
makes the corpus with jaysimd, the library whose serialiser builds
such datums.

## Watching PostgreSQL

The validation follows the storage format of `jsonb` and `numeric`.
`upstream/snapshot/` holds the parts of the PostgreSQL sources that
define it, as they were at the commit named in `upstream/COMMIT`;
`upstream/regions.tsv` lists them. `script/check-upstream.sh` compares
them with a branch of PostgreSQL (default `master`) and fails with the
differences when one of them changed. The GitLab pipeline runs it on a
schedule, and `.github/workflows/upstream-watch.yml` daily, opening an
issue when it fails. After reading a change and adjusting the
validation where needed, `script/check-upstream.sh --update` takes the
new state.

The files in `upstream/snapshot/` are excerpts of PostgreSQL,
Copyright (c) 1996-2026, PostgreSQL Global Development Group, under
the PostgreSQL licence.

## Licence

PostgreSQL Licence; see `LICENSES/PostgreSQL.txt`. `NOTICE` lists
the third-party material.
