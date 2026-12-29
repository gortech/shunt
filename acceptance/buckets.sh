# floci.sh and minio.sh load this. It says what each user of the test buckets may do, and runs the tests with them.

policy() { printf '{"Version":"2012-10-17","Statement":[%s]}' "$1"; }
allow() { printf '{"Effect":"%s","Action":[%s],"Resource":[%s]}' "${3:-Allow}" "$1" "$2"; }
part() { printf '%s' "$keys" | tr -d '\n' | sed "s:.*<$1>\(.*\)</$1>.*:\1:"; }

whole='"s3:GetObject","s3:ListBucket","s3:PutObject","s3:DeleteObject"'
written='"arn:aws:s3:::written","arn:aws:s3:::written/*"'
reads="$(allow '"s3:GetObject","s3:ListBucket"' '"arn:aws:s3:::*"'),$(allow '"s3:GetObject"' '"arn:aws:s3:::guarded/denied.txt"' Deny)"
writes=$(allow "$whole,\"s3:ListMultipartUploadParts\",\"s3:AbortMultipartUpload\"" "$written")
# This one may not look at the parts of an upload.
writes_whole=$(allow "$whole" "$written")
drops=$(allow '"s3:PutObject"' '"arn:aws:s3:::dropbox/*"')

# Runs the tests on the server $1. $reader, $writer, $plain and $blind are keys as ID:SECRET, $keys is the answer with
# the temporary ones.
test_buckets() {
    SHUNT_BUCKET_SERVER="$1" SHUNT_BUCKET_SERVICE="$service" SHUNT_BUCKET_ID="${reader%%:*}" SHUNT_BUCKET_SECRET="${reader#*:}" \
        SHUNT_BUCKET_TEMPORARY_ID="$(part AccessKeyId)" SHUNT_BUCKET_TEMPORARY_SECRET="$(part SecretAccessKey)" \
        SHUNT_BUCKET_TEMPORARY_TOKEN="$(part SessionToken)" \
        SHUNT_BUCKET_WRITER_ID="${writer%%:*}" SHUNT_BUCKET_WRITER_SECRET="${writer#*:}" \
        SHUNT_BUCKET_PLAIN_ID="${plain%%:*}" SHUNT_BUCKET_PLAIN_SECRET="${plain#*:}" \
        SHUNT_BUCKET_BLIND_ID="${blind%%:*}" SHUNT_BUCKET_BLIND_SECRET="${blind#*:}" \
        BLOOD_NO_VERDICT_CACHE=1 blood test acceptance --tag bucket
}
