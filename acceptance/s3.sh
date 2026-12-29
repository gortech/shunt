#!/bin/sh
# Runs the test that needs a real S3 bucket, at Amazon or at a service like Scaleway. It works in a folder of its
# own in a bucket that you already have, and removes the folder again. It sends and downloads about 300 MB, which
# costs a few cents at most.
#
# Needs curl and an access key that may read, write, list and delete in this bucket.
#
# The script asks for the key, does not show or save it, and gives it to no program as an argument.
set -eu

folder=
send() {
    printf 'user = "%s:%s"\n' "$id" "$secret" | curl --config - --silent --show-error --fail \
        --aws-sigv4 "aws:amz:$region:s3" "$@"
}
# The names in the folder, encoded for an address.
names() {
    page=$(send "$place?encoding-type=url&list-type=2&prefix=$folder%2F") || return 1
    printf '%s\n' "$page" | tr '<' '\n' | sed -n 's/^Key>//p' | sed 's/+/%20/g; s/%2F/\//g'
}
# The unfinished uploads in the folder, each as its name and its key.
uploads() {
    page=$(send "$place?encoding-type=url&prefix=$folder%2F&uploads=") || return 1
    printf '%s\n' "$page" | tr '<' '\n' | sed -n '/^Key>/{s///;s/+/%20/g;s/%2F/\//g;p;}; s/^UploadId>//p' | paste -d ' ' - -
}
clean() {
    trap - EXIT
    stty echo 2>/dev/null || true
    if [ -n "$folder" ]; then
        echo "Removing the folder $folder again"
        { names | while read -r name; do send --request DELETE "$place/$name"; done
          uploads | while read -r name key; do send --request DELETE "$place/$name?uploadId=$key"; done
        } || true
        { rest=$(names) && more=$(uploads) && [ -z "$rest$more" ]; } || echo "Could not remove all of it. Please delete the folder $folder in the bucket $bucket" >&2
    fi
}
trap clean EXIT
trap 'exit 1' HUP INT TERM

ask() {
    printf '%s: ' "$1" >&2
    [ "${2-}" != hidden ] || stty -echo 2>/dev/null || true
    IFS= read -r answer || true
    stty echo 2>/dev/null || true
    [ "${2-}" != hidden ] || echo >&2
    [ -n "$answer" ] || [ "${2-}" = optional ] || { echo "Nothing was given" >&2; exit 1; }
}
ask "Address of the service, such as https://s3.fr-par.scw.cloud (empty for Amazon)" optional
service=${answer%/}
ask "Region, such as eu-west-3 or fr-par"
region=$answer
ask "Bucket"
bucket=$answer
ask "Access key ID"
id=$answer
ask "Secret access key" hidden
secret=$answer
place="${service:-https://s3.$region.amazonaws.com}/$bucket"

folder=shunt-check-$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')
echo "Working in the folder $folder of the bucket $bucket"

cd "$(dirname "$0")/.."
SHUNT_S3_SERVICE="$service" SHUNT_S3_REGION="$region" SHUNT_S3_BUCKET="$bucket" SHUNT_S3_FOLDER="$folder" \
    SHUNT_S3_ID="$id" SHUNT_S3_SECRET="$secret" \
    blood test acceptance --tag s3

left=$(uploads)
[ -z "$left" ] || { echo "Unfinished uploads were left: $left" >&2; exit 1; }
echo "Large files work here"
