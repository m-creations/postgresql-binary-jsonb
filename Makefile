# SPDX-License-Identifier: PostgreSQL
# SPDX-FileCopyrightText: © 2026 m-creations GmbH

# PGXS build; needs the server headers of the PostgreSQL it is built for.
EXTENSION = binary_jsonb
MODULE_big = binary_jsonb
OBJS = src/binary_jsonb.o
DATA = sql/binary_jsonb--0.1.sql sql/binary_jsonb--0.1--0.2.sql sql/binary_jsonb--0.2.sql
PG_CONFIG ?= pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)
