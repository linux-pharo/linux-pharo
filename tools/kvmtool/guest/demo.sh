#!/bin/sh
# Runs in the guest when Alpine has started: start the unchanged dockerd,
# give it two images from files, and run them.
exec < /dev/console > /dev/console 2>&1
at() { echo "guest: $(cut -d' ' -f1 /proc/uptime) s: $*"; }
say() { echo "guest: \$ $*"; }
at "Alpine $(cat /etc/alpine-release) has started"
say uname -a
uname -a
grep -m1 'model name' /proc/cpuinfo
free -m

mountpoint -q /sys/fs/cgroup || mount -t cgroup2 cgroup2 /sys/fs/cgroup
# Docker's layers are overlays, which cannot lie on the overlay that is /.
mkdir -p /var/lib/docker
mount -t tmpfs -o mode=0711 docker /var/lib/docker
ip link set lo up

say dockerd
dockerd > /var/log/dockerd.log 2>&1 &
tries=0
until docker info > /dev/null 2>&1; do
	tries=$((tries + 1))
	if [ $tries -gt 240 ] || ! kill -0 $! 2> /dev/null; then
		echo "guest: dockerd did not start"
		tail -n 40 /var/log/dockerd.log
		exit 1
	fi
	sleep 0.5
done
at "dockerd answers"
for image in hello-world alpine; do
	docker load -i /images/$image.tar
done
at "images loaded"
say docker run hello-world
docker run hello-world
echo "guest: status $?"
at "hello-world has ended"
say docker run --rm alpine uname -a
docker run --rm alpine uname -a
echo "guest: status $?"
say docker ps -a
docker ps -a
docker version --format 'guest: docker {{.Client.Version}}, server {{.Server.Version}}'
at "end"
