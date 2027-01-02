#!/bin/sh
# Serve projects to gns3-gui, the window of GNS3, whose nodes of type 'linux'
# are machines that run Linux in this image. Everything is built that is not
# there yet.
#
#   ./build.sh fetch
#   tools/network/gns3.sh
#
# In gns3-gui, turn off the local server and set the host, port, user and
# password of this one (https://github.com/linux-pharo/gns3-pharo, docs/gns3.md).
# It prints them, and runs until it is stopped.
#
#   GNS3_PORT, GNS3_ADDRESS  where to listen (default: 3080 at 127.0.0.1)
#   GNS3_USER                (default: admin)
#   GNS3_PASSWORD            one is made and printed when there is none
#   GNS3_PROJECTS            where the .gns3 files are kept
#                            (default: WORK/gns3-projects)
#   GNS3_SRC                 the gns3-pharo checkout (default: WORK/gns3-pharo,
#                            which build.sh fetch gets)
#
# Takes the variables of pair.sh, and needs what it needs.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=$(realpath -m "${WORK:-work}")
GNS3_SRC=$(realpath "${GNS3_SRC:-$WORK/gns3-pharo}")
export WORK GNS3_PHARO_PACKAGES="$GNS3_SRC/src" LINUX_PHARO_GROUPS=gns3
export GNS3_PROJECTS="${GNS3_PROJECTS:-$WORK/gns3-projects}"
START=$HERE/gns3.st INIT=$HERE/gns3-init BUSYBOX_EXTRA=$HERE/gns3-busybox.config exec "$HERE/pair.sh"
