#!/bin/sh
# Tests how the scripts for real services ask for keys and keep them. They find only the programs of a temporary
# folder, where the keyring, the network and the tests are fakes, so no real key and no real service is reached.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
box=$(mktemp -d)
trap 'rm -rf "$box"' EXIT
mkdir "$box/bin" "$box/ring" "$box/tmp"
for tool in sh cat dirname grep mktemp od paste rm sed seq stty tail tr; do ln -s "$(command -v "$tool")" "$box/bin/$tool"; done

fake() { { printf '#!/bin/sh\necho "%s $*" >>"%s/calls"\n' "$1" "$box"; cat; } >"$box/bin/$1"; chmod +x "$box/bin/$1"; }
fake secret-tool <<END
[ ! -e "$box/locked" ] || exit 1
for name; do :; done
case \$1 in
    store) cat >"$box/ring/\$name" ;;
    lookup) cat "$box/ring/\$name" 2>/dev/null ;;
esac
END
# The status of the first address that a line of `answers` is part of, and what follows it as the answer.
fake curl <<END
key=\$(cat)
for address; do :; done
while read -r part status text; do
    case "\$address \$key" in *"\$part"*) break ;; esac
done <"$box/answers"
case " \$* " in *" --write-out "*) printf '%s\n%s' "\$text" "\$status" | { case " \$* " in *" --output "*) tail -n 1 ;; *) cat ;; esac; } ;; esac
[ "\$status" != 000 ]
END
fake uvx <<END
case "\$*" in *"tag list"*) echo v1 ;; esac
END
fake blood <<END
echo "secret \${SHUNT_S3_SECRET-}\${SHUNT_HF_TOKEN-}\${SHUNT_HF_S3_SECRET-} other \${SHUNT_HF_OTHER-} service \${SHUNT_S3_SERVICE-none}" | sed 's/SECRET/right/g' >>"$box/calls"
END

failed=0
# try [-x] SCRIPT [NAME] runs it with the lines of the standard input as answers.
try() {
    trace=
    [ "$1" != -x ] || { trace=-x; shift; }
    script=$1
    shift
    : >"$box/calls"
    code=0
    env -i PATH="$box/bin" HOME="$box" TMPDIR="$box/tmp" DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent \
        sh $trace "$here/$script" "$@" >"$box/out" 2>&1 || code=$?
    ! grep -rq SECRET "$box/out" "$box/calls" "$box/tmp" || problem "a secret was shown, given as an argument or left in a file"
}
problem() {
    echo "$case: $1" >&2
    sed 's/^/    /' "$box/out" "$box/calls" >&2
    failed=1
}
says() { grep -qF -- "$1" "$box/out" || problem "does not say: $1"; }
silent() { ! grep -qF -- "$1" "$box/out" || problem "says: $1"; }
calls() { grep -qF -- "$1" "$box/calls" || problem "does not call: $1"; }
ends() { [ "$code" = "$1" ] || problem "ended with $code, not $1"; }
rings() { [ "$(ls "$box/ring" | tr '\n' ' ')" = "$1" ] || problem "the keyring holds: $(ls "$box/ring")"; }
# amazon SECRET [NAME] runs s3.sh with the answers for a bucket at Amazon, which has no address.
amazon() {
    try s3.sh ${2-} <<END

eu-west-3
bucket
ID
$1
END
}
answers() { printf '%s\n' "$@" >"$box/answers"; }

answers 'bucket 200'
case="the first run asks and saves"
try s3.sh scaleway <<END
https://s3.test/
fr-par
bucket
ID
SECRET-1
END
ends 0; says "Saved in your keyring as s3-scaleway"; calls "secret right-1 other  service https://s3.test"; rings "s3-scaleway "

case="the second run asks nothing"
try s3.sh scaleway </dev/null
ends 0; silent "Region"; calls "secret right-1 other  service https://s3.test"

case="another name has its own key, and Amazon has no address"
amazon SECRET-2
ends 0; rings "s3 s3-scaleway "
try s3.sh </dev/null
ends 0; silent "Region"; calls "secret right-2 other  service "; calls "https://s3.eu-west-3.amazonaws.com/bucket"
try s3.sh scaleway </dev/null
calls "secret right-1 other"

case="sh -x shows no key"
try -x s3.sh </dev/null
ends 0

case="a saved key is refused"
answers 'bucket 403'
try s3.sh </dev/null
ends 1; says "was refused, with status 403"; says "secret-tool clear application shunt-tests service s3"; rings "s3 s3-scaleway "
! grep -q '^blood' "$box/calls" || problem "the test ran"

case="a mistyped key is not saved"
amazon SECRET-3 new
ends 1; says "was refused"; silent "secret-tool clear"; rings "s3 s3-scaleway "

case="there is no answer"
answers 'bucket 000'
try s3.sh </dev/null
ends 1; says "No answer"; silent "secret-tool clear"
answers 'bucket 503'
try s3.sh </dev/null
ends 1; says "has trouble"; silent "secret-tool clear"

answers 'bucket 200'
case="the keyring is locked"
: >"$box/locked"
amazon SECRET-4
ends 0; says "the next run asks again"; calls "secret right-4"
rm "$box/locked"

case="there is no keyring"
mv "$box/bin/secret-tool" "$box/secret-tool"
amazon SECRET-5
ends 0; says "the next run asks again"; calls "secret right-5"
mv "$box/secret-tool" "$box/bin/secret-tool"

hub() {
    try hugging_face.sh <<END
me
SECRET-6
SECRET-7
END
}
case="a token for the whole account is not saved"
answers 'whoami-v2 200 {"auth":{"accessToken":{"role":"write"}}}'
hub
ends 1; says "reaches your whole account"; says "repos=dataset:me/shunt-check"; rings "s3 s3-scaleway "

case="a dataset that everyone can read is not used"
answers 'whoami-v2 200 {"auth":{"accessToken":{"role":"fineGrained"}}}' \
    'datasets/me/shunt-check 200 {"private":false}'
hub
ends 1; says "must be private"; rings "s3 s3-scaleway "

case="both tokens for Hugging Face are saved"
answers 'whoami-v2 200 {"auth":{"accessToken":{"role":"fineGrained"}}}' \
    'datasets/me/shunt-check 200 {"private":true}'
hub
ends 0; calls "secret right-6 other right-7"; calls "delete-files --type dataset me/shunt-check *"; rings "hugging-face s3 s3-scaleway "

case="the saved token without permissions no longer works"
sed -i 's/SECRET-7/SECRET-dead/' "$box/ring/hugging-face"
answers 'SECRET-dead 401' \
    'whoami-v2 200 {"auth":{"accessToken":{"role":"fineGrained"}}}' \
    'datasets/me/shunt-check 200 {"private":true}'
try hugging_face.sh </dev/null
ends 1; says "The token without permissions was refused"; says "service hugging-face"
! grep -q '^uvx' "$box/calls" || problem "the dataset was emptied"

case="the keys for Hugging Face's S3 service are saved"
answers 'https://me.s3.hf.co/shunt-check 200'
try hugging_face_s3.sh <<END
me
ID
SECRET-8
END
ends 0; calls "secret right-8"; rings "hugging-face hugging-face-s3 s3 s3-scaleway "
[ "$(grep -c 'DELETE https://me.s3.hf.co/shunt-check/in/' "$box/calls")" = 4 ] || problem "the four files were not deleted before the test"

[ "$failed" = 0 ] && echo "The scripts for real services keep keys as they should"
exit "$failed"
