/* A qsort that keeps the order of equal elements, linked into the compiler on
   both sides. GCC 8 sorts with the C library's qsort and its output can depend
   on the order in which that leaves equal elements (GCC 9 brought its own sort
   for this reason). glibc's qsort keeps the order, musl's does not. */
#include <stdlib.h>
#include <string.h>

static void merge(char *base, size_t count, size_t size, int (*compare)(const void *, const void *), char *room)
{
	size_t half = count / 2;
	char *left = base, *right = base + half * size;
	char *left_end = right, *right_end = base + count * size, *to = room;

	if (count < 2)
		return;
	merge(left, half, size, compare, room);
	merge(right, count - half, size, compare, room);
	while (left < left_end && right < right_end) {
		char **from = compare(left, right) <= 0 ? &left : &right;

		memcpy(to, *from, size);
		to += size;
		*from += size;
	}
	memcpy(to, left, left_end - left);
	to += left_end - left;
	memcpy(base, room, to - room);
}

void qsort(void *base, size_t count, size_t size, int (*compare)(const void *, const void *))
{
	char *room;

	if (count < 2 || !size)
		return;
	room = malloc(count * size);
	if (!room)
		abort();
	merge(base, count, size, compare, room);
	free(room);
}
