#!/bin/sh
# Runs the tests for private buckets against MinIO, which deletes without looking at the version of a file. It runs
# in a container that is removed again.
# Needs Docker and curl. Every key here works only in that container.
set -eu
. "$(dirname "$0")/buckets.sh"

name="shunt-minio-$$"
# Ctrl+C must not stop this, so Docker runs apart from the terminal.
trap 'trap "" HUP INT TERM; setsid --wait docker rm --force --volumes "$name" >/dev/null 2>&1 || true' EXIT
# Docker may still be making something when its command is stopped.
trap 'sleep 1; exit 1' HUP INT TERM

docker run --detach --name "$name" --publish 127.0.0.1::9000 \
    --env MINIO_ROOT_USER=owner --env MINIO_ROOT_PASSWORD=owner-secret \
    --env MC_HOST_it=http://owner:owner-secret@127.0.0.1:9000 \
    pgsty/minio:RELEASE.2026-08-04T00-00-00Z@sha256:b6bfe7239bfc83fb90d31612d9704d86039dd714f7904b3f1ad68f211e602372 server /data >/dev/null
service="http://$(docker port "$name" 9000/tcp)"
curl --silent --fail --output /dev/null --retry 30 --retry-delay 1 --retry-all-errors "$service/minio/health/ready"

mc() { docker exec --interactive "$name" mc --quiet "$@" >/dev/null; }
# user NAME STATEMENTS prints the key as ID:SECRET.
user() {
    mc admin user add it "$1" "$1-secret"
    policy "$2" | mc admin policy create it "$1" /dev/stdin
    mc admin policy attach it "$1" --user "$1"
    echo "$1:$1-secret"
}

# The tests put their own files here, without keys.
mc mb it/files
mc anonymous set upload it/files
mc mb it/guarded
printf 'for readers' | mc pipe it/guarded/open.txt
printf 'for nobody' | mc pipe it/guarded/denied.txt
# Anyone may read and write here, so that the tests can look at what shunt has done.
mc mb it/written
mc anonymous set public it/written
mc mb it/dropbox
printf 'there already' | mc pipe it/dropbox/old.txt

reader=$(user reader "$reads")
writer=$(user writer "$writes")
plain=$(user plain "$writes_whole")
blind=$(user blind "$drops")
keys=$(curl --silent --show-error --fail --aws-sigv4 aws:amz:us-east-1:sts --user reader:reader-secret \
    --data 'Action=AssumeRole&Version=2011-06-15&DurationSeconds=900' "$service/")

cd "$(dirname "$0")/.."
test_buckets minio
