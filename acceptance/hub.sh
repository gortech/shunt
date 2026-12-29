#!/bin/sh
# Runs the tests for a private Hugging Face dataset. hangar.sh and hugging_face.sh start it, with the dataset in
# SHUNT_HF_REPO, a token that may write to it in SHUNT_HF_TOKEN, and one that works but may not read it in
# SHUNT_HF_OTHER. SHUNT_HF_SERVER is the address of a server that stands in for Hugging Face.
#
# It first deletes everything in the dataset.
set -eu

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

# Hugging Face's tool finds no login of yours and leaves nothing behind.
unset HF_PROFILE HF_TOKEN_PATH HF_ENDPOINT
export HF_HOME="$work" HF_HUB_DISABLE_TELEMETRY=1 HF_HUB_DISABLE_UPDATE_CHECK=1 HF_HUB_DISABLE_PROGRESS_BARS=1
export HF_TOKEN="$SHUNT_HF_TOKEN" SHUNT_HF_TOOL=huggingface_hub==2.8.0 BLOOD_NO_VERDICT_CACHE=1
[ -z "${SHUNT_HF_SERVER-}" ] || export HF_ENDPOINT="$SHUNT_HF_SERVER"
hf() { uvx --from "$SHUNT_HF_TOOL" hf "$@"; }

hf repos delete-files --type dataset "$SHUNT_HF_REPO" '*'
tags=$(hf repos tag list --type dataset --quiet "$SHUNT_HF_REPO")
printf '%s\n' "$tags" | grep -qx v1 || hf repos tag create --type dataset "$SHUNT_HF_REPO" v1 || {
    echo "Could not make the tag v1. Please make it once in the dataset $SHUNT_HF_REPO" >&2
    exit 1
}

cd "$(dirname "$0")/.."
# One after the other, because they use the same dataset. The next one also runs if one fails.
status=0
blood test "acceptance.a private Hugging Face repository is like a local folder, for a token that may read it" || status=1
blood test "acceptance.a private Hugging Face repository is written to, one commit for each set" || status=1
blood test "acceptance.a private Hugging Face repository answers as we know it" --show-output || status=1
exit "$status"
