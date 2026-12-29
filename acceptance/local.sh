#!/bin/sh
# Runs the tests against servers on this computer that stand in for Amazon, other S3 services and Hugging Face.
# Needs Docker on Linux, curl, openssl and uv (https://docs.astral.sh/uv), and no account.
set -eu
trap 'exit 1' HUP INT TERM

failed=
for server in floci minio hangar; do
    echo "== $server"
    "$(dirname "$0")/$server.sh" || failed="$failed $server"
done
[ -z "$failed" ] || { echo "Failed:$failed" >&2; exit 1; }
echo "Everything passed on the local servers"
