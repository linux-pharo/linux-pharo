# Read by start.sh when dockerd answers: show the files of the Linux that
# kvmtool runs in, and do what its docker asks for (agent.c).
ip link set eth0 up
udhcpc -i eth0 -n -q -t 5 > /dev/null
mkdir -p /host
modprobe 9p
modprobe 9pnet_virtio
mount -t 9p -o trans=virtio,version=9p2000.L,msize=131072,cache=none host /host ||
	at "no directories of the other Linux"
at "waiting for commands"
exec /root/agent
