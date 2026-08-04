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
extension installed.
