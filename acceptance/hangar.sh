#!/bin/sh
# Runs the tests for a Hugging Face dataset against Hangar, which stands in for Hugging Face. It runs in a container
# that is removed again.
# Needs Docker, curl and uv (https://docs.astral.sh/uv). Every token here works only in that container.
set -eu

command -v uvx >/dev/null || { echo "Install uv first: https://docs.astral.sh/uv" >&2; exit 1; }

name="shunt-hangar-$$"
work=$(mktemp -d)
# Ctrl+C must not stop this, so Docker runs apart from the terminal.
trap 'trap "" HUP INT TERM; setsid --wait docker rm --force --volumes "$name" >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
# Docker may still be making something when its command is stopped.
trap 'sleep 1; exit 1' HUP INT TERM

# Hangar must know its address before it starts. The test needs a port of five digits.
port=$(shuf -i 20000-32000 -n 1)
server="http://127.0.0.1:$port"
docker run --detach --name "$name" --publish "127.0.0.1:$port:8080" --env "HANGAR_SERVER_PUBLIC_URL=$server" \
    --env HANGAR_SECURITY_BOOTSTRAP_ADMIN_USERNAME=owner --env HANGAR_SECURITY_BOOTSTRAP_ADMIN_PASSWORD=made-up-password-owner \
    --env HANGAR_UPSTREAMS_HUGGINGFACE_ENABLED=false \
    ghcr.io/hangar-hub/hangar:1.4.2@sha256:111e657e897535deb45711f2b3b48263374fa7bc2f1e73b7d28c1749ca432c41 >/dev/null
curl --silent --fail --output /dev/null --retry 30 --retry-delay 1 --retry-all-errors "$server/api/models"

post() { curl --silent --show-error --fail-with-body --header 'Content-Type: application/json' "$@"; }
field() { sed -n "s/.*\"$1\":\"\([^\"]*\)\".*/\1/p"; }
# as USER PATH DATA sends it as a user who has signed in, because only they can make tokens.
as() {
    proof=$(post --cookie-jar "$work/$1" --data "{\"username\":\"$1\",\"password\":\"made-up-password-$1\"}" "$server/api/hangar/v1/auth/login" | field csrf_token)
    post --cookie "$work/$1" --header "X-CSRF-Token: $proof" --header "Origin: $server" --data "$3" "$server/api/hangar/v1/$2"
}
as owner admin/users '{"username":"other","password":"made-up-password-other"}' >/dev/null
writer=$(as owner me/tokens '{"name":"tests","scope":"write"}' | field secret)
reader=$(as owner me/tokens '{"name":"reader","scope":"read"}' | field secret)
other=$(as other me/tokens '{"name":"tests","scope":"write"}' | field secret)
# The tests want this one to be refused, and one that does not work would be refused too.
curl --silent --show-error --fail --output /dev/null --header "Authorization: Bearer $other" "$server/api/whoami-v2"

post --output /dev/null --header "Authorization: Bearer $writer" --data '{"type":"dataset","name":"shunt-check","private":true}' "$server/api/repos/create"
# What a run that was stopped halfway leaves: a folder where the test puts a file, a file where it puts a folder.
printf '%s\n' '{"key":"header","value":{"summary":"left over"}}' \
    '{"key":"file","value":{"path":"out/notes.txt/y","encoding":"utf-8","content":"y"}}' \
    '{"key":"file","value":{"path":"out/folder","encoding":"utf-8","content":"file"}}' \
    '{"key":"file","value":{"path":"out/other.txt","encoding":"utf-8","content":"theirs"}}' \
    '{"key":"file","value":{"path":".gitignore","encoding":"utf-8","content":"*.ignored"}}' |
    curl --silent --show-error --fail-with-body --output /dev/null --header "Authorization: Bearer $writer" \
        --header 'Content-Type: application/x-ndjson' --data-binary @- "$server/api/datasets/owner/shunt-check/commit/main"

export SHUNT_HF_SERVER="$server" SHUNT_HF_REPO=owner/shunt-check SHUNT_HF_TOKEN="$writer" SHUNT_HF_OTHER="$other" SHUNT_HF_READER="$reader"
"$(dirname "$0")/hub.sh"
# Hundreds of commits, so this is not for the real service.
cd "$(dirname "$0")/.."
BLOOD_NO_VERDICT_CACHE=1 blood test "acceptance.a server for Hugging Face follows both sets of rules" --show-output
echo "Everything passed on Hangar"
