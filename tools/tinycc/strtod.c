/*
 * strtod and strtof with integers only, for the Pharo machine, where a
 * program can carry a double but not compute with one. A compiler needs no
 * more: it reads a number and writes its bits into an object file.
 *
 * Exactly rounded, to nearest and to even: the decimal number is a fraction
 * of two large integers, and the bits of the result are those of a long
 * division. Slow and short, which suits a source that has a few such
 * constants. No hexadecimal numbers, infinities or NaNs; musl's strtod,
 * which has them, computes with long double.
 */
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* 800 digits times 10^1100, and room to shift: more than any double needs. */
#define WORDS 220
#define DIGITS 800

struct number { uint32_t word[WORDS]; };

static void multiply_add(struct number *n, uint32_t factor, uint32_t carry)
{
	for (int i = 0; i < WORDS; i++) {
		uint64_t v = (uint64_t)n->word[i] * factor + carry;

		n->word[i] = (uint32_t)v;
		carry = (uint32_t)(v >> 32);
	}
}

static int length(const struct number *n)
{
	for (int i = WORDS - 1; i >= 0; i--)
		if (n->word[i])
			return 32 * i + 32 - __builtin_clz(n->word[i]);
	return 0;
}

static void shift_left(struct number *n, int by)
{
	int words = by / 32, bits = by % 32;

	for (int i = WORDS - 1; i >= 0; i--) {
		uint32_t high = i >= words ? n->word[i - words] : 0;
		uint32_t low = i > words ? n->word[i - words - 1] : 0;

		n->word[i] = bits ? high << bits | low >> (32 - bits) : high;
	}
}

static int compare(const struct number *a, const struct number *b)
{
	for (int i = WORDS - 1; i >= 0; i--)
		if (a->word[i] != b->word[i])
			return a->word[i] < b->word[i] ? -1 : 1;
	return 0;
}

static void subtract(struct number *a, const struct number *b)
{
	uint32_t borrow = 0;

	for (int i = 0; i < WORDS; i++) {
		uint64_t v = (uint64_t)a->word[i] - b->word[i] - borrow;

		a->word[i] = (uint32_t)v;
		borrow = (uint32_t)(v >> 32) & 1;
	}
}

/* The bits of the number at s for a format with so many bits of fraction and exponent. */
static uint64_t parse(const char *s, char **end, int fraction, int exponent_bits)
{
	static struct number over, under;
	const char *p = s, *after;
	int bias = (1 << (exponent_bits - 1)) - 1;
	int sign = 0, any = 0, digits = 0, scale = 0, point = 0, exponent, e;
	uint64_t sign_bit, infinity = (uint64_t)((1 << exponent_bits) - 1) << fraction, q = 0;

	while (*p == ' ' || (*p >= '\t' && *p <= '\r'))
		p++;
	if (*p == '+' || *p == '-')
		sign = *p++ == '-';
	sign_bit = (uint64_t)sign << (fraction + exponent_bits);

	memset(&over, 0, sizeof over);
	memset(&under, 0, sizeof under);
	for (;; p++) {
		if (*p == '.' && !point) {
			point = 1;
			continue;
		}
		if (*p < '0' || *p > '9')
			break;
		any = 1;
		if (digits < DIGITS) {
			multiply_add(&over, 10, *p - '0');
			digits += digits || *p != '0';
			scale -= point;
		} else {
			/* Too far down to matter, but for being more than a tie. */
			if (*p != '0')
				over.word[0] |= 1;
			scale += !point;
		}
	}
	after = any ? p : s;
	if (any && (*p == 'e' || *p == 'E')) {
		int negative = 0, value = 0;

		p++;
		if (*p == '+' || *p == '-')
			negative = *p++ == '-';
		if (*p >= '0' && *p <= '9') {
			for (; *p >= '0' && *p <= '9'; p++)
				if (value < 100000)
					value = value * 10 + *p - '0';
			scale += negative ? -value : value;
			after = p;
		}
	}
	if (end)
		*end = (char *)after;
	if (!digits || digits + scale < -400)
		return sign_bit;
	if (digits + scale > 400) {
		errno = ERANGE;
		return sign_bit | infinity;
	}

	under.word[0] = 1;
	for (e = scale; e > 0; e--)
		multiply_add(&over, 10, 0);
	for (e = scale; e < 0; e++)
		multiply_add(&under, 10, 0);

	/* Scale by a power of two until 1 <= over / under < 2. */
	exponent = length(&over) - length(&under);
	if (exponent >= 0)
		shift_left(&under, exponent);
	else
		shift_left(&over, -exponent);
	if (compare(&over, &under) < 0) {
		shift_left(&over, 1);
		exponent--;
	}
	if (exponent > bias) {
		errno = ERANGE;
		return sign_bit | infinity;
	}
	/* Below the smallest normal number there are fewer bits. */
	e = exponent < 1 - bias ? fraction - (1 - bias - exponent) : fraction;
	if (e < -1)
		return sign_bit;
	for (int i = 0; i <= e; i++) {
		q <<= 1;
		if (compare(&over, &under) >= 0) {
			subtract(&over, &under);
			q |= 1;
		}
		shift_left(&over, 1);
	}
	/* over / under is now twice what is left: 1 is a tie. */
	e = compare(&over, &under);
	if (e > 0 || (e == 0 && (q & 1)))
		q++;
	/* The leading one of q, and a carry out of the rounding, count in the exponent. */
	if (exponent >= 1 - bias)
		q += (uint64_t)(exponent + bias - 1) << fraction;
	if (q >= infinity)
		errno = ERANGE;
	return sign_bit | q;
}

double strtod(const char *restrict s, char **restrict end)
{
	union { uint64_t bits; double value; } u = { .bits = parse(s, end, 52, 11) };

	return u.value;
}

float strtof(const char *restrict s, char **restrict end)
{
	union { uint32_t bits; float value; } u = { .bits = (uint32_t)parse(s, end, 23, 8) };

	return u.value;
}

/* A value of this type has 128 bits here, and the machine does not even carry those. */
long double strtold(const char *restrict s, char **restrict end)
{
	(void)end;
	fprintf(stderr, "a long double constant cannot be read on this machine: %.40s\n", s);
	exit(1);
}
