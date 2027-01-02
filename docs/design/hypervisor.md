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
docker exec one ps
docker exec -it one sh         # a second shell in the same Linux
docker run --rm -it busybox sh # a new Linux, to type in
docker rm -f one
```

`busybox` is the one image that `serve.sh` knows: the file system that
`many.sh` builds, with a shell. `LINUX_PHARO_NETWORK=1 tools/machines/serve.sh`
builds a kernel with the network instead, and every machine is then behind a
gateway of mininet-pharo: `docker run -p 127.0.0.1:8080:80` publishes a port,
and the machines reach the Internet. `LINUX_PHARO_VOLUMES=$HOME/project`
allows `docker run -v $HOME/project:/src`, and on x86_64 `LINUX_PHARO_KVM=1`
allows `docker run --device /dev/kvm`.

## In Pharo

```smalltalk
hypervisor := LPHypervisor on: kernelClass.    "a translated kernel"
hypervisor agent: agentBytes.                  "tools/machines/agent.c, built"
guest := hypervisor create: 'web'.
guest initrd: bytes; command: #( 'uname' '-a' ).
guest start.
guest wait.                                    "0"
guest output.                                  "what it wrote"
guest remove.
```

| `LPHypervisor` | |
|---|---|
| `create: name` | A new guest, not started. The name is its own |
| `guests`, `guestNamed:` | All of them, in the order they were made; one by name |
| `remove: guest` | Take it out. Not while it runs |
| `agent:` | The first program of guests with a command |
| `announcer` | Announces `LPGuestChanged` (a guest and #created, #running, #exited or #removed) |

| `LPGuest` | |
|---|---|
| `initrd:`, `command:` | A cpio archive, not compressed, and what to run in it. Without a command the kernel runs its `/init` |
| `environment:`, `hostname:`, `nameServer:` | Variables of every program, as `NAME=VALUE`; the name of the machine, also in `HOSTNAME`; `/etc/resolv.conf` |
| `process`, `newProcess:` | The command as an `LPGuestProcess`; another program to run next to it |
| `network:`, `address:`, `gateway:` | A switch, and the address in it |
| `addVolume:` | A directory or a file of the host (`LPGuestVolume`), or a Unix socket that the image answers (`LPGuestSocket`) |
| `memoryLimit:`, `kvm:` | How much memory its programs may have together; a `/dev/kvm` |
| `start`, `waitStarted` | Boot a new machine and return; wait until the command runs, or for why it does not |
| `wait`, `waitTimeoutSeconds:` | Until it has ended; the exit code |
| `type:` | Type on the console, or to the command |
| `console` | All that was written: `contents`, `position`, `contentsFrom:`, `waitFor:after:timeoutSeconds:` |
| `output` | What the command wrote, without the kernel's messages |
| `exits`, `waitForExits:` | How often the machine has ended; wait for the next end, also before a start |
| `stop`, `stopTimeoutSeconds:` | Ask to stop, and cut the power when that takes too long |
| `signal:` | Send the command a signal that it handles |
| `kill` | Cut the power |
| `state`, `exitCode`, `failure`, `createdAt`, `startedAt`, `finishedAt`, `name`, `number` | |

| `LPGuestProcess` | |
|---|---|
| `terminal:`, `takesInput:`, `directory:`, `user:`, `environment:` | How it runs; before the start |
| `start`, `wait`, `waitTimeoutSeconds:`, `exitCode`, `failure` | As for a guest; `failure` says why it could not be started |
| `type:`, `closeInput` | Its input, and the end of it |
| `rows:columns:` | The size of its terminal, also while it runs |
| `signal:` | Send it a signal |
| `console` | What it wrote: `contents`, and `piecesFrom:` with its output and its error apart |

What the `docker` command does is then a few messages:

| `docker` | Messages |
|---|---|
| `create` | `create:`, then `initrd:`, `command:`, `environment:`, `hostname:`, and of the `process` `terminal:`, `takesInput:`, `directory:` |
| `start` | `start` |
| `run` | those, then `exits` and `console` as the output comes |
| `wait` | `waitForExits:` |
| `exec` | `newProcess:`, then as for the command |
| what is typed, the size of the window | `type:`, `closeInput`, `rows:columns:` |
| `logs` | `console piecesFrom:` |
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
(`arch/pharo` registers its console first). With a command, `output`, which
`docker logs` shows, leaves out what the kernel wrote, unless the command
never started.

## A command, and other programs next to it

The initramfs is the one you give. With a command, the hypervisor puts a
second cpio archive behind it, which the kernel unpacks on top: a few devices
and the **agent** (`tools/machines/agent.c`, 60 KB of bitcode), which becomes
the first program (`rdinit=`). The image asks it to run the command, and
later other programs. Each gets a pseudo terminal or pipes of its own, and
the agent carries what they read and write over the one console of the
machine. Both ends send frames: a byte that is in no message of the kernel,
what it is, which program, how long. The head of `agent.c` lists them;
`LPAgentLink` is the end in the image. Why it is built this way is in
[decision 0030](../decisions/0030-an-agent-runs-the-programs-of-a-guest.md).

```smalltalk
guest command: #( 'sleep' '600' ); start.
shell := guest newProcess: #( 'sh' ).
shell terminal: true; takesInput: true; rows: 24 columns: 80; start.
shell type: 'echo hello' , String lf.
shell console contents.                        "what it wrote"
shell type: 'exit 3' , String lf.
shell wait.                                    "3"
```

The command is process 1 of a PID namespace, and the others run in the same
one, as in a container. So the kernel does what Docker's users know:

- process 1 gets only the signals that it has a handler for, from `stop`,
  `signal:` and Ctrl-C alike. `stop` asks with SIGTERM and cuts the power when
  the time has passed (exit code 137);
- when it ends, every other program ends, and with the agent the machine,
  whose exit code is the command's;
- `ps` shows the command and what was started next to it, and nothing else.

Input goes to a program only as far as it reads: the agent holds 16 KiB for
each, and the rest waits in the image. Output is never held back.

The agent also does a few things itself, as a *task* in a process of its own
(`tools/machines/tasks.c`): mount a volume, pack and unpack the archives of
`docker cp`, and say what a file is and what the machine uses. And it sets the
clock, which the kernel would begin in 1970.

Without a command the kernel runs the `/init` of the initramfs, there is no
agent, and `stop` types `exit` on the console, which ends a shell that is the
first program; a shell that is busy does not read it. `stopRequest:` sets
another line.

## Files of the host

`docker run -v` and `--mount type=bind` give a container a directory or a
file of this computer. The kernel of the guest speaks 9P with an
`LPFileServer` in the image, which makes the system calls in a thread of the
host; what either side writes, the other sees at its next look. Only what is
in a directory that the server was told of can be given
(`LINUX_PHARO_VOLUMES`, `volumeRoots:`). Why, and why this way, is in
[decision 0031](../decisions/0031-directories-of-the-host-over-9p.md).

`docker cp` works while the container runs.

## Docker in a machine

`-v /var/run/docker.sock:/var/run/docker.sock` gives a container the socket of
Docker, and it is this server that answers there. The agent listens at the
path and carries each connection to the image in frames (`LPGuestSocket`,
`LPGuestStream`). The real `docker` command cannot run in a machine, because it
is written in Go; `tools/machines/docker.c` is a small one in C, which the
image `busybox` has in `/bin`, with `run`, `exec`, `ps`, `logs`, `images`,
`start`, `stop`, `restart`, `kill`, `rm` and `version`:

```sh
docker run -it -v /var/run/docker.sock:/var/run/docker.sock busybox sh
/ # docker run --rm busybox echo hi
hi
```

What it starts is a machine next to the one that it is typed in, not inside
of it. `checks/docker/inside.sh` checks it.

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
| `GET /containers/json` | `ps`, with `-a`, `-n`, `-l` and the filters `name`, `id`, `status`, `exited`, `ancestor`, `before`, `since`, `volume` |
| `GET /images/json` | `images` |
| `GET /events` | `events`, `stats` without a name |
| `GET /containers/{id}/json` | `inspect`, and `logs`, `port` |
| `POST /containers/create` | `create`, `run`, with `--name`, `--rm`, `-i`, `-t`, `-e`, `-u`, `-w`, `-v`, `--mount`, `-m`, `-p`, `--device /dev/kvm`, `--hostname`, `--stop-timeout` |
| `POST /containers/{id}/start`, `stop`, `restart`, `kill`, `wait` | `start`, `stop`, `restart`, `kill`, `wait` |
| `POST /containers/{id}/attach`, `resize` | `run`, `start -a` and `attach` in the foreground, and the size of the window |
| `POST /containers/{id}/exec`, `/exec/{id}/start`, `resize`, `GET /exec/{id}/json` | `exec`, with `-i`, `-t`, `-d`, `-e`, `-u`, `-w` |
| `HEAD`, `GET`, `PUT /containers/{id}/archive` | `cp` |
| `GET /containers/{id}/stats` | `stats` |
| `GET /containers/{id}/logs` | `logs`, `logs -f`, `--tail` |
| `DELETE /containers/{id}` | `rm`, `rm -f`, `--rm` |

An image is a name that the server was given, for an initramfs and a default
command (`addImage:initrd:command:`).

How it differs from Docker:

- The files of a container are in the memory of its machine. They are gone when
  it ends, so `restart` and a second `start` begin with those of the image,
  and `cp` needs a container that runs.
- `-m` limits the memory that programs ask for, and one that asks for more is
  told that there is none; nothing is killed. Files are not counted.
- `-p` listens on 127.0.0.1 unless the request names an address, and publishes
  TCP only.
- Named volumes, limits other than of the memory, restart policies and other
  devices are not there. `pull` and images from a registry are not either, and
  what else the server does not read of a request is ignored without a word.

Ctrl-P Ctrl-Q detaches from a terminal. Over TCP the `docker` command (29.10)
does not end then, and not with Docker's own daemon behind a TCP forwarder
either; through a Unix socket it does (`checks/docker/forward.py SOCKET PORT`).

`checks/docker/compare.sh` runs the same commands against the Docker daemon of
the computer and against the server, and compares their output and exit
status; on a terminal, what is shown there (`checks/docker/terminal.py` types).
The workflow `docker` runs it on x86_64 and arm64.

## What was measured

Run on 2027-01-02 on GitHub's runners with 4 vCPUs (x86_64 with 16 GB, and
arm64), with the versions of `versions.lock` and machines of 64 MiB, by the
workflows `hypervisor` and `docker`.

| | 1, x86_64 | 10, x86_64 | 10, arm64 | 100, x86_64 |
|---|---|---|---|---|
| From the first start to the last prompt, translating busybox on the way | 1.7 s | 2.9 s | 3.8 s | 12.0 to 16.4 s in three runs |
| Resident memory of Pharo before the first machine | 292 MiB | 292 MiB | 284 MiB | 292 MiB |
| The same with all machines | 317 MiB | 909 MiB | 903 MiB | 6867 MiB |
| CPU time of the VM in 10 s with nothing typed | 0.08 s | 0.11 s | 0.04 s | 0.12 s |

Each further machine adds about 62 to 66 MiB, which is mostly its linear
memory. With one of a hundred machines in a loop without end, the other 96
that were left answered one command each, one after the other, in 13.4 s.
Every check of `many.sh` passed at 1, 10 and 100. A hundred machines started
with `docker run -d` had each written their line after 17 s, `docker logs` read
each, and `docker rm -f` of all of them took 1 s.

## Not there yet

- What the server differs in, above.
- Images from a registry, and the platform `linux/pharo`
  ([plan](plan.md#many-small-machines-driven-by-docker)).
- A limit on a guest's processor time, and a kernel's memory of another size:
  all guests of a kernel have the same.
- The Vagrant provider.
