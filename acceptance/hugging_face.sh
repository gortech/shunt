#!/bin/sh
# Runs the tests for a private Hugging Face dataset in your account. It is named shunt-check, and everything in it is
# deleted before each run.
#
# Needs curl, uv (https://docs.astral.sh/uv) and two tokens. It asks for them once, says how to make them, and saves
# them in your keyring.
set -eu

command -v uvx >/dev/null || { echo "Install uv first: https://docs.astral.sh/uv" >&2; exit 1; }
. "$(dirname "$0")/keys.sh"

# get TOKEN ADDRESS puts the answer into $reply and its status into $status.
get() {
    reply=$(printf 'header = "Authorization: Bearer %s"\n' "$1" | curl --config - --silent --write-out '\n%{http_code}' "https://huggingface.co/api/$2") || true
    status=$(printf '%s\n' "$reply" | tail -n 1)
}
# How to make the first token. It reaches only this dataset.
form() { echo "https://huggingface.co/settings/tokens/new?tokenType=fineGrained&repos=dataset:$owner/shunt-check&repoPermissions=repo.write"; }

if ! load hugging-face; then
    ask "Your user name at Hugging Face"
    owner=$(line 1)
    cat >&2 <<END
Make these once:
  1. A private dataset named shunt-check: https://huggingface.co/new-dataset
  2. A token that may write only to it: $(form)
  3. A token of the type "Fine-grained" without any permission: https://huggingface.co/settings/tokens
END
    ask "The token for the dataset" hidden
    ask "The token without permissions" hidden
fi
owner=$(line 1) writer=$(line 2) other=$(line 3)

get "$writer" whoami-v2
accepted "$status" "The token for the dataset"
printf '%s' "$reply" | grep -q '"role": *"fineGrained"' || {
    echo "This token reaches your whole account. Make one for the dataset only: $(form)" >&2
    exit 1
}
get "$writer" "datasets/$owner/shunt-check"
accepted "$status" "The dataset $owner/shunt-check"
printf '%s' "$reply" | grep -q '"private": *true' || { echo "The dataset $owner/shunt-check must be private" >&2; exit 1; }
# The tests want this one to be refused, and a token that does not work would be refused too.
get "$other" whoami-v2
accepted "$status" "The token without permissions"
keep

SHUNT_HF_SERVER= SHUNT_HF_REPO="$owner/shunt-check" SHUNT_HF_TOKEN="$writer" SHUNT_HF_OTHER="$other" "$(dirname "$0")/hub.sh"
echo "Everything passed. Not tried, because that needs one more token: what a token gets that may only read"
