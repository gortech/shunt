#!/bin/sh
# Checks the last commit as another project gets it: from Git, and with only the permissions that the
# packages declare. Checking them in this workspace does not show a permission that is missing.
set -eu

repo=$(cd "$(dirname "$0")/.." && pwd)
rev=$(git -C "$repo" rev-parse HEAD)
project=$(mktemp -d)
trap 'rm -rf "$project"' EXIT
trap 'exit 1' INT TERM

web='[.Clock, .Fs, .Net, .Process, .Random, .Scheduler]'
cat >"$project/package.blood" <<PACKAGE
Package {
    name: "query"
    entry: "query.main"
    caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler, .Stdio]
    deps: [
        Dep { name: "shunt", source: .Git { url: "file://$repo", rev: "$rev", path: "shunt" }, caps: [.Clock, .Fs, .Scheduler] }
        Dep { name: "shunt.https", source: .Git { url: "file://$repo", rev: "$rev", path: "shunt/https" }, caps: $web }
        Dep { name: "shunt.s3", source: .Git { url: "file://$repo", rev: "$rev", path: "shunt/s3" }, caps: $web }
        Dep { name: "shunt.gcs", source: .Git { url: "file://$repo", rev: "$rev", path: "shunt/gcs" }, caps: $web }
        Dep { name: "shunt.hf", source: .Git { url: "file://$repo", rev: "$rev", path: "shunt/hf" }, caps: $web }
        Dep { name: "http", source: .Blood, caps: $web }
        Dep { name: "tls", source: .Blood, caps: [.Fs] }
        Dep { name: "bsqlite", source: .Blood, caps: [.Clock, .Fs, .Random, .Stdio] }
    ]
    grants: [
        Grant { source: .Blood, via: ["http", "schedule"], caps: [.Clock] }
        Grant { source: .Blood, via: ["http", "tls.io"], caps: [.Fs, .Net] }
    ]
}
PACKAGE
cp "$repo/examples/query/main.blood" "$project/"

# Without a workspace, Blood would use the default version of this computer.
BLOOD_TOOLCHAIN=$(sed -n 's/.*toolchain: "\(.*\)".*/\1/p' "$repo/workspace.blood")
export BLOOD_TOOLCHAIN BLOOD_PKG_ALLOW_LOCAL=1
cd "$project"
blood pkg lock
blood check
