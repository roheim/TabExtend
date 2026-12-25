#!/bin/sh
# Run a test-pattern TabExtend host in its own Colima VM, reachable from the
# iOS Simulator at 127.0.0.1:47420.
#
#   run.sh start    build the VM and image, then open a pairing window
#   run.sh pair     open a new pairing window (prints the tabextend:// link)
#   run.sh logs     show what the host printed
#   run.sh stop     remove the container (the VM stays; `colima delete tabextend`)
#
# PORT=47421 runs a second, separate host beside the first.
#
# Approve pairing by code with: run.sh yes
set -eu
profile=tabextend
port=${PORT:-47420}
name=tabextend-testhost
[ "$port" = 47420 ] || name=$name-$port
repo=$(cd "$(dirname "$0")/../.." && pwd)
d() { docker --context "colima-$profile" "$@"; }

host() {
    d rm -f "$name" >/dev/null 2>&1 || true
    # The pipe stays open for the life of the host, so answers can be typed in.
    d run -d --name "$name" -p "127.0.0.1:$port:47420" -v "$name-data:/data" \
        -e XDG_DATA_HOME=/data tabextend-testhost sh -c \
        "mkfifo /tmp/answers && exec 3<>/tmp/answers && exec tabextend $1 --test-pattern --listen 0.0.0.0 --max-width ${MAX_WIDTH:-1600} <&3 2>&1" >/dev/null
    sleep 2
    d logs "$name"
}

case "${1:-}" in
start)
    colima status "$profile" >/dev/null 2>&1 ||
        colima start "$profile" --cpu 4 --memory 6 --disk 20 --activate=false
    d build -t tabextend-testhost -f "$repo/ios/testhost/Containerfile" "$repo"
    host pair
    ;;
pair) host pair ;;
serve) host serve ;;
yes) d exec "$name" sh -c 'echo y > /tmp/answers' ;;
logs) d logs "$name" ;;
stop) d rm -f "$name" ;;
*) echo "usage: $0 start|pair|serve|yes|logs|stop" >&2; exit 2 ;;
esac
