#!/bin/sh
# Never source task data. Produce line|operation|field... records for read -r.
parse_tasks() {
    LC_ALL=C awk -v login_max="${LOGIN_NAME_LIMIT:-31}" '
    function trim(s) {
        sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s
    }
    function problem(message) {
        print "Line " NR ": " message > "/dev/stderr"; bad = 1; rowbad = 1
    }
    function name_ok(s) {
        return length(s) <= 31 && s ~ /^[a-z_][a-z0-9_-]*$/
    }
    function path_ok(s) {
        return s ~ /^\/[A-Za-z0-9_.\/-][A-Za-z0-9_.\/ -]*$/ &&
               s !~ /\/$/ && s !~ /\/\// &&
               s !~ /\/(\.|\.\.)(\/|$)/
    }
    function password_ok(s) {
        return length(s) >= 1 && length(s) <= 72 && s !~ /[:,]/
    }
    function leap(y) {
        return y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)
    }
    function month_days(y, m) {
        if (m == 2) return 28 + leap(y)
        return (m == 4 || m == 6 || m == 9 || m == 11) ? 30 : 31
    }
    function expiry_days(s,    y, m, d, j, result) {
        if (s == "-") return 0
        if (s !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/) return -1
        y = substr(s, 1, 4)+0; m = substr(s, 6, 2)+0; d = substr(s, 9, 2)+0
        if (y < 1970 || m < 1 || m > 12 || d < 1 || d > month_days(y, m)) return -1
        result = d - 1
        for (j = 1970; j < y; j++) result += 365 + leap(j)
        for (j = 1; j < m; j++) result += month_days(y, j)
        # NetBSD reserves epoch 0 to mean no expiration.
        return result > 0 ? result : -1
    }
    function groups_ok(s,    n, g, j) {
        if (s == "" || s == "-") return 1
        n = split(s, g, /[,;]/)
        if (n > 16) return 0
        for (j = 1; j <= n; j++) if (!name_ok(trim(g[j]))) return 0
        return 1
    }
    function normalize_groups(s,    n, g, j, result) {
        if (s == "" || s == "-") return ""
        n = split(s, g, /[,;]/); result = ""
        for (j = 1; j <= n; j++) result = result (j > 1 ? "," : "") trim(g[j])
        return result
    }
    {
        gsub(/\r/, "")
        if (NR == 1) sub(/^\357\273\277/, "")
        line = trim($0)
        if (line == "" || line ~ /^#/) next
        rowbad = 0
        if (line ~ /[[:cntrl:]|"]/) {
            problem("control characters, pipes and CSV quotes are unsupported"); next
        }
        separator = index(line, ":") ? ":" : ","
        n = split(line, a, separator)
        for (i = 1; i <= n; i++) a[i] = trim(a[i])
        op = toupper(a[1]); a[1] = op
        expected = 0
        if (op == "GROUP_ADD") expected = 3
        else if (op == "GROUP_DEL") expected = 2
        else if (op == "USER_ADD" || op == "USER_PROVISION") expected = 7
        else if (op == "USER_MOD") expected = 4
        else if (op == "USER_DEL") expected = (n == 4 ? 4 : 3)
        else if (op == "DIR_PERM") expected = 5
        else { problem("unknown operation"); next }
        if (n != expected) { problem("wrong field count for " op); next }
        if (op != "DIR_PERM" && !name_ok(a[2])) problem("invalid account/group name")
        if (op == "GROUP_ADD") {
            if (a[3] == "-") a[3] = ""
            if (a[3] != "" && (a[3] !~ /^[0-9]+$/ || a[3]+0 < 1 || a[3]+0 > 2147483647))
                problem("GID must be 1..2147483647, empty, or -")
            if (a[3] != "") a[3] = sprintf("%.0f", a[3]+0)
        } else if (op == "USER_ADD" || op == "USER_PROVISION") {
            if (length(a[2]) > login_max) problem("username exceeds the platform limit of " login_max " bytes")
            if (op == "USER_ADD" && !password_ok(a[3])) problem("password must have 1..72 bytes without colon/comma")
            if (op == "USER_PROVISION" && (a[3] == "" || length(a[3]) > 128 || a[3] ~ /,/))
                problem("full name must have 1..128 bytes without comma")
            if (!name_ok(a[4]) || !groups_ok(a[5])) problem("invalid primary/secondary groups")
            a[5] = normalize_groups(a[5])
            if (!path_ok(a[6]) || !path_ok(a[7])) problem("invalid absolute home/shell path")
            if (a[6] ~ / /) problem("home paths cannot contain spaces for NetBSD portability")
        } else if (op == "USER_MOD") {
            a[3] = toupper(a[3])
            if (a[3] == "LOCK" || a[3] == "UNLOCK") {
                if (a[4] != "" && a[4] != "-") problem("LOCK/UNLOCK value must be empty or -")
                a[4] = "-"
            } else if (a[3] == "SHELL") {
                if (!path_ok(a[4])) problem("invalid shell path")
            } else if (a[3] == "ADD_GROUP" || a[3] == "REMOVE_GROUP" || a[3] == "PRIMARY_GROUP") {
                if (!name_ok(a[4])) problem("invalid group name")
            } else if (a[3] == "EXPIRE") {
                days = expiry_days(a[4])
                if (days < 0) problem("expiry must be a date YYYY-MM-DD after 1970-01-01, or -")
                a[++n] = days
            } else if (a[3] == "PASSWORD") {
                if (!password_ok(a[4])) problem("invalid replacement password")
            } else problem("unsupported USER_MOD action")
        } else if (op == "USER_DEL") {
            a[3] = tolower(a[3])
            if (a[3] != "yes" && a[3] != "no") problem("remove_home must be yes or no")
            if (n == 4 && (a[3] != "yes" || !path_ok(a[4])))
                problem("backup directory must be an absolute path and requires remove_home=yes")
        } else if (op == "DIR_PERM") {
            if (!path_ok(a[2])) problem("invalid directory path")
            if (!name_ok(a[3]) || !name_ok(a[4])) problem("invalid owner/group")
            if (a[5] !~ /^[0-7][0-7][0-7]$/ && a[5] !~ /^[0-7][0-7][0-7][0-7]$/)
                problem("mode must have three or four octal digits")
            a[5] = sprintf("%04d", a[5]+0)
        }
        if (!rowbad) {
            printf "%d", NR
            for (i = 1; i <= n; i++) printf "|%s", a[i]
            printf "\n"; records++
        }
    }
    END {
        if (!records && !bad) { print "No tasks found" > "/dev/stderr"; bad = 1 }
        if (bad) exit 1
    }' "$1"
}
