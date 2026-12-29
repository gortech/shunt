# The scripts for real services load this to ask for keys once and keep them in the keyring of the desktop.
# It shows no key, writes none to a file and gives none to a program as an argument.

# Otherwise `sh -x` would show them.
set +x

trap 'stty echo 2>/dev/null || true; exit 1' HUP INT TERM

# load ENTRY reads the saved values into $values, one per line, or fails if there are none.
load() {
    entry=$1
    saved=
    values=$(secret-tool lookup application shunt-tests service "$entry" 2>/dev/null) && [ -n "$values" ] && saved=yes
}
line() { printf '%s\n' "$values" | sed -n "${1}p"; }

# ask QUESTION [hidden|optional] adds the answer as a line to $values.
ask() {
    printf '%s: ' "$1" >&2
    [ "${2-}" != hidden ] || stty -echo 2>/dev/null || true
    IFS= read -r answer || true
    stty echo 2>/dev/null || true
    [ "${2-}" != hidden ] || echo >&2
    [ -n "$answer" ] || [ "${2-}" = optional ] || { echo "Nothing was given" >&2; exit 1; }
    values="$values$answer
"
}

# accepted STATUS WHAT stops unless the service answered with success. A key may be good if the service has trouble.
accepted() {
    case $1 in
        2??) return ;;
        401 | 403) echo "$2 was refused, with status $1" >&2 ;;
        000) echo "No answer, so $2 could not be checked" >&2; exit 1 ;;
        5??) echo "The service has trouble (status $1), so $2 could not be checked" >&2; exit 1 ;;
        *) echo "$2 could not be checked, the answer was status $1" >&2 ;;
    esac
    [ -z "$saved" ] || echo "To be asked again: secret-tool clear application shunt-tests service $entry" >&2
    exit 1
}

# Saves $values, once the service has accepted them.
keep() {
    [ -z "$saved" ] || return 0
    if printf '%s' "$values" | secret-tool store --label "shunt tests: $entry" application shunt-tests service "$entry" 2>/dev/null; then
        echo "Saved in your keyring as $entry"
    else
        echo "Could not save this in a keyring, so the next run asks again" >&2
    fi
}
