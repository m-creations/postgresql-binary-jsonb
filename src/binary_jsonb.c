/*
 * binary_jsonb: takes a jsonb datum that a client built, as bytea,
 * and returns it as jsonb after a structural validation.
 *
 * SPDX-FileCopyrightText: © 2026 m-creations GmbH
 * SPDX-License-Identifier: PostgreSQL
 */
#include "postgres.h"

#include "fmgr.h"
#include "mb/pg_wchar.h"
#include "miscadmin.h"
#include "utils/jsonb.h"
#include "varatt.h"

PG_MODULE_MAGIC;

#define BJ_ERROR(...)											\
	ereport(ERROR,												\
			(errcode(ERRCODE_INVALID_BINARY_REPRESENTATION),	\
			 errmsg("invalid binary jsonb: " __VA_ARGS__)))

static void validate_container(const char *data, uint32 len, int level);

static uint32
read_u32(const char *p)
{
	uint32		v;

	memcpy(&v, p, sizeof(v));
	return v;
}

static uint16
read_u16(const char *p)
{
	uint16		v;

	memcpy(&v, p, sizeof(v));
	return v;
}

static void
validate_string(const char *s, uint32 len)
{
	if (memchr(s, '\0', len) != NULL)
		BJ_ERROR("string contains a NUL byte");
	/* errors via ereport on invalid UTF-8 */
	pg_verify_mbstr(PG_UTF8, s, len, false);
}

/* Validates one numeric datum that occupies exactly SPACE bytes. */
static void
validate_numeric(const char *p, uint32 space)
{
	uint32		vs;
	uint16		h;
	uint32		hdrsz;
	uint32		ndigits;
	int			weight;
	const char *digits;

	if (space < 6)
		BJ_ERROR("numeric too short");
	if ((((unsigned char) p[0]) & 0x03) != 0)
		BJ_ERROR("numeric header is not an uncompressed 4-byte varlena");
	vs = read_u32(p) >> 2;
	if (vs != space)
		BJ_ERROR("numeric length %u does not match its slot of %u bytes",
				 vs, space);

	h = read_u16(p + 4);
	if ((h & 0xC000) == 0xC000)
		BJ_ERROR("special numeric values (NaN/Infinity) are not valid in jsonb");

	if (h & 0x8000)				/* short format */
	{
		hdrsz = 6;
		weight = (h & 0x003F) | ((h & 0x0040) ? ~0x3F : 0);
	}
	else						/* long format */
	{
		int16		w;

		if (space < 8)
			BJ_ERROR("numeric too short for its long header");
		hdrsz = 8;
		w = (int16) read_u16(p + 6);
		weight = w;
		/* must not fit the short form (canonical encoding) */
		if ((h & 0x3FFF) <= 63 && weight >= -64 && weight <= 63)
			BJ_ERROR("numeric uses the long header where the short one fits");
	}

	if ((vs - hdrsz) % 2 != 0)
		BJ_ERROR("odd numeric digit area");
	ndigits = (vs - hdrsz) / 2;
	digits = p + hdrsz;

	for (uint32 i = 0; i < ndigits; i++)
	{
		uint16		d = read_u16(digits + 2 * i);

		if (d > 9999)
			BJ_ERROR("numeric digit out of range");
		if (d == 0 && (i == 0 || i == ndigits - 1))
			BJ_ERROR("numeric has non-canonical leading/trailing zero digits");
	}
	if (ndigits == 0)
	{
		/* canonical zero: positive, weight 0 (any dscale) */
		if (h & 0x8000)
		{
			if ((h & (0x2000 | 0x0040 | 0x003F)) != 0)
				BJ_ERROR("non-canonical numeric zero");
		}
		else if (weight != 0 || (h & 0xC000) != 0)
			BJ_ERROR("non-canonical numeric zero");
	}
}

static void
validate_container(const char *data, uint32 len, int level)
{
	uint32		header;
	uint32		count;
	bool		isobject;
	bool		isscalar;
	uint64		nentries;
	const char *entries;
	const char *dataProper;
	uint32		datalen;
	uint32		running = 0;
	const char *prev_key = NULL;
	uint32		prev_key_len = 0;

	check_stack_depth();

	if (len < 4)
		BJ_ERROR("container truncated");
	header = read_u32(data);
	count = header & JB_CMASK;
	isobject = (header & JB_FOBJECT) != 0;
	isscalar = (header & JB_FSCALAR) != 0;

	if (isobject == ((header & JB_FARRAY) != 0))
		BJ_ERROR("container is not exactly one of object/array");
	if (isscalar && (isobject || count != 1 || level != 0))
		BJ_ERROR("raw-scalar pseudo-array outside the document root");

	nentries = isobject ? (uint64) count * 2 : count;
	if (4 + nentries * 4 > len)
		BJ_ERROR("JEntry array exceeds container");
	entries = data + 4;
	dataProper = entries + nentries * 4;
	datalen = len - 4 - (uint32) (nentries * 4);

	for (uint64 i = 0; i < nentries; i++)
	{
		uint32		je = read_u32(entries + 4 * i);
		uint32		jtype = je & JENTRY_TYPEMASK;
		uint32		childoff = running;
		uint32		childlen;

		if (je & JENTRY_HAS_OFF)
		{
			uint32		end = je & JENTRY_OFFLENMASK;

			if (end < running || end > datalen)
				BJ_ERROR("JEntry end offset out of range");
			childlen = end - running;
		}
		else
		{
			childlen = je & JENTRY_OFFLENMASK;
			if (childlen > datalen - running)
				BJ_ERROR("JEntry length out of range");
		}

		if (isobject && i < count && jtype != JENTRY_ISSTRING)
			BJ_ERROR("object key is not a string");

		switch (jtype)
		{
			case JENTRY_ISSTRING:
				validate_string(dataProper + childoff, childlen);
				if (isobject && i < count)
				{
					const char *key = dataProper + childoff;

					if (prev_key != NULL)
					{
						int			cmp;

						if (prev_key_len != childlen)
							cmp = (prev_key_len < childlen) ? -1 : 1;
						else
						{
							cmp = memcmp(prev_key, key, childlen);
							if (cmp == 0)
								BJ_ERROR("duplicate object key");
						}
						if (cmp > 0)
							BJ_ERROR("object keys are not sorted");
					}
					prev_key = key;
					prev_key_len = childlen;
				}
				break;

			case JENTRY_ISNUMERIC:
			case JENTRY_ISCONTAINER:
				{
					uint32		aligned = INTALIGN(childoff);
					uint32		pad = aligned - childoff;

					if (childlen < pad)
						BJ_ERROR("padded node shorter than its padding");
					for (uint32 b = 0; b < pad; b++)
						if (dataProper[childoff + b] != 0)
							BJ_ERROR("alignment padding is not zeroed");
					if (jtype == JENTRY_ISNUMERIC)
						validate_numeric(dataProper + aligned,
										 childlen - pad);
					else
					{
						if (isscalar)
							BJ_ERROR("raw-scalar element is a container");
						validate_container(dataProper + aligned,
										   childlen - pad, level + 1);
					}
				}
				break;

			case JENTRY_ISBOOL_TRUE:
			case JENTRY_ISBOOL_FALSE:
			case JENTRY_ISNULL:
				if (childlen != 0)
					BJ_ERROR("literal carries payload bytes");
				break;

			default:
				BJ_ERROR("unknown JEntry type");
		}

		running += childlen;
	}

	if (running != datalen)
		BJ_ERROR("container data has trailing slack");
}

PG_FUNCTION_INFO_V1(binary_jsonb_in);

Datum
binary_jsonb_in(PG_FUNCTION_ARGS)
{
	bytea	   *in = PG_GETARG_BYTEA_PP(0);
	const char *payload = VARDATA_ANY(in);
	uint32		len = VARSIZE_ANY_EXHDR(in);
	Jsonb	   *result;

	if (GetDatabaseEncoding() != PG_UTF8)
		ereport(ERROR,
				(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
				 errmsg("binary_jsonb requires a UTF-8 database")));

	if (len < 8)
		BJ_ERROR("datum shorter than headers");

	/* copy first: a short-header bytea leaves the payload unaligned */
	result = (Jsonb *) palloc(len);
	memcpy(result, payload, len);

	if ((((unsigned char *) result)[0] & 0x03) != 0)
		BJ_ERROR("embedded header is not an uncompressed 4-byte varlena");
	if (VARSIZE(result) != len)
		BJ_ERROR("embedded length %u does not match payload length %u",
				 (uint32) VARSIZE(result), len);

	validate_container(VARDATA(result), len - VARHDRSZ, 0);

	PG_RETURN_JSONB_P(result);
}

PG_FUNCTION_INFO_V1(binary_jsonb_out);

/* jsonb to bytea: the datum as it is, relabelled; no copy */
Datum
binary_jsonb_out(PG_FUNCTION_ARGS)
{
	Jsonb	   *jb = PG_GETARG_JSONB_P(0);

	PG_RETURN_BYTEA_P(jb);
}
