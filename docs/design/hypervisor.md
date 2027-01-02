# One interface to many machines

One Pharo image runs many small Linux machines of one kernel.
`LinuxPharo-Hypervisor` is the one place that starts, stops and lists them,
and what talks to a person or a tool is a thin layer on it. The first layer,
`LinuxPharo-Docker`, answers the part of the Docker Engine API that `docker run`
and its companions ask for. Why it is built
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
docker run --rm busybox uname -a
docker run -d --name one busybox sh -c 'echo hello; sleep 600'
docker ps
docker logs one
docker rm -f one
```

`busybox` is the one image that `serve.sh` knows: the file system that
`many.sh` builds, with a shell. `LINUX_PHARO_NETWORK=1 tools/machines/serve.sh`
builds a kernel with the network instead, and every machine is then behind a
gateway of mininet-pharo: `docker run -p 127.0.0.1:8080:80` publishes a port,
and the machines reach the Internet.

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
| `environment:`, `hostname:`, `nameServer:` | Variables of the command, as `NAME=VALUE`; `HOSTNAME`; `/etc/resolv.conf` |
| `network:`, `address:`, `gateway:` | A switch, and the address in it |
| `start` | Boot a new machine and return |
| `wait`, `waitTimeoutSeconds:` | Until it has ended; the exit code |
| `type:` | Type on the console |
| `console` | All that was written: `contents`, `position`, `contentsFrom:`, `waitFor:after:timeoutSeconds:` |
| `output` | The same without what came before the command of each boot |
| `exits`, `waitForExits:` | How often the machine has ended; wait for the next end, also before a start |
| `stop`, `stopTimeoutSeconds:` | Ask to stop, and cut the power when that takes too long |
| `signal:` | Send the command a signal that it handles |
| `kill` | Cut the power |
| `state`, `exitCode`, `failure`, `createdAt`, `startedAt`, `finishedAt`, `name`, `number` | |

What the `docker` command does is then a few messages:

| `docker` | Messages |
|---|---|
| `create` | `create:`, then `initrd:`, `command:`, `environment:`, `hostname:` |
| `start` | `start` |
| `run` | those, then `exits` and `console` as the output comes |
| `wait` | `waitForExits:` |
| `logs` | `console outputFrom:` |
| `ps`, `inspect` | `guests`, and of each `state`, `exitCode`, the times |
| `stop`, `kill`, `rm`, `rm -f` | `stopTimeoutSeconds:`; `kill` or `signal:`; `remove`; `kill` and `remove` |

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
command line). `kernelOptions: 'loglevel=7'` shows the boot.

The kernel still writes two lines before it has read its command line
(`arch/pharo` registers its console first). With a command, the script writes a
line of its own just before the command, and `output`, which `docker logs`
shows, leaves out what came up to it.

## A command

The initramfs is the one you give. With a command, the hypervisor puts a
second cpio archive behind it, which the kernel unpacks on top: a script that
becomes the first program (`rdinit=`). It sets the variables, runs the command
with nothing to read and ends with its status, which ends the machine. The
script needs `/bin/sh` in your initramfs, and mounts `/proc` when there is a
`mount`. `docker logs` is free of the echo of what is typed only with an
`stty` in the initramfs.

`stop` types a line on the console. For a command, a process that the script
leaves reads it and does what Docker does to the first program of a container:
it sends the command SIGTERM when `/proc/PID/status` says that the command has
a handler for it, and nothing otherwise. The power is cut when the time has
passed (exit code 137). A shell that has `trap` for it ends as its handler
says. `signal:`, and `docker kill -s`, do the same for other signals. Without
a command the line is `exit`, which ends a shell that is the first program; a
shell that is busy does not read it. `stopRequest:` sets another line.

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
| `GET`, `HEAD /_ping`, `GET /version`, `/info` | every command, `version` |
| `GET /containers/json` | `ps`, `ps -a`, `ps -f name=` |
| `GET /containers/{id}/json` | `inspect`, and `logs`, `port` |
| `POST /containers/create` | `create`, `run`, with `--name`, `--rm`, `-e`, `-p`, `--hostname`, `--stop-timeout` |
| `POST /containers/{id}/start`, `stop`, `kill`, `wait` | `start`, `stop`, `kill`, `wait` |
| `POST /containers/{id}/attach` | `run` and `start -a` in the foreground |
| `GET /containers/{id}/logs` | `logs`, `logs -f`, `--tail` |
| `DELETE /containers/{id}` | `rm`, `rm -f`, `--rm` |

An image is a name that the server was given, for an initramfs and a default
command (`addImage:initrd:command:`).

How it differs from Docker:

- A guest has one console. What a program writes to its standard error comes
  out on the standard output of the `docker` command.
- The command is not process 1 of the machine: the script is. Only signals
  behave as if it were.
- `-p` listens on 127.0.0.1 unless the request names an address, and publishes
  TCP only.
- Volumes, the working directory, resource limits, `-i`, `-t`, `exec`, `pull`
  and images from a registry are not there; what the server does not read of a
  request is ignored.

`checks/docker/compare.sh` runs the same commands against the Docker daemon of
the computer and against the server, and compares their output and exit
status. The workflow `docker` runs it on x86_64 and arm64.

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

- What the server differs in, above; filters of `ps` other than `name`.
- Images from a registry, and the platform `linux/pharo`
  ([plan](plan.md#many-small-machines-driven-by-docker)).
- A limit on a guest's memory or processor time: all guests of a kernel have
  the same memory.
- The Vagrant provider.
