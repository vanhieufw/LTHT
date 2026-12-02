#!/bin/sh
# Internal helper. NetBSD usermod -G only adds memberships.
set -u
PATH=/usr/sbin:/usr/bin:/sbin:/bin
LC_ALL=C
export PATH LC_ALL
umask 077

if [ "$#" -ne 2 ] || [ "$(uname -s)" != NetBSD ] || [ "$(id -u)" != 0 ]; then exit 1; fi
if ! [ -f /etc/group ] || [ -L /etc/group ]; then exit 1; fi
HERE=$(CDPATH= cd -P "$(dirname "$0")" && pwd) || exit 1

# Run a child under the native path lock. Some NetBSD sh invocations close
# additional shell descriptors on exec, so flock's numeric-FD mode is avoided.
before=$(stat -f '%d:%i:%z:%m:%c' /etc/group) || exit 1
if ! flock -vn /etc/group /bin/sh -c '
    . "$1/common.sh" || exit 1
    before=$2
    group_stamp() { stat -f "%d:%i:%z:%m:%c" /etc/group; }
    [ ! -L /etc/group ] && [ "$(group_stamp)" = "$before" ] || exit 1
    replacement=$(mktemp /etc/group.ltht.XXXXXXXXXX) || exit 1
    trap "rm -f \"\$replacement\"" 0
    trap "exit 1" HUP INT TERM
    cp -p /etc/group "$replacement" &&
        filter_group_member "$3" "$4" < /etc/group > "$replacement" &&
        [ "$(group_stamp)" = "$before" ] && mv -f "$replacement" /etc/group
' sh "$HERE" "$before" "$1" "$2"; then
    printf '%s\n' 'Could not update the locked local group file.' >&2
    exit 1
fi
