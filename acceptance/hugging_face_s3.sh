#!/bin/sh
# Runs the test that needs Hugging Face's S3 service, which redirects downloads. It works in the folder `in` of a
# bucket named shunt-check in your account.
#
# Needs curl and S3 keys. It asks for them once, says how to make them, and saves them in your keyring.
set -eu

. "$(dirname "$0")/keys.sh"

work=$(mktemp -d)
send() {
    printf 'user = "%s:%s"\n' "$id" "$secret" | curl --config - --silent --show-error --fail \
        --aws-sigv4 aws:amz:us-east-1:s3 --output /dev/null "$@"
}
empty() {
    odd='a%20b%2Bc%26%23%2541%C3%A9%3B%3Cy%3E.txt'
    for name in numbers.txt gone.txt "$odd" "new/$odd"; do send --request DELETE "$bucket/in/$name" || return 1; done
}
bucket=
clean() {
    trap - EXIT
    stty echo 2>/dev/null || true
    [ -z "$bucket" ] || empty || echo "Could not delete the test's files. The next run tries again" >&2
    rm -rf "$work"
}
trap clean EXIT

if ! load hugging-face-s3; then
    ask "Your user name at Hugging Face"
    owner=$answer
    cat >&2 <<END
Make these once:
  1. A private bucket named shunt-check: https://huggingface.co/new-bucket
  2. A token of the type "Fine-grained" that may write only to this bucket: https://huggingface.co/settings/tokens
  3. Its S3 keys, with "Generate S3 credentials" in the menu of the token
END
    ask "Access key ID" hidden
    id=$answer
    ask "Secret access key" hidden
    values=$(printf '%s\n' "$owner" "$id" "$answer")
fi
owner=$(line 1) id=$(line 2) secret=$(line 3)
service="https://$owner.s3.hf.co"
accepted "$(send --write-out '%{http_code}' "$service/shunt-check?list-type=2&max-keys=1" 2>/dev/null || true)" "The key for the bucket shunt-check"
keep

bucket="$service/shunt-check"
empty
seq 1 50000 >"$work/numbers.txt"
send --upload-file "$work/numbers.txt" "$bucket/in/numbers.txt"

cd "$(dirname "$0")/.."
SHUNT_HF_S3_SERVICE="$service" SHUNT_HF_S3_ID="$id" SHUNT_HF_S3_SECRET="$secret" \
    SHUNT_HF_S3_BUCKET=shunt-check SHUNT_HF_S3_FILE="$work/numbers.txt" \
    BLOOD_NO_VERDICT_CACHE=1 blood test "acceptance.a bucket at Hugging Face's S3 service is read and written, also through its redirects"
