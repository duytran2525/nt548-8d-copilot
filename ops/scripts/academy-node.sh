#!/usr/bin/env bash
set -euo pipefail

case "${1:-}:$#" in
    import:1) exec /usr/local/bin/k3s ctr images import - ;;
    verify:2)
        [[ $2 =~ ^[a-f0-9]{40}$ ]] || exit 2
        exec /usr/bin/python3 /usr/local/lib/eightd/cloud-smoke.py "$2" --timeout 360
        ;;
    verify:3)
        [[ $2 =~ ^[a-f0-9]{40}$ ]] || exit 2
        [[ $3 =~ ^[a-f0-9]{16}$ ]] || exit 2
        exec /usr/bin/python3 /usr/local/lib/eightd/cloud-smoke.py "$2" \
            --expected-model-version "$3" --timeout 360
        ;;
    verify:5)
        [[ $2 =~ ^[a-f0-9]{40}$ ]] || exit 2
        [[ $3 =~ ^[0-9a-fA-F-]{36}$ ]] || exit 2
        [[ $4 =~ ^[a-f0-9]{64}$ ]] || exit 2
        [[ $5 =~ ^[a-f0-9]{16}$ ]] || exit 2
        exec /usr/bin/python3 /usr/local/lib/eightd/cloud-smoke.py "$2" \
            --report-id "$3" --report-hash "$4" --expected-model-version "$5" --timeout 360
        ;;
    gate:2)
        [[ $2 == "status" ]] || exit 2
        exec /usr/local/lib/eightd/academy-gate.sh status
        ;;
    gate:3)
        [[ $2 == "close" || $2 == "wait" || $2 == "open" ]] || exit 2
        [[ $3 =~ ^[a-zA-Z0-9._-]{1,64}$ ]] || exit 2
        exec /usr/local/lib/eightd/academy-gate.sh "$2" "$3"
        ;;
    gate:4)
        # Pod-loss recovery: mark one stale Analyzing report Failed while this run holds the gate.
        [[ $2 == "fail" ]] || exit 2
        [[ $3 =~ ^[a-zA-Z0-9._-]{1,64}$ ]] || exit 2
        [[ $4 =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || exit 2
        exec /usr/local/lib/eightd/academy-gate.sh fail "$3" "$4"
        ;;
    *) echo "Expected import, verify <rev> [model | id hash model], gate <status|close|wait|open> [run-id], or gate fail <run-id> <report-id>" >&2; exit 2 ;;
esac
