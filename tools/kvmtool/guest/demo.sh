# Read by start.sh when dockerd answers: run containers of the two images.
# With a network card, pull a third image from Docker Hub, and let a
# container fetch a page.
say docker run hello-world
docker run hello-world
echo "guest: status $?"
at "hello-world has ended"
say docker run --rm alpine uname -a
docker run --rm alpine uname -a
echo "guest: status $?"
if [ -e /sys/class/net/eth0 ]; then
	date -u
	ip link set eth0 up
	udhcpc -i eth0 -n -q -t 5
	say docker pull busybox
	docker pull busybox
	say docker run --rm busybox uname -m
	docker run --rm busybox uname -m && echo "guest: pulled: status $?"
	say docker run --rm alpine wget -q -O - http://example.com/
	docker run --rm alpine wget -q -T 20 -O - http://example.com/ | head -n 5
	at "the network has been used"
fi
say docker ps -a
docker ps -a
docker version --format 'guest: docker {{.Client.Version}}, server {{.Server.Version}}'
at "end"
