#!/bin/sh
# Start a Pharo image that answers the docker command with machines of one
# kernel, on 127.0.0.1 only. Everything is built as many.sh builds it.
#
#   ./build.sh fetch
#   ./build.sh build
#   tools/machines/serve.sh
#
#   DOCKER_HOST=tcp://127.0.0.1:2375 docker run -d --name one busybox sleep 60
#   DOCKER_HOST=tcp://127.0.0.1:2375 docker ps
#
#   LINUX_PHARO_DOCKER_PORT  (default: 2375)
#   LINUX_PHARO_NETWORK      1 for docker run -p and the Internet (needs the
#                            mininet-pharo that build.sh fetch gets)
#
# Takes the variables of many.sh. It answers only part of the Docker Engine
# API (docs/design/hypervisor.md). End it with Ctrl-C.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
START=$HERE/serve.st exec "$HERE/many.sh"
