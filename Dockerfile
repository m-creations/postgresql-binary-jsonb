# SPDX-License-Identifier: PostgreSQL
# SPDX-FileCopyrightText: © 2026 m-creations GmbH

# Builds the extension against BASE_IMAGE and installs it into the same
# image, so the ABI matches.
ARG BASE_IMAGE=postgres:19

FROM ${BASE_IMAGE} AS builder
# the official postgres images set PG_MAJOR
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       build-essential postgresql-server-dev-${PG_MAJOR} \
    && rm -rf /var/lib/apt/lists/*
COPY . /src
WORKDIR /src
RUN make clean && make && make install DESTDIR=/out

FROM ${BASE_IMAGE}
# the tree under /out mirrors the installation paths
COPY --from=builder /out/ /
