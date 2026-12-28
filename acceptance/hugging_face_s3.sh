#!/bin/sh
# Runs the test that needs Hugging Face's S3 service, which redirects downloads. It makes a bucket in
# your account and removes it again.
#
# Needs curl and S3 keys: make a token of the type "Write" at https://huggingface.co/settings/tokens,
# and choose "Generate S3 credentials" in its menu.
#
# The script asks for the keys, does not show or save them, and gives them to no program as an argument.
# Delete the token when you are done with it.
set -eu

work=$(mktemp -d)
bucket=
send() {
    printf 'user = "%s:%s"\n' "$id" "$secret" | curl --config - --silent --show-error --fail \
        --aws-sigv4 aws:amz:us-east-1:s3 --output /dev/null "$@"
}
clean() {
    trap - EXIT
    stty echo 2>/dev/null || true
    if [ -n "$bucket" ]; then
        echo "Removing $bucket again"
        odd='a%20b%2Bc%26%23%2541%C3%A9%3B%3Cy%3E.txt'
        for name in numbers.txt gone.txt "$odd" "new/$odd"; do send --request DELETE "$service/$bucket/in/$name" || true; done
        send --request DELETE "$service/$bucket" ||
            echo "Could not remove it. Please delete https://huggingface.co/buckets/$owner/$bucket" >&2
    fi
    rm -rf "$work"
}
trap clean EXIT
trap 'exit 1' HUP INT TERM

ask() {
    printf '%s: ' "$1" >&2
    [ "${2-}" = shown ] || stty -echo 2>/dev/null || true
    IFS= read -r answer || true
    stty echo 2>/dev/null || true
    [ "${2-}" = shown ] || echo >&2
    [ -n "$answer" ] || { echo "Nothing was given" >&2; exit 1; }
}
ask "Your user name at Hugging Face" shown
owner=$answer
ask "Access key ID"
id=$answer
ask "Secret access key"
secret=$answer
service="https://$owner.s3.hf.co"

seq 1 50000 >"$work/numbers.txt"
# Set before the bucket is made, so that it is removed even if this stops halfway.
bucket=shunt-check-$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')
send --request PUT "$service/$bucket"
send --upload-file "$work/numbers.txt" "$service/$bucket/in/numbers.txt"

cd "$(dirname "$0")/.."
SHUNT_HF_S3_SERVICE="$service" SHUNT_HF_S3_ID="$id" SHUNT_HF_S3_SECRET="$secret" \
    SHUNT_HF_S3_BUCKET="$bucket" SHUNT_HF_S3_FILE="$work/numbers.txt" \
    blood test "acceptance.a bucket at Hugging Face's S3 service is read and written, also through its redirects"
