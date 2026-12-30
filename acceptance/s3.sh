#!/bin/sh
# Runs the tests that need a real S3 bucket, at Amazon or at a service like Scaleway. It works in a folder of its
# own in a bucket that you already have, and removes the folder again. It sends and downloads about 300 MB, which
# costs a few cents at most.
#
#     acceptance/s3.sh [NAME]
#
# Needs curl and an access key that may read, write, list and delete in this bucket. It asks for them once and saves
# them in your keyring under NAME, so that you can keep the keys of several services.
set -eu

. "$(dirname "$0")/keys.sh"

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
    if [ -n "$folder" ]; then
        echo "Removing the folder $folder again"
        { names | while read -r name; do send --request DELETE "$place/$name"; done
          uploads | while read -r name key; do send --request DELETE "$place/$name?uploadId=$key"; done
        } || true
        { rest=$(names) && more=$(uploads) && [ -z "$rest$more" ]; } || echo "Could not remove all of it. Please delete the folder $folder in the bucket $bucket" >&2
    fi
}
trap clean EXIT

if ! load "s3${1:+-$1}"; then
    ask "Address of the service, such as https://s3.fr-par.scw.cloud (empty for Amazon)" optional
    ask "Region, such as eu-west-3 or fr-par"
    ask "Bucket"
    ask "Access key ID"
    ask "Secret access key" hidden
fi
service=$(line 1) region=$(line 2) bucket=$(line 3) id=$(line 4) secret=$(line 5)
service=${service%/}
place="${service:-https://s3.$region.amazonaws.com}/$bucket"
accepted "$(send --output /dev/null --write-out '%{http_code}' "$place?list-type=2&max-keys=1" 2>/dev/null || true)" "The key for the bucket $bucket"
keep

folder=shunt-check-$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')
echo "Working in the folder $folder of the bucket $bucket"

cd "$(dirname "$0")/.."
export SHUNT_S3_SERVICE="$service" SHUNT_S3_REGION="$region" SHUNT_S3_BUCKET="$bucket" SHUNT_S3_FOLDER="$folder"
export SHUNT_S3_ID="$id" SHUNT_S3_SECRET="$secret" BLOOD_NO_VERDICT_CACHE=1
# One after the other, because the first one looks at what is in the folder.
blood test "acceptance.large files are changed, added, renamed and copied in a real bucket"
# Two files that the next one asks about, because shunt cannot make them itself.
prepared() { name=$1 text=$2; shift 2; send --output /dev/null --request PUT "$@" --data-binary "$text" "$place/$folder/questions-ready/$name"; }
prepared details 'with details' --header 'Content-Type: image/png' --header 'Cache-Control: max-age=60' --header 'x-amz-meta-note: two  spaces'
prepared packed 'packed bytes' --header 'Content-Type: application/octet-stream' --header 'Content-Encoding: gzip'
blood test "acceptance.a real bucket answers as we know it" --show-output

left=$(uploads)
[ -z "$left" ] || { echo "Unfinished uploads were left: $left" >&2; exit 1; }
echo "Large files work here. A line above with \"says\" shows where this service differs from Amazon."
echo "Not tried, because that needs one more key: what a key gets that may only read"
