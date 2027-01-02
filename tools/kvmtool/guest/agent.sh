# Read by start.sh when dockerd answers: keep connections to the Linux that
# kvmtool runs in, each of which waits for the arguments of one docker
# command (../docker.c has the other end).
ip link set eth0 up
udhcpc -i eth0 -n -q -t 5 > /dev/null
at "waiting for commands"
for connection in 1 2 3 4; do
	while :; do
		nc 192.168.33.1 2377 -e /root/command.sh 2> /dev/null || sleep 0.2
	done &
done
wait
