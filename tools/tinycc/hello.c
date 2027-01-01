/* A program for an ordinary i386 Linux, without a C library: what TinyCC
 * compiles first on the Pharo machine. It prints the primes below 50 and a
 * line, and ends with the number of primes. */
static int system_call(int number, int a, const void *b, int c)
{
	int result;

	__asm__ volatile("int $0x80" : "=a"(result) : "a"(number), "b"(a), "c"(b), "d"(c) : "memory");
	return result;
}

static int put_number(char *to, unsigned int n)
{
	int length = 1;

	if (n >= 10)
		length += put_number(to, n / 10);
	to[length - 1] = '0' + n % 10;
	return length;
}

void _start(void)
{
	static const char text[] = "compiled by TinyCC inside a Pharo image\n";
	static const double half = 4195835.5;
	char line[128];
	int count = 0, used = 0;

	for (int n = 2; n < 50; n++) {
		int divisor = 2;

		while (divisor * divisor <= n && n % divisor)
			divisor++;
		if (divisor * divisor > n) {
			used += put_number(line + used, n);
			line[used++] = ' ';
			count++;
		}
	}
	line[used++] = '\n';
	system_call(4, 1, line, used);
	system_call(4, 1, text, sizeof(text) - 1);
	system_call(1, half > 4195835.0 ? count : 255, 0, 0);
}
