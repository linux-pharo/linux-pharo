# Threads: programs written by others

What [tools/user/threads.c](../../tools/user/threads.c) checks in every boot,
with more and with programs that were not written for this machine. Both
scripts build everything twice, for this Linux and for the one that builds,
and compare.

| File | What it is |
|---|---|
| `libc-test.sh` | The tests of musl's libc-test for threads, semaphores, thread-local variables and processes. Prints a table of both sides |
| `libc-test.not-yet` | The tests that fail here, and why |
| `suite.c` | Runs the tests one after the other |
| `pigz.sh` | pigz, a gzip with threads: three threads compress a file, and the result has to have the bytes it has outside |
| `drive-pigz.c` | Calls pigz and prints checksums |
| `env.sh` | The settings |

```sh
./build.sh fetch && ./build.sh build
checks/threads/libc-test.sh
checks/threads/pigz.sh
```

One test is left out: `pthread_create-oom` takes all memory there is, and a
process here has no limit.
