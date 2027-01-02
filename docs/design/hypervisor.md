# One interface to many machines

One Pharo image runs many small Linux machines of one kernel.
`LinuxPharo-Hypervisor` is the one place that starts, stops and lists them,
and what talks to a person or a tool is a thin layer on it. The first layer,
`LinuxPharo-Docker`, answers part of the Docker Engine API. Why it is built
this way is in
[decision 0027](../decisions/0027-one-interface-to-many-machines.md).

## Try it

```sh
./build.sh fetch
./build.sh build
tools/machines/many.sh 10      # ten machines, each checked
tools/machines/serve.sh        # or: answer the docker command
```

With `serve.sh` running, in another shell:

```sh
export DOCKER_HOST=tcp://127.0.0.1:2375
docker run -d --name one busybox sh -c 'echo hello; sleep 600'
docker ps
```

`busybox` is the one image that `serve.sh` knows: the file system that
`many.sh` builds, with a shell.

## In Pharo

```smalltalk
hypervisor := LPHypervisor on: kernelClass.    "a translated kernel"
guest := hypervisor create: 'web'.
guest initrd: bytes; command: #( 'uname' '-a' ).
guest start.
guest wait.                                    "0"
guest console contents.                        "what it wrote"
guest remove.
```

| `LPHypervisor` | |
|---|---|
| `create: name` | A new guest, not started. The name is its own |
| `guests`, `guestNamed:` | All of them, in the order they were made; one by name |
| `remove: guest` | Take it out. Not while it runs |
| `announcer` | Announces `LPGuestChanged` (a guest and #created, #running, #exited or #removed) |

| `LPGuest` | |
|---|---|
| `initrd:`, `command:` | A cpio archive, not compressed, and what to run in it. Without a command the kernel runs its `/init` |
| `network:`, `address:`, `gateway:` | A switch, and the address in it |
| `start` | Boot a new machine and return |
| `wait`, `waitTimeoutSeconds:` | Until it has ended; the exit code |
| `type:` | Type on the console |
| `console` | All that was written: `contents`, `position`, `contentsFrom:`, `waitFor:after:timeoutSeconds:` |
| `stop`, `stopTimeoutSeconds:` | Ask to stop, and cut the power when that takes too long |
| `kill` | Cut the power |
| `state`, `exitCode`, `failure`, `createdAt`, `startedAt`, `finishedAt`, `name`, `number` | |

What the `docker` command does is then one or two messages:

| `docker` | Messages |
|---|---|
| `create` | `create:`, then `initrd:` and `command:` |
| `start` | `start` |
| `wait` | `wait` |
| `logs` | `console contents` |
| `ps` | `guests`, and of each `isRunning`, `state`, `name` |
| `stop`, `rm`, `rm -f` | `stop`; `remove`; `kill` and `remove` |

## States and exit codes

A guest is `#created`, then `#running`, then `#exited`; an exited one can be
started again, with a new machine and the same console, which goes on.
`exitCode` is what the first program ended with, or 128 plus the number of
the signal that ended it; what the kernel halted with (0 for `poweroff`, 1
for `reboot`); 137 when the power was cut; 255 when the machine stopped with
an error, which `failure` answers.

The kernel says how its first program ended in the only way it has, a panic
("Attempted to kill init! exitcode=0x00000700"), which the image reads. That
is why the console is quiet about the kernel by default (`loglevel=0` on the
command line): what is read from it is what the programs wrote, after two
lines that the kernel writes before it has read its command line.
`kernelOptions: 'loglevel=7'` shows the boot.

## A command

The initramfs is the one you give. With a command, the hypervisor puts a
second cpio archive behind it, which the kernel unpacks on top: a script that
becomes the first program (`rdinit=`). It runs the command with nothing to
read and ends with its status, which ends the machine. The
script needs `/bin/sh` in your initramfs, and mounts `/proc` when there is a
`mount`.

`stop` types a line on the console. For a command, the script reads that
line and sends SIGTERM to every process but itself. Without a command the line is `exit`,
which ends a shell that is the first program; a shell that is busy does not
read it, and the power is cut when the time has passed. The line shows in the
console, as all that is typed does. `stopRequest:` sets another line.

## Sharing the processor

The VM runs Smalltalk on one processor. Each guest has its tasks at
`guestPriority`, by default below the user interface, so a guest that loops
does not stop the image or whoever talks to the guests. Among themselves the
guests take turns because a process above them wakes every 10 ms while one of
them runs: a process that is preempted goes to the back of its priority's
queue. Whoever uses the image at or below `guestPriority` waits for the
guests to idle.

## What the guests share

The class of the kernel, and one program loader, so that a program that many
of them run is translated once (`LPKernelMachine>>loader:`). Each has a
linear memory of its own, by default 64 MiB, and its own console.

## The Docker server

`LPDockerServer` answers, on 127.0.0.1 only, without a password, and not to a
request with an `Origin` header (a web page):

| Request | `docker` |
|---|---|
| `GET /_ping`, `HEAD /_ping` | every command |
| `GET /containers/json` | `ps`, `ps -a` |
| `POST /containers/create` | `create`, `run` |
| `POST /containers/{id}/start` | `start`, `run` |
| `POST /containers/{id}/wait` | `run` asks it on the way |

An image is a name that the server was given, for an initramfs and a default
command (`addImage:initrd:command:`). Of a request to create, `Image`,
`Entrypoint` and `Cmd` are obeyed; environment variables are ignored, which
the answer says in `Warnings`, and nothing else is looked at.

## What was measured

Run on 2027-01-02 on an x86_64 box with 4 cores (Kaggle), with the versions
of `versions.lock` and machines of 64 MiB, `many.sh` once with one machine and
twice with ten. Not run on arm64.

| | 1 machine | 10 machines |
|---|---|---|
| From the first start to the last prompt, translating busybox on the way | 3.8 s | 6.9 and 5.7 s |
| Resident memory of Pharo before the first machine, and with all | 297, 316 MiB | 294 to 899, and 298 to 903 MiB |
| CPU time of the VM in 10 s with nothing typed | 0.22 s | 0.23 s |

From one machine to ten, each further one adds about 65 MiB, which is its
linear memory. With one of the machines in a loop without end, the six others
that were left answered one command each, one after the other, in 0.8 and
0.9 s.

Every check of `many.sh` passed, also that three stopped machines leave the
others answering. The `docker` command (29.10.2, its static client) against
`serve.sh`: `run -d`, `ps` and `ps -a` showed ten containers, one of them
"Exited (3)".

## Not there yet

- `docker logs`, `stop`, `rm`, `attach`, `exec`, `pull`, filters and
  environment variables in the server.
- Images from a registry, and the platform `linux/pharo`
  ([plan](plan.md#many-small-machines-driven-by-docker)).
- A limit on a guest's memory or processor time: all guests of a kernel have
  the same memory.
- The Vagrant provider.
- A console without the kernel's first two lines: `arch/pharo` registers its
  console before it reads the command line.
