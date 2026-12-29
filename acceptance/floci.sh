#!/bin/sh
# Runs the S3 tests against floci, which follows Amazon in what a key may do and when a file is deleted. It runs in a
# container that is removed again.
# Needs Docker on Linux, curl and openssl. Every key here works only in that container.
set -eu

name="shunt-floci-$$"
work=$(mktemp -d)
clean() {
    trap - EXIT
    docker rm --force --volumes "$name" >/dev/null 2>&1 || true
    docker network rm "$name" >/dev/null 2>&1 || true
    rm -rf "$work"
}
trap clean EXIT
trap 'exit 1' HUP INT TERM

# shunt takes only a server with Amazon's name for Amazon, so floci gets a certificate for it.
host=s3.us-east-1.amazonaws.com
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout "$work/ca.key" -out "$work/ca.pem" -days 30 \
    -subj '/CN=shunt tests' -addext 'basicConstraints=critical,CA:TRUE' -addext 'keyUsage=critical,keyCertSign' 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout "$work/leaf.key" -out "$work/leaf.csr" -subj "/CN=$host" 2>/dev/null
printf 'subjectAltName=DNS:%s\nbasicConstraints=CA:FALSE\nextendedKeyUsage=serverAuth\n' "$host" >"$work/ext"
openssl x509 -req -in "$work/leaf.csr" -CA "$work/ca.pem" -CAkey "$work/ca.key" -CAcreateserial -days 30 -extfile "$work/ext" -out "$work/leaf.pem" 2>/dev/null
chmod 755 "$work"
chmod 644 "$work/leaf.key"

# Without a way out, no request can reach a real service.
docker network create --internal "$name" >/dev/null
docker run --detach --name "$name" --network "$name" --volume "$work:/certs:ro" \
    --env FLOCI_PORT=443 --env FLOCI_TLS_ENABLED=true \
    --env FLOCI_TLS_CERT_PATH=/certs/leaf.pem --env FLOCI_TLS_KEY_PATH=/certs/leaf.key \
    --env FLOCI_AUTH_VALIDATE_SIGNATURES=true --env FLOCI_SERVICES_S3_ENFORCE_AUTH=true \
    --env FLOCI_SERVICES_IAM_ENFORCEMENT_ENABLED=true \
    floci/floci:2.7.0@sha256:a1e100040c3930a17ac3cf475a26688bd9c11b87ddfed37a3064259312338687 >/dev/null
ip=$(docker inspect --format "{{(index .NetworkSettings.Networks \"$name\").IPAddress}}" "$name")
service="http://$ip:443"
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
part() { tr -d '\n' | sed "s:.*<$1>\(.*\)</$1>.*:\1:"; }
policy() { printf '{"Version":"2012-10-17","Statement":[%s]}' "$1"; }
allow() { printf '{"Effect":"%s","Action":[%s],"Resource":[%s]}' "${3:-Allow}" "$1" "$2"; }
# user NAME STATEMENTS prints the key as ID:SECRET.
user() {
    iam CreateUser "UserName=$1" >/dev/null
    iam PutUserPolicy "UserName=$1" PolicyName=rights "PolicyDocument=$(policy "$2")" >/dev/null
    made=$(iam CreateAccessKey "UserName=$1")
    printf '%s:%s' "$(printf '%s' "$made" | part AccessKeyId)" "$(printf '%s' "$made" | part SecretAccessKey)"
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

whole='"s3:GetObject","s3:ListBucket","s3:PutObject","s3:DeleteObject"'
written='"arn:aws:s3:::written","arn:aws:s3:::written/*"'
reads="$(allow '"s3:GetObject","s3:ListBucket"' '"arn:aws:s3:::*"'),$(allow '"s3:GetObject"' '"arn:aws:s3:::guarded/denied.txt"' Deny)"
reader=$(user reader "$reads,$(allow '"sts:AssumeRole"' '"*"')")
writer=$(user writer "$(allow "$whole,\"s3:ListMultipartUploadParts\",\"s3:AbortMultipartUpload\"" "$written")")
# This one may not look at the parts of an upload.
plain=$(user plain "$(allow "$whole" "$written")")
blind=$(user blind "$(allow '"s3:PutObject"' '"arn:aws:s3:::dropbox/*"')")

iam CreateRole RoleName=reads 'AssumeRolePolicyDocument={"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":"*","Action":"sts:AssumeRole"}]}' >/dev/null
iam PutRolePolicy RoleName=reads PolicyName=rights "PolicyDocument=$(policy "$reads")" >/dev/null
keys=$(api=sts version=2011-06-15 as=$reader iam AssumeRole RoleArn=arn:aws:iam::000000000000:role/reads RoleSessionName=shunt DurationSeconds=900)

cd "$(dirname "$0")/.."
status=0
SHUNT_BUCKET_SERVER=floci SHUNT_BUCKET_SERVICE="$service" SHUNT_BUCKET_ID="${reader%%:*}" SHUNT_BUCKET_SECRET="${reader#*:}" \
    SHUNT_BUCKET_TEMPORARY_ID="$(printf '%s' "$keys" | part AccessKeyId)" SHUNT_BUCKET_TEMPORARY_SECRET="$(printf '%s' "$keys" | part SecretAccessKey)" \
    SHUNT_BUCKET_TEMPORARY_TOKEN="$(printf '%s' "$keys" | part SessionToken)" \
    SHUNT_BUCKET_WRITER_ID="${writer%%:*}" SHUNT_BUCKET_WRITER_SECRET="${writer#*:}" \
    SHUNT_BUCKET_PLAIN_ID="${plain%%:*}" SHUNT_BUCKET_PLAIN_SECRET="${plain#*:}" \
    SHUNT_BUCKET_BLIND_ID="${blind%%:*}" SHUNT_BUCKET_BLIND_SECRET="${blind#*:}" \
    BLOOD_NO_VERDICT_CACHE=1 blood test acceptance --tag bucket || status=1

# large FOLDER SECRET runs the test for large files as if this were Amazon.
large() {
    SHUNT_S3_SERVICE='' SHUNT_S3_REGION=us-east-1 SHUNT_S3_BUCKET=large SHUNT_S3_FOLDER="$1" SHUNT_S3_ID=test SHUNT_S3_SECRET="$2" \
        SHUNT_S3_CA="$work/ca.pem" SHUNT_S3_IP="$ip" BLOOD_NO_VERDICT_CACHE=1 blood test acceptance --tag s3 --show-output
}
large right test || status=1
if said=$(large wrong wrong 2>&1) || ! printf '%s' "$said" | grep -qF SignatureDoesNotMatch; then
    echo "floci did not refuse a wrong key: $said" >&2
    status=1
fi
[ "$status" = 0 ] && echo "Everything passed on floci"
exit "$status"
