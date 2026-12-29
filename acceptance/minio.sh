#!/bin/sh
# Runs the tests for private buckets against MinIO, which deletes without looking at the version of a file. It runs
# in a container that is removed again.
# Needs Docker and curl. Every key here works only in that container.
set -eu

name="shunt-minio-$$"
trap 'docker rm --force --volumes "$name" >/dev/null 2>&1 || true' EXIT
trap 'exit 1' HUP INT TERM

docker run --detach --name "$name" --publish 127.0.0.1::9000 \
    --env MINIO_ROOT_USER=owner --env MINIO_ROOT_PASSWORD=owner-secret \
    --env MC_HOST_it=http://owner:owner-secret@127.0.0.1:9000 \
    pgsty/minio:RELEASE.2026-08-04T00-00-00Z@sha256:b6bfe7239bfc83fb90d31612d9704d86039dd714f7904b3f1ad68f211e602372 server /data >/dev/null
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
SHUNT_BUCKET_SERVER=minio SHUNT_BUCKET_SERVICE="$service" SHUNT_BUCKET_ID=reader SHUNT_BUCKET_SECRET=reader-secret \
    SHUNT_BUCKET_TEMPORARY_ID="$(part AccessKeyId)" SHUNT_BUCKET_TEMPORARY_SECRET="$(part SecretAccessKey)" \
    SHUNT_BUCKET_TEMPORARY_TOKEN="$(part SessionToken)" \
    SHUNT_BUCKET_WRITER_ID=writer SHUNT_BUCKET_WRITER_SECRET=writer-secret \
    SHUNT_BUCKET_PLAIN_ID=plain SHUNT_BUCKET_PLAIN_SECRET=plain-secret \
    SHUNT_BUCKET_BLIND_ID=blind SHUNT_BUCKET_BLIND_SECRET=blind-secret \
    BLOOD_NO_VERDICT_CACHE=1 blood test acceptance --tag bucket
