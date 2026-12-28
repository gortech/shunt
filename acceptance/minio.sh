#!/bin/sh
# Runs the tests that need private buckets. MinIO serves them from a container that is removed again.
# Needs Docker and curl. Every key here works only in that container.
set -eu

name="shunt-minio-$$"
trap 'docker rm --force --volumes "$name" >/dev/null 2>&1 || true' EXIT
trap 'exit 1' INT TERM

docker run --detach --name "$name" --publish 127.0.0.1::9000 \
    --env MINIO_ROOT_USER=owner --env MINIO_ROOT_PASSWORD=owner-secret \
    --env MC_HOST_it=http://owner:owner-secret@127.0.0.1:9000 \
    pgsty/minio:RELEASE.2026-08-04T00-00-00Z server /data >/dev/null
service="http://$(docker port "$name" 9000/tcp)"
curl --silent --fail --output /dev/null --retry 30 --retry-delay 1 --retry-all-errors "$service/minio/health/ready"

mc() { docker exec --interactive "$name" mc --quiet "$@" >/dev/null; }

# The tests put their own files here, without keys.
mc mb it/files
mc anonymous set upload it/files
mc mb it/guarded
printf 'for readers' | mc pipe it/guarded/open.txt
printf 'for nobody' | mc pipe it/guarded/denied.txt
mc admin user add it reader reader-secret
mc admin policy create it reads /dev/stdin <<'POLICY'
{
    "Version": "2012-10-17",
    "Statement": [
        { "Effect": "Allow", "Action": ["s3:GetObject", "s3:ListBucket"], "Resource": ["arn:aws:s3:::*"] },
        { "Effect": "Deny", "Action": ["s3:GetObject"], "Resource": ["arn:aws:s3:::guarded/denied.txt"] }
    ]
}
POLICY
mc admin policy attach it reads --user reader

# Anyone may read and write here, so that the tests can look at what shunt has done.
mc mb it/written
mc anonymous set public it/written
mc admin user add it writer writer-secret
mc admin policy create it writes /dev/stdin <<'POLICY'
{
    "Version": "2012-10-17",
    "Statement": [
        { "Effect": "Allow", "Action": ["s3:GetObject", "s3:ListBucket", "s3:PutObject", "s3:DeleteObject", "s3:ListMultipartUploadParts", "s3:AbortMultipartUpload"], "Resource": ["arn:aws:s3:::written", "arn:aws:s3:::written/*"] }
    ]
}
POLICY
mc admin policy attach it writes --user writer
# This one may not look at the parts of an upload.
mc admin user add it plain plain-secret
mc admin policy create it writes-whole /dev/stdin <<'POLICY'
{
    "Version": "2012-10-17",
    "Statement": [
        { "Effect": "Allow", "Action": ["s3:GetObject", "s3:ListBucket", "s3:PutObject", "s3:DeleteObject"], "Resource": ["arn:aws:s3:::written", "arn:aws:s3:::written/*"] }
    ]
}
POLICY
mc admin policy attach it writes-whole --user plain
mc mb it/dropbox
printf 'there already' | mc pipe it/dropbox/old.txt
mc admin user add it blind blind-secret
mc admin policy create it drops /dev/stdin <<'POLICY'
{
    "Version": "2012-10-17",
    "Statement": [
        { "Effect": "Allow", "Action": ["s3:PutObject"], "Resource": ["arn:aws:s3:::dropbox/*"] }
    ]
}
POLICY
mc admin policy attach it drops --user blind

keys=$(curl --silent --show-error --fail --aws-sigv4 aws:amz:us-east-1:sts --user reader:reader-secret \
    --data 'Action=AssumeRole&Version=2011-06-15&DurationSeconds=900' "$service/")
part() { printf '%s' "$keys" | tr -d '\n' | sed "s:.*<$1>\(.*\)</$1>.*:\1:"; }

cd "$(dirname "$0")/.."
SHUNT_MINIO_SERVICE="$service" SHUNT_MINIO_ID=reader SHUNT_MINIO_SECRET=reader-secret \
    SHUNT_MINIO_TEMPORARY_ID="$(part AccessKeyId)" SHUNT_MINIO_TEMPORARY_SECRET="$(part SecretAccessKey)" \
    SHUNT_MINIO_TEMPORARY_TOKEN="$(part SessionToken)" \
    blood test acceptance --tag minio
