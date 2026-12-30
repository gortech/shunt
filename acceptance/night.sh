#!/bin/sh
# Tries random stories with new numbers at one fake service, for about this many minutes:
#
#     acceptance/night.sh s3 5        # or google, hub or site
#
# It stops at the first story that breaks a rule. The message has the number, and the command that repeats it.
set -eu
trap 'exit 1' HUP INT TERM

[ $# -eq 2 ] || { echo "Usage: acceptance/night.sh s3|google|hub|site MINUTES" >&2; exit 2; }
case $1 in s3 | google | hub | site) ;; *) echo "There is no fake service called $1" >&2; exit 2 ;; esac
cd "$(dirname "$0")/.."

# Seconds since 1970 as the first number, so that every start has others. There is room for 1,000 in each second.
first=$(($(date +%s) * 1000))
end=$(($(date +%s) + $2 * 60))
group=2000
tried=0
while [ "$(date +%s)" -lt "$end" ]; do
    blood test "acceptance.a random story at $1 breaks no rule" --seeds "$((first + tried)):$group"
    tried=$((tried + group))
done
echo "$tried stories at $1 broke no rule, from number $first on"
