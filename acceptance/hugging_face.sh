#!/bin/sh
# Runs the test that needs a private Hugging Face repository. It makes a private dataset in your
# account and removes it again.
#
# Needs uv (https://docs.astral.sh/uv) and two tokens from https://huggingface.co/settings/tokens:
#
#     1. one of the type "Write"
#     2. one of the type "Fine-grained", without any permission
#
# The script asks for them, does not show or save them, and gives them to no program as an argument.
# Delete both when you are done with it.
set -eu

command -v uvx >/dev/null || { echo "Install uv first: https://docs.astral.sh/uv" >&2; exit 1; }

work=$(mktemp -d)
repo=
hf() { HF_TOKEN="$writer" uvx --from "$tool" hf "$@"; }
clean() {
    trap - EXIT
    stty echo 2>/dev/null || true
    if [ -n "$repo" ]; then
        echo "Removing $repo again"
        hf repos delete --type dataset --yes --missing-ok "$repo" ||
            echo "Could not remove it. Please delete https://huggingface.co/datasets/$repo" >&2
    fi
    rm -rf "$work"
}
trap clean EXIT
trap 'exit 1' HUP INT TERM

# Hugging Face's tool finds no login of yours and leaves nothing behind.
unset HF_ENDPOINT HF_PROFILE HF_TOKEN HF_TOKEN_PATH
export HF_HOME="$work/home" HF_HUB_DISABLE_TELEMETRY=1 HF_HUB_DISABLE_UPDATE_CHECK=1 HF_HUB_DISABLE_PROGRESS_BARS=1
tool=huggingface_hub==2.8.0

ask() {
    printf '%s: ' "$1" >&2
    stty -echo 2>/dev/null || true
    IFS= read -r answer || true
    stty echo 2>/dev/null || true
    echo >&2
    [ -n "$answer" ] || { echo "No token was given" >&2; exit 1; }
}
# A token that does not work would be refused too, and would prove nothing.
owner_of() { HF_TOKEN="$1" uvx --from "$tool" python -c 'import huggingface_hub; print(huggingface_hub.whoami()["name"])'; }

ask "Token of the type Write"
writer=$answer
owner=$(owner_of "$writer")
ask "Fine-grained token without permissions"
other=$answer
owner_of "$other" >/dev/null

# Set before the dataset is made, so that it is removed even if this stops halfway.
repo=$owner/shunt-check-$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')
hf repos create --type dataset --private "$repo"
hf repos tag create --type dataset "$repo" v1

cd "$(dirname "$0")/.."
check() {
    HF_TOKEN="$writer" SHUNT_HF_TOKEN="$writer" SHUNT_HF_OTHER="$other" SHUNT_HF_REPO="$repo" SHUNT_HF_TOOL="$tool" blood test "$1"
}
# One after the other, because they count commits. The second one also runs if the first one fails.
status=0
check "acceptance.a private Hugging Face repository is like a local folder, for a token that may read it" || status=1
check "acceptance.a private Hugging Face repository is written to, one commit for each set" || status=1
[ "$status" = 0 ] && echo "Everything passed"
exit "$status"
