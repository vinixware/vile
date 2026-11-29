#!/bin/sh
# Run with a Vile executable and a delegated cgroup v2 directory whose
# subtree_control includes memory. Only the new child group receives limits.
set -eu
if [ "$#" -ne 2 ] || [ ! -x "$1" ] || [ ! -f "$2/cgroup.controllers" ]; then
    echo "usage: $0 /path/to/vile /path/to/delegated/cgroup" >&2
    exit 2
fi
group=$(mktemp -d "$2/vile-memory.XXXXXX")
trap 'rmdir "$group"' EXIT
if [ ! -f "$group/memory.max" ]; then
    echo "the delegated cgroup requires the memory controller" >&2
    exit 2
fi
echo 50331648 > "$group/memory.max"
if [ -f "$group/memory.swap.max" ]; then echo 0 > "$group/memory.swap.max"; fi

# The worker joins before exec. The shell driving the checks stays outside.
run() {
    sh -ec 'echo 0 > "$1/cgroup.procs"; exec "$2" -s -e "$3"' sh "$group" "$1" "$2"
}

[ "$(run "$1" '(+ 20 22)')" = 42 ]
status=0
run "$1" '(bytevector-u8-ref (make-bytevector 100663296 17) 0)' || status=$?
[ "$status" -eq 137 ]
awk '$1 == "oom_kill" && $2 > 0 { killed = 1 } END { exit !killed }' "$group/memory.events"
[ "$(run "$1" '(+ 20 22)')" = 42 ]
cat "$group/memory.events"
