// SPDX-License-Identifier: GPL-2.0-only
/*
 * Functions that call the kernel's lib/ code with inputs made from a few
 * integers, and answer one integer made from everything the kernel code
 * answered. The reference run (WebAssembly in node) and the translated Pharo
 * methods are called with the same integers and must give the same answer.
 *
 * This file is compiled like the kernel files and linked with them, but it
 * includes no kernel header: it declares what it calls itself.
 */

typedef unsigned char u8;
typedef unsigned short u16;
typedef unsigned int u32;
typedef int s32;
typedef unsigned long long u64;
typedef long long s64;
typedef unsigned long size_t;
typedef long ssize_t;

struct list_head {
	struct list_head *next, *prev;
};

/* lib/string.c */
size_t strlen(const char *);
size_t strnlen(const char *, size_t);
int strcmp(const char *, const char *);
int strncmp(const char *, const char *, size_t);
int strcasecmp(const char *, const char *);
int strncasecmp(const char *, const char *, size_t);
char *strchr(const char *, int);
char *strrchr(const char *, int);
char *strchrnul(const char *, int);
char *strnchr(const char *, size_t, int);
char *strstr(const char *, const char *);
char *strnstr(const char *, const char *, size_t);
size_t strspn(const char *, const char *);
size_t strcspn(const char *, const char *);
char *strpbrk(const char *, const char *);
char *strcpy(char *, const char *);
char *strcat(char *, const char *);
char *strncat(char *, const char *, size_t);
size_t strlcat(char *, const char *, size_t);
ssize_t sized_strscpy(char *, const char *, size_t);
char *stpcpy(char *, const char *);
void *memset(void *, int, size_t);
void *memcpy(void *, const void *, size_t);
void *memmove(void *, const void *, size_t);
int memcmp(const void *, const void *, size_t);
void *memchr(const void *, int, size_t);
void *memscan(void *, int, size_t);
void *memchr_inv(const void *, int, size_t);
/* lib/string_helpers.c */
char *skip_spaces(const char *);
char *strim(char *);
int match_string(const char * const *, size_t, const char *);
/* lib/sort.c, lib/list_sort.c, lib/bsearch.c */
void sort(void *, size_t, size_t, int (*)(const void *, const void *),
	  void (*)(void *, void *, int));
void list_sort(void *, struct list_head *,
	       int (*)(void *, const struct list_head *, const struct list_head *));
void *bsearch(const void *, const void *, size_t, size_t,
	      int (*)(const void *, const void *));
/* lib/kstrtox.c, lib/cmdline.c, lib/vsprintf.c */
int kstrtoull(const char *, unsigned int, unsigned long long *);
int kstrtoll(const char *, unsigned int, long long *);
int kstrtouint(const char *, unsigned int, unsigned int *);
int kstrtoint(const char *, unsigned int, int *);
int kstrtobool(const char *, _Bool *);
unsigned long long memparse(const char *, char **);
unsigned long long simple_strtoull(const char *, char **, unsigned int);
long simple_strtol(const char *, char **, unsigned int);
int get_option(char **, int *);
int snprintf(char *, size_t, const char *, ...);
int scnprintf(char *, size_t, const char *, ...);
int sscanf(const char *, const char *, ...);
/* lib/hexdump.c */
int hex_to_bin(unsigned char);
int hex2bin(u8 *, const char *, size_t);
char *bin2hex(char *, const void *, size_t);
/* lib/crc */
u32 crc32_le(u32, const void *, size_t);
u32 crc32_be(u32, const void *, size_t);
u32 crc32c(u32, const void *, size_t);
u16 crc16(u16, const void *, size_t);
/* lib/math */
u64 div64_u64_rem(u64, u64, u64 *);
u64 div64_u64(u64, u64);
s64 div64_s64(s64, s64);
s64 div_s64_rem(s64, s32, s32 *);
u32 __div64_32(u64 *, u32);
u32 iter_div_u64_rem(u64, u32, u64 *);
unsigned long gcd(unsigned long, unsigned long);
unsigned long int_sqrt(unsigned long);
u32 int_sqrt64(u64);
/* lib/bitmap.c, lib/find_bit.c, lib/hweight.c */
unsigned long _find_first_bit(const unsigned long *, unsigned long);
unsigned long _find_first_zero_bit(const unsigned long *, unsigned long);
unsigned long _find_next_bit(const unsigned long *, unsigned long, unsigned long);
unsigned long _find_last_bit(const unsigned long *, unsigned long);
unsigned int __bitmap_weight(const unsigned long *, unsigned int);
_Bool __bitmap_and(unsigned long *, const unsigned long *, const unsigned long *, unsigned int);
void __bitmap_shift_left(unsigned long *, const unsigned long *, unsigned int, unsigned int);
void __bitmap_shift_right(unsigned long *, const unsigned long *, unsigned int, unsigned int);
unsigned int __sw_hweight32(unsigned int);
unsigned long __sw_hweight64(u64);

/*
 * Data that the lib/ files expect from the rest of the kernel. Nothing here
 * reaches the code that uses it; the names only have to exist.
 */
void *__current_task;
char kmalloc_caches[64];
char pageflag_names[16], vmaflag_names[16], gfpflag_names[16];

static char text_a[200], text_b[200];
static u8 bytes_a[256], bytes_b[256];

static u32 next(u32 *state)
{
	*state = *state * 1664525u + 1013904223u;
	return *state >> 8;
}

static u32 mix(u32 hash, u32 value)
{
	return (hash ^ value) * 16777619u;
}

static u32 mix_bytes(u32 hash, const void *from, u32 count)
{
	const u8 *p = from;

	while (count--)
		hash = mix(hash, *p++);
	return hash;
}

/* a string of `length` characters out of the first `letters` of the alphabet */
static void make_text(char *to, u32 seed, u32 length, u32 letters)
{
	u32 i;

	for (i = 0; i < length; i++)
		to[i] = 'a' + next(&seed) % letters;
	to[length] = 0;
}

static void make_bytes(u8 *to, u32 seed, u32 count)
{
	while (count--)
		*to++ = (u8)next(&seed);
}

static u32 where(const char *found, const char *in)
{
	return found ? (u32)(found - in) : 0xffffu;
}

u32 check_lengths(u32 seed, u32 length)
{
	make_text(text_a, seed, length % 150, 26);
	return mix(mix(7, strlen(text_a)), strnlen(text_a, seed % 190));
}

u32 check_compare(u32 seed_a, u32 seed_b, u32 length)
{
	u32 hash = 11;

	make_text(text_a, seed_a, length % 24, 2);
	make_text(text_b, seed_b, (length >> 8) % 24, 2);
	if (seed_a & 1)
		text_a[0] -= 32;	/* upper case, for the comparisons that ignore case */
	hash = mix(hash, (u32)strcmp(text_a, text_b));
	hash = mix(hash, (u32)strncmp(text_a, text_b, length % 7));
	hash = mix(hash, (u32)strcasecmp(text_a, text_b));
	hash = mix(hash, (u32)strncasecmp(text_a, text_b, length % 5));
	hash = mix(hash, (u32)memcmp(text_a, text_b, length % 9));
	return hash;
}

u32 check_search(u32 seed, u32 length, u32 letter)
{
	u32 hash = 13;
	int c = 'a' + letter % 5;

	make_text(text_a, seed, length % 60, 4);
	make_text(text_b, seed >> 3, 1 + length % 3, 4);
	hash = mix(hash, where(strchr(text_a, c), text_a));
	hash = mix(hash, where(strrchr(text_a, c), text_a));
	hash = mix(hash, where(strchrnul(text_a, c), text_a));
	hash = mix(hash, where(strnchr(text_a, length % 40, c), text_a));
	hash = mix(hash, where(strstr(text_a, text_b), text_a));
	hash = mix(hash, where(strnstr(text_a, text_b, length % 30), text_a));
	hash = mix(hash, strspn(text_a, "ab"));
	hash = mix(hash, strcspn(text_a, "cd"));
	hash = mix(hash, where(strpbrk(text_a, "dc"), text_a));
	hash = mix(hash, where(memchr(text_a, c, length % 60), text_a));
	hash = mix(hash, where(memscan(text_a, c, length % 60), text_a));
	memset(bytes_a, c, 64);
	bytes_a[seed % 80] = 0;
	hash = mix(hash, where(memchr_inv(bytes_a, c, 64), (char *)bytes_a));
	return hash;
}

u32 check_copy(u32 seed, u32 length, u32 offset)
{
	u32 hash = 17;
	u32 n = length % 60;

	memset(text_b, 'x', sizeof(text_b));
	make_text(text_a, seed, n, 26);
	hash = mix(hash, where(stpcpy(text_b, text_a), text_b));
	strcat(text_b, "-");
	strncat(text_b, text_a, length % 11);
	hash = mix(hash, strlcat(text_b, text_a, 100 + offset % 60));
	hash = mix_bytes(hash, text_b, sizeof(text_b));
	hash = mix(hash, (u32)sized_strscpy(text_b, text_a, 1 + offset % 70));
	hash = mix_bytes(hash, text_b, 80);

	make_bytes(bytes_a, seed, 200);
	memcpy(bytes_b, bytes_a + offset % 50, n);
	memmove(bytes_a + offset % 40, bytes_a + length % 40, n);
	memmove(bytes_a + 100 + length % 20, bytes_a + 100 + offset % 20, n);
	memset(bytes_b + n, (int)seed, offset % 30);
	hash = mix_bytes(hash, bytes_a, 200);
	return mix_bytes(hash, bytes_b, 100);
}

/*
 * memcpy, memmove and memset by themselves: every distance of an overlapping
 * move from 16 down to 16 up, one byte included, lengths on both sides of
 * where a block operation takes over, a fill value wider than a byte, and
 * what the functions return.
 */
u32 check_blocks(u32 seed, u32 length, u32 distance)
{
	u32 hash = 23;
	u32 n = length % 5 ? length % 33 : length % 200;
	u8 *to = bytes_a + 20 + distance % 33 - 16;

	make_bytes(bytes_a, seed, 256);
	make_bytes(bytes_b, ~seed, 256);
	hash = mix(hash, (u8 *)memmove(to, bytes_a + 20, n) - bytes_a);
	hash = mix_bytes(hash, bytes_a, 256);
	hash = mix(hash, (u8 *)memcpy(bytes_b + seed % 50, bytes_a + distance % 50, n) - bytes_b);
	hash = mix_bytes(hash, bytes_b, 256);
	hash = mix(hash, (u8 *)memset(bytes_a + seed % 50, (int)seed, n) - bytes_a);
	return mix_bytes(hash, bytes_a, 256);
}

u32 check_trim(u32 seed, u32 length)
{
	static const char * const words[] = { "ab", "abc", "ba", "c", "" };
	u32 hash = 19;
	u32 n = length % 30;

	make_text(text_a + 3, seed, n, 3);
	text_a[0] = text_a[1] = ' ';
	text_a[2] = '\t';
	if (n > 2)
		text_a[3 + n - 1] = text_a[3 + n - 2] = ' ';
	hash = mix(hash, where(skip_spaces(text_a), text_a));
	hash = mix(hash, where(strim(text_a), text_a));
	hash = mix_bytes(hash, text_a, 40);
	make_text(text_b, seed, 1 + length % 3, 3);
	return mix(hash, (u32)match_string(words, 5, text_b));
}

static int compare_u32(const void *a, const void *b)
{
	u32 x = *(const u32 *)a, y = *(const u32 *)b;

	return x < y ? -1 : x > y;
}

struct pair {
	u16 key;
	u8 tag[5];
};

static int compare_pair(const void *a, const void *b)
{
	return (int)((const struct pair *)a)->key - (int)((const struct pair *)b)->key;
}

u32 check_sort(u32 seed, u32 count)
{
	static u32 numbers[70];
	static struct pair pairs[40];
	u32 n = count % 70, m = (count >> 8) % 40;
	u32 i, hash = 23;

	for (i = 0; i < n; i++)
		numbers[i] = next(&seed) % 1000;
	sort(numbers, n, sizeof(numbers[0]), compare_u32, 0);
	for (i = 0; i < n; i++)
		hash = mix(hash, numbers[i]);
	for (i = 0; i < m; i++) {
		pairs[i].key = (u16)(next(&seed) % 50);
		make_bytes(pairs[i].tag, seed + i, sizeof(pairs[i].tag));
	}
	sort(pairs, m, sizeof(pairs[0]), compare_pair, 0);
	for (i = 0; i < m; i++)
		hash = mix(hash, pairs[i].key);
	return hash;
}

struct item {
	struct list_head node;
	u32 key;
	u32 serial;
};

static int compare_item(void *counter, const struct list_head *a, const struct list_head *b)
{
	const struct item *x = (const struct item *)a, *y = (const struct item *)b;

	++*(u32 *)counter;
	return x->key > y->key;
}

u32 check_list_sort(u32 seed, u32 count)
{
	static struct item items[50];
	struct list_head head, *p;
	u32 n = count % 50, i, comparisons = 0, hash = 29;

	head.next = head.prev = &head;
	for (i = 0; i < n; i++) {
		items[i].key = next(&seed) % 12;	/* equal keys: the sort must be stable */
		items[i].serial = i;
		items[i].node.prev = head.prev;
		items[i].node.next = &head;
		head.prev->next = &items[i].node;
		head.prev = &items[i].node;
	}
	list_sort(&comparisons, &head, compare_item);
	for (p = head.next; p != &head; p = p->next)
		hash = mix(mix(hash, ((struct item *)p)->key), ((struct item *)p)->serial);
	return mix(hash, comparisons);
}

u32 check_bsearch(u32 seed, u32 key)
{
	static u32 numbers[64];
	u32 n = 1 + seed % 64, i, wanted = key % 200;
	u32 *found;

	for (i = 0; i < n; i++)
		numbers[i] = i * 3 + (seed >> 8) % 3;
	found = bsearch(&wanted, numbers, n, sizeof(numbers[0]), compare_u32);
	return found ? (u32)(found - numbers) : 0xffffu;
}

u32 check_numbers(u32 seed, u32 length, u32 base)
{
	static const u8 bases[] = { 0, 8, 10, 16, 2, 36 };
	unsigned int radix = bases[base % 6];
	unsigned long long wide = 0;
	long long signed_wide = 0;
	unsigned int narrow = 0;
	int signed_narrow = 0;
	_Bool flag = 0;
	char *end;
	u32 n = 1 + length % 22, i, state = seed, hash = 31;

	for (i = 0; i < n; i++) {
		u32 digit = next(&state) % (radix ? radix : 10);

		text_a[i] = digit < 10 ? '0' + digit : 'a' + digit - 10;
	}
	text_a[n] = 0;
	if (seed & 1)
		text_a[0] = '-';
	if ((seed & 6) == 2 && n > 2) {
		text_a[0] = '0';
		text_a[1] = 'x';
	}
	if ((seed & 24) == 8)
		text_a[n - 1] = '\n';
	hash = mix(hash, (u32)kstrtoull(text_a, radix, &wide));
	hash = mix(mix(hash, (u32)wide), (u32)(wide >> 32));
	hash = mix(hash, (u32)kstrtoll(text_a, radix, &signed_wide));
	hash = mix(mix(hash, (u32)signed_wide), (u32)((u64)signed_wide >> 32));
	hash = mix(hash, (u32)kstrtouint(text_a, radix, &narrow));
	hash = mix(hash, narrow);
	hash = mix(hash, (u32)kstrtoint(text_a, radix, &signed_narrow));
	hash = mix(hash, (u32)signed_narrow);
	wide = simple_strtoull(text_a, &end, radix);
	hash = mix(mix(hash, (u32)wide), where(end, text_a));
	hash = mix(hash, (u32)simple_strtol(text_a, &end, radix));
	text_b[0] = "yn1ft0oO"[seed % 8];
	text_b[1] = "nf"[length & 1];
	text_b[2] = 0;
	hash = mix(hash, (u32)kstrtobool(text_b, &flag));
	return mix(hash, flag);
}

u32 check_options(u32 seed, u32 length)
{
	static const char suffixes[] = "kMG ,-";
	char *cursor = text_a, *end;
	int value = 0;
	unsigned long long size;
	u32 n = 1 + length % 6, i, state = seed, hash = 37;

	for (i = 0; i < n; i++)
		text_a[i] = '0' + next(&state) % 10;
	text_a[n] = suffixes[seed % 6];
	text_a[n + 1] = '7';
	text_a[n + 2] = 0;
	size = memparse(text_a, &end);
	hash = mix(mix(mix(hash, (u32)size), (u32)(size >> 32)), where(end, text_a));
	hash = mix(hash, (u32)get_option(&cursor, &value));
	return mix(mix(hash, (u32)value), where(cursor, text_a));
}

u32 check_hex(u32 seed, u32 length)
{
	u32 n = length % 40, hash = 41;
	int back;

	make_bytes(bytes_a, seed, n);
	hash = mix(hash, where(bin2hex(text_a, bytes_a, n), text_a));
	text_a[2 * n] = 0;
	hash = mix_bytes(hash, text_a, 2 * n);
	if (seed % 5 == 0 && n)
		text_a[seed % (2 * n)] = 'g';	/* not a hex digit */
	back = hex2bin(bytes_b, text_a, n);
	hash = mix(hash, (u32)back);
	if (!back)
		hash = mix_bytes(hash, bytes_b, n);
	return mix(hash, (u32)hex_to_bin((u8)seed));
}

u32 check_crc(u32 seed, u32 length)
{
	u32 n = length % 200, hash = 43;

	make_bytes(bytes_a, seed, n);
	hash = mix(hash, crc32_le(seed, bytes_a, n));
	hash = mix(hash, crc32_be(~seed, bytes_a, n));
	hash = mix(hash, crc32c(seed, bytes_a + 1, n ? n - 1 : 0));
	return mix(hash, crc16((u16)seed, bytes_a, n));
}

u64 check_division(u64 a, u64 b)
{
	u64 remainder = 0, copy = a;
	s32 signed_remainder = 0;
	u64 result;

	result = div64_u64_rem(a, b | 1, &remainder) ^ remainder;
	result += div64_u64(b, (a >> 7) | 1);
	result ^= (u64)div64_s64((s64)a, (s64)(b | 1));
	result += (u64)div_s64_rem((s64)b, (s32)(a | 1), &signed_remainder);
	result ^= (u32)signed_remainder;
	result += __div64_32(&copy, (u32)b | 1);
	result ^= copy;
	/* this one divides by subtracting in a loop: keep the quotient below 4096 */
	result += iter_div_u64_rem(a & 0xffffffu, ((u32)b & 0xffffu) | 0x1000u, &remainder);
	return result ^ remainder;
}

u32 check_roots(u32 a, u32 b)
{
	return mix(mix(mix(47, gcd(a, b)), int_sqrt(a)), int_sqrt64(((u64)a << 32) | b));
}

u32 check_bitmaps(u32 seed, u32 size, u32 start)
{
	unsigned long map_a[4], map_b[4], map_c[4];
	u32 bits = 1 + size % 128, from = start % 128, i, hash = 53;

	for (i = 0; i < 4; i++) {
		map_a[i] = next(&seed) & next(&seed) & next(&seed) << 8;
		map_b[i] = next(&seed) | next(&seed) << 16;
	}
	hash = mix(hash, _find_first_bit(map_a, bits));
	hash = mix(hash, _find_first_zero_bit(map_b, bits));
	hash = mix(hash, _find_next_bit(map_a, bits, from < bits ? from : 0));
	hash = mix(hash, _find_last_bit(map_a, bits));
	hash = mix(hash, __bitmap_weight(map_b, bits));
	hash = mix(hash, __bitmap_and(map_c, map_a, map_b, bits));
	__bitmap_shift_left(map_c, map_b, from % bits, bits);
	hash = mix(hash, __bitmap_weight(map_c, bits));
	__bitmap_shift_right(map_c, map_b, from % bits, bits);
	hash = mix(hash, __bitmap_weight(map_c, bits));
	hash = mix(hash, __sw_hweight32(seed));
	return mix(hash, __sw_hweight64(((u64)seed << 32) | start));
}

u32 check_print(u32 a, u64 b, u32 choice)
{
	int written = 0;

	make_text(text_b, a, a % 9, 26);
	memset(text_a, '#', 120);
	switch (choice % 8) {
	case 0:
		written = snprintf(text_a, 100, "%d|%u|%x|%X", (int)a, a, a, a);
		break;
	case 1:
		written = snprintf(text_a, 100, "[%08x] [%-6d] [%6d] [%+d]", a, (int)a % 1000, (int)a % 1000, (int)a);
		break;
	case 2:
		written = snprintf(text_a, 100, "%lld %llu %llx", (s64)b, b, b);
		break;
	case 3:
		written = snprintf(text_a, 100, "%s:%c:%5s:%-5s:%.2s", text_b, 'a' + a % 26, text_b, text_b, text_b);
		break;
	case 4:
		written = snprintf(text_a, 100, "%#o %#x %o %hhu %hd", a, a, a, a, (int)a);
		break;
	case 5:
		written = snprintf(text_a, 10 + a % 20, "%u and %llu and %s", a, b, text_b);
		break;
	case 6:
		written = scnprintf(text_a, 5 + a % 30, "%*d|%-*u|%0*x", (int)(a % 9), (int)a, (int)(a % 7), a, (int)(a % 10), a);
		break;
	case 7:
		written = snprintf(text_a, 100, "%lu%% %ld %zu %5.3d", (unsigned long)a, (long)a, (size_t)a, (int)(a % 100));
		break;
	}
	return mix(mix_bytes(59, text_a, 120), (u32)written);
}

u32 check_scan(u32 a, u32 b)
{
	int first = 0, count;
	unsigned int second = 0;
	char word[16];

	memset(word, 0, sizeof(word));
	make_text(text_b, a, 1 + a % 7, 26);
	snprintf(text_a, 100, "%d %x %s", (int)a, b, text_b);
	count = sscanf(text_a, "%d %x %15s", &first, &second, word);
	return mix(mix(mix(mix_bytes(61, word, 16), (u32)first), second), (u32)count);
}
