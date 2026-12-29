#!/bin/sh
# Runs the S3 tests against floci, which follows Amazon in what a key may do and when a file is deleted. It runs in a
# container that is removed again.
# Needs Docker on Linux and curl. Every key here works only in that container.
set -eu
. "$(dirname "$0")/buckets.sh"

name="shunt-floci-$$"
# Ctrl+C must not stop this, so Docker runs apart from the terminal.
trap 'trap "" HUP INT TERM; setsid --wait docker rm --force --volumes "$name" >/dev/null 2>&1 || true; setsid --wait docker network rm "$name" >/dev/null 2>&1 || true' EXIT
# Docker may still be making something when its command is stopped.
trap 'sleep 1; exit 1' HUP INT TERM

# Without a way out, no request can reach a real service.
docker network create --internal "$name" >/dev/null
docker run --detach --name "$name" --network "$name" --env FLOCI_PORT=80 \
    --env FLOCI_AUTH_VALIDATE_SIGNATURES=true --env FLOCI_SERVICES_S3_ENFORCE_AUTH=true \
    --env FLOCI_SERVICES_IAM_ENFORCEMENT_ENABLED=true \
    floci/floci:2.7.0@sha256:a1e100040c3930a17ac3cf475a26688bd9c11b87ddfed37a3064259312338687 >/dev/null
ip=$(docker inspect --format "{{(index .NetworkSettings.Networks \"$name\").IPAddress}}" "$name")
service="http://$ip"
curl --silent --output /dev/null --retry 30 --retry-delay 1 --retry-all-errors "$service/"

s3() { curl --silent --show-error --fail-with-body --aws-sigv4 aws:amz:us-east-1:s3 --user test:test "$@"; }
# iam ACTION NAME=VALUE...
iam() {
    action=$1
    shift
    for pair in "$@"; do set -- "$@" --data-urlencode "$pair"; shift; done
    curl --silent --show-error --fail-with-body --aws-sigv4 "aws:amz:us-east-1:${api:-iam}" --user "${as:-test:test}" \
        --data "Action=$action" --data "Version=${version:-2010-05-08}" "$@" "$service/"
}
# user NAME STATEMENTS prints the key as ID:SECRET.
user() {
    iam CreateUser "UserName=$1" >/dev/null
    iam PutUserPolicy "UserName=$1" PolicyName=rights "PolicyDocument=$(policy "$2")" >/dev/null
    keys=$(iam CreateAccessKey "UserName=$1")
    echo "$(part AccessKeyId):$(part SecretAccessKey)"
}

for bucket in files guarded written dropbox large; do s3 --request PUT "$service/$bucket"; done
# Anyone may read and write here: the tests put their files into them and look at what shunt has done.
for bucket in files written; do
    s3 --request DELETE "$service/$bucket?publicAccessBlock="
    s3 --request PUT "$service/$bucket?policy=" --data-binary "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Principal\":\"*\",\"Action\":[\"s3:GetObject\",\"s3:PutObject\",\"s3:DeleteObject\",\"s3:ListBucket\",\"s3:ListBucketMultipartUploads\"],\"Resource\":[\"arn:aws:s3:::$bucket\",\"arn:aws:s3:::$bucket/*\"]}]}"
done
s3 --request PUT "$service/guarded/open.txt" --data-binary 'for readers'
s3 --request PUT "$service/guarded/denied.txt" --data-binary 'for nobody'
s3 --request PUT "$service/dropbox/old.txt" --data-binary 'there already'

reader=$(user reader "$reads")
writer=$(user writer "$writes")
plain=$(user plain "$writes_whole")
blind=$(user blind "$drops")

keys=$(api=sts version=2011-06-15 as=$reader iam GetSessionToken DurationSeconds=900)

cd "$(dirname "$0")/.."
status=0
test_buckets floci || status=1

# large FOLDER SECRET runs the test for large files as if this were Amazon.
large() {
    SHUNT_S3_SERVICE='' SHUNT_S3_REGION=us-east-1 SHUNT_S3_BUCKET=large SHUNT_S3_FOLDER="$1" SHUNT_S3_ID=test SHUNT_S3_SECRET="$2" \
        SHUNT_S3_IP="$ip" BLOOD_NO_VERDICT_CACHE=1 blood test "acceptance.large files are changed, added, renamed and copied in a real bucket" --show-output
}
large right test || status=1
if said=$(large wrong wrong 2>&1) || ! printf '%s' "$said" | grep -qF SignatureDoesNotMatch; then
    echo "floci did not refuse a wrong key: $said" >&2
    status=1
fi
[ "$status" = 0 ] && echo "Everything passed on floci"
exit "$status"
