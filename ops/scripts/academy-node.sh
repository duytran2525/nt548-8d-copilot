#!/usr/bin/env bash
set -euo pipefail

case "${1:-}:$#" in
    import:1) exec /usr/local/bin/k3s ctr images import - ;;
    verify:2)
        [[ $2 =~ ^[a-f0-9]{40}$ ]] || exit 2
        exec /usr/bin/python3 /usr/local/lib/eightd/cloud-smoke.py "$2" --timeout 360
        ;;
    *) echo "Expected import on stdin or verify with a revision" >&2; exit 2 ;;
esac
