#!/usr/bin/env bash
# Ephemeral key stays in the runner's temporary job directory.
set -euo pipefail
umask 077
operator_dir=$(mktemp -d "$RUNNER_TEMP/operator.XXXXXX")
operator_ip=$(curl -4 -fsS --retry 2 --max-time 15 https://checkip.amazonaws.com)
python3 -c 'import ipaddress, sys; assert ipaddress.IPv4Address(sys.argv[1]).is_global' "$operator_ip"
echo "::add-mask::$operator_ip"
ssh-keygen -q -t ed25519 -C nt548-labs -N '' -f "$operator_dir/id"
export LAB_OPERATOR_CIDR="$operator_ip/32" LAB_OPERATOR_KEY="$operator_dir/id"
LAB_OPERATOR_PUBLIC_KEY=$(cat "$operator_dir/id.pub")
export LAB_OPERATOR_PUBLIC_KEY
echo "::add-mask::$LAB_OPERATOR_PUBLIC_KEY"
