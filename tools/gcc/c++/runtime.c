/* What a C++ program needs beside the C library, when it uses neither
   exceptions nor the names of types at run time: memory, a stop for what
   cannot happen, and variables of a function that are made on the first call.
   There is one thread. The names are those of the Itanium C++ ABI for a
   32-bit size_t (the letter m in _Znwm is for unsigned long). */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void *get(size_t size)
{
	void *memory = malloc(size ? size : 1);

	if (!memory) {
		fputs("out of memory\n", stderr);
		abort();
	}
	return memory;
}

void *_Znwm(size_t size) { return get(size); }
void *_Znam(size_t size) { return get(size); }
void *_ZnwmRKSt9nothrow_t(size_t size, const void *tag) { (void)tag; return malloc(size ? size : 1); }
void *_ZnamRKSt9nothrow_t(size_t size, const void *tag) { (void)tag; return malloc(size ? size : 1); }
void _ZdlPv(void *memory) { free(memory); }
void _ZdaPv(void *memory) { free(memory); }
void _ZdlPvm(void *memory, size_t size) { (void)size; free(memory); }
void _ZdaPvm(void *memory, size_t size) { (void)size; free(memory); }
const char _ZSt7nothrow[1];

/* The same for what has to be aligned more than malloc aligns. */
void *_ZnwmSt11align_val_t(size_t size, size_t alignment)
{
	void *memory = aligned_alloc(alignment, (size + alignment - 1) / alignment * alignment);

	if (!memory) {
		fputs("out of memory\n", stderr);
		abort();
	}
	return memory;
}
void _ZdlPvSt11align_val_t(void *memory, size_t alignment) { (void)alignment; free(memory); }
void _ZdlPvmSt11align_val_t(void *memory, size_t size, size_t alignment) { (void)size; (void)alignment; free(memory); }

void __cxa_pure_virtual(void) { abort(); }
void __cxa_deleted_virtual(void) { abort(); }
int __cxa_guard_acquire(char *guard) { return !*guard; }
void __cxa_guard_release(char *guard) { *guard = 1; }
void *__dso_handle;

/* std::__libcpp_verbose_abort(char const *, ...) */
_Noreturn void _ZNSt3__122__libcpp_verbose_abortEPKcz(const char *format, ...)
{
	fputs(format, stderr);
	abort();
}
