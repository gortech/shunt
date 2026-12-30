#!/bin/sh
# Runs the tests that need private Google buckets, with every kind of login. It makes three buckets, an
# account and a small machine in your project, and removes them again. This costs a few cents.
#
# Once, with gcloud installed (https://cloud.google.com/sdk/docs/install) and a billing account:
#
#     gcloud auth login
#     gcloud auth application-default login
#     gcloud projects create MY-PROJECT
#     gcloud billing projects link MY-PROJECT --billing-account=ACCOUNT-ID    # see: gcloud billing accounts list
#
# Then:                      acceptance/google.sh MY-PROJECT
# When you are done with it: gcloud projects delete MY-PROJECT
#
# The machine tries the last commit. Many organizations forbid key files; the script then tries the other logins.
set -eu

project=${1:?"usage: acceptance/google.sh PROJECT"}
user_login=${CLOUDSDK_CONFIG:-$HOME/.config/gcloud}/application_default_credentials.json
[ -r "$user_login" ] || { echo "Run this first: gcloud auth application-default login" >&2; exit 1; }

repo=$(cd "$(dirname "$0")/.." && pwd)
name=shunt-check-$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')
account=$name@$project.iam.gserviceaccount.com
zone=us-central1-a
work=$(mktemp -d)

cloud() { gcloud --quiet --project="$project" "$@"; }

undo=:
# Notes how to remove something before it is made, so that nothing half made is forgotten.
later() { undo="$1 || echo \"Could not remove this, please check: $2\" >&2
$undo"; }
clean() {
    trap - EXIT
    echo "Removing everything again"
    eval "$undo"
    rm -rf "$work"
}
trap clean EXIT
trap 'exit 1' HUP INT TERM

# Something new at Google is not known everywhere at once.
wait_until() {
    echo "Waiting until $1"
    shift
    tries=0
    until "$@" >/dev/null 2>"$work/why"; do
        tries=$((tries + 1))
        [ "$tries" -lt 60 ] || { echo "Gave up after 10 minutes:" >&2; cat "$work/why" >&2; exit 1; }
        sleep 10
    done
}

cloud services enable storage.googleapis.com iam.googleapis.com iamcredentials.googleapis.com compute.googleapis.com

for bucket in "$name-files" "$name-closed" "$name-plain"; do
    later "cloud storage rm --recursive gs://$bucket" "bucket $bucket"
    cloud storage buckets create "gs://$bucket" --location=us-central1 --uniform-bucket-level-access \
        --public-access-prevention --soft-delete-duration=0
    printf 'for readers' | cloud storage cp - "gs://$bucket/readers.txt"
done
cloud storage buckets update "gs://$name-files" --versioning

later "cloud iam service-accounts delete $account" "account $account"
cloud iam service-accounts create "$name"
# The account may write as well, so that only its token can be what forbids that.
wait_until "the bucket knows the account" cloud storage buckets add-iam-policy-binding "gs://$name-files" \
    --member="serviceAccount:$account" --role=roles/storage.objectAdmin
# Without old versions, because one of the questions is what Google says when a version is gone.
wait_until "the second bucket knows the account" cloud storage buckets add-iam-policy-binding "gs://$name-plain" \
    --member="serviceAccount:$account" --role=roles/storage.objectAdmin
printf 'with details' | cloud storage cp - "gs://$name-plain/questions/details" --content-type=image/png \
    --cache-control=max-age=60 --custom-metadata='note=two  spaces'
# Lets you act as the account, also where it can have no key.
cloud iam service-accounts add-iam-policy-binding "$account" \
    --member="user:$(gcloud config get-value account 2>/dev/null)" --role=roles/iam.serviceAccountTokenCreator >/dev/null
as_account() { gcloud --quiet --impersonate-service-account="$account" "$@"; }
wait_until "the account may read" as_account storage cat "gs://$name-files/readers.txt"
wait_until "the account may read the second bucket" as_account storage cat "gs://$name-plain/questions/details"

key=$work/key.json
skipped=
# Some of Google's servers know a new key later than others. Each of these is a new sign-in.
key_works() {
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        CLOUDSDK_CONFIG="$work/gcloud" gcloud --quiet auth activate-service-account --key-file="$key" || return 1
    done
}
if cloud iam service-accounts keys create "$key" --iam-account="$account" 2>"$work/why"; then
    wait_until "the new key works everywhere" key_works
else
    cat "$work/why" >&2
    grep -q 'disableServiceAccountKeyCreation' "$work/why" || exit 1
    key=
    skipped=", but the key file was not tried: your organization forbids making one"
fi

cd "$repo"
failed=0
SHUNT_GOOGLE_FILES="$name-files" SHUNT_GOOGLE_CLOSED="$name-closed" SHUNT_GOOGLE_PLAIN="$name-plain" \
    SHUNT_GOOGLE_KEY="$key" SHUNT_GOOGLE_USER="$user_login" \
    SHUNT_GOOGLE_TOKEN="$(as_account auth print-access-token)" SHUNT_GOOGLE_OWNER="$(cloud auth print-access-token)" \
    blood test acceptance --tag google --show-output || failed=1

mkdir "$work/machine"
web='[.Clock, .Fs, .Net, .Process, .Random, .Scheduler]'
rev=$(git rev-parse HEAD)
cat >"$work/machine/package.blood" <<PACKAGE
Package {
    name: "read"
    entry: "read.main"
    caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler, .Stdio]
    deps: [
        Dep { name: "shunt", source: .Git { url: "file://$repo", rev: "$rev", path: "shunt" }, caps: [.Clock, .Fs, .Scheduler] }
        Dep { name: "shunt.https", source: .Git { url: "file://$repo", rev: "$rev", path: "shunt/https" }, caps: $web }
        Dep { name: "shunt.gcs", source: .Git { url: "file://$repo", rev: "$rev", path: "shunt/gcs" }, caps: $web }
        Dep { name: "http", source: .Blood, caps: $web }
        Dep { name: "tls", source: .Blood, caps: [.Fs] }
    ]
    grants: [
        Grant { source: .Blood, via: ["http", "schedule"], caps: [.Clock] }
        Grant { source: .Blood, via: ["http", "tls.io"], caps: [.Fs, .Net] }
    ]
}
PACKAGE
cat >"$work/machine/main.blood" <<PROGRAM
namespace read

fn main() fails { std.sys.IoError, shunt.Folder.Error } {
    let folder = shunt.Folder { path: "/data", source: "google", address: "gs://$name-files" }
    provide { std.sys.Host, std.tasks.PoolTasks, http.DnsLookup, tls.Unaudited, http.Client.Live } {
        provide { shunt.Folders([folder]), shunt.gcs.Source("google", shunt.gcs.Config { login: .Some(.Machine) }), shunt.Remote } {
            let text = std.sys.Fs.read_text("/data/readers.txt") catch { _ => "\${shunt.Control.last_causes(1)}" }
            std.sys.Stdio.write_out("\$text\n")?
        }
    }
}
PROGRAM
(cd "$work/machine" && export BLOOD_PKG_ALLOW_LOCAL=1 && blood pkg lock && blood build . --target x86_64-linux-gnu -o read)

later "cloud compute instances delete $name --zone=$zone" "machine $name"
# With its own keys for ssh, so that none stays in your project or in your home folder.
cloud compute instances create "$name" --zone="$zone" --machine-type=e2-micro \
    --image-family=ubuntu-2404-lts-amd64 --image-project=ubuntu-os-cloud \
    --service-account="$account" --scopes=https://www.googleapis.com/auth/devstorage.read_only \
    --metadata=block-project-ssh-keys=TRUE
wait_until "the machine answers" cloud compute scp --zone="$zone" --ssh-key-file="$work/ssh" "$work/machine/read" "$name:read"
said=$(cloud compute ssh "$name" --zone="$zone" --ssh-key-file="$work/ssh" --command=./read)
[ "$said" = "for readers" ] || { echo "On the machine: $said" >&2; exit 1; }
[ "$failed" = 0 ] || { echo "The Google machine works, but tests before it failed" >&2; exit 1; }
echo "Every login works$skipped"
