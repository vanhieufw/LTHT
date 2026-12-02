# Read an Excel CSV and emit line|username|full_name|class|role records.
BEGIN { if (!max_login) max_login=31 }

function problem(message) {
    print "Line " NR ": " message > "/dev/stderr"
    bad = row_bad = 1
}

function trim(value) {
    sub(/^ +/, "", value)
    sub(/ +$/, "", value)
    return value
}

function parse_csv(line, separator, fields,    cell, state, i, character, count) {
    count = 1
    for (i = 1; i <= length(line); i++) {
        character = substr(line, i, 1)
        if (state == "quoted") {
            if (character != "\"") {
                cell = cell character
            } else if (substr(line, i + 1, 1) == "\"") {
                cell = cell character
                i++
            } else {
                state = "closed"
            }
        } else if (character == separator) {
            fields[count++] = trim(cell)
            state = cell = ""
        } else if (state == "closed") {
            if (character != " ") return 0
        } else if (character == "\"") {
            if (state == "bare") return 0
            state = "quoted"
        } else {
            cell = cell character
            if (character != " ") state = "bare"
        }
    }
    if (state == "quoted") return 0
    fields[count] = trim(cell)
    return count
}

function header_ok(line, separator,    fields) {
    return parse_csv(line, separator, fields) == 4 &&
           tolower(fields[1]) == "username" && tolower(fields[2]) == "full_name" &&
           tolower(fields[3]) == "class" && tolower(fields[4]) == "role"
}

function name_ok(value) {
    return length(value) <= 31 && value ~ /^[a-z_][a-z0-9_-]*$/
}

function privileged_group(value) {
    return value == "root" || value == "wheel" || value == "sudo"
}

{
    line = $0
    if (NR == 1) sub(/^\357\273\277/, "", line)
    sub(/\r$/, "", line)
    if (line ~ /^ *$/) next
    row_bad = 0
    if (line ~ /[[:cntrl:]]/) {
        problem("control characters are unsupported")
        next
    }
    if (separator == "") {
        if (header_ok(line, ",")) separator = ","
        else if (header_ok(line, ";")) separator = ";"
        else {
            problem("expected the CSV header username,full_name,class,role")
            exit 1
        }
        next
    }

    count = parse_csv(line, separator, fields)
    if (count != 4) {
        if (!count) problem("malformed CSV quotes or a value spans multiple lines")
        else problem("expected four CSV fields")
        next
    }

    username = fields[1]
    full_name = fields[2]
    class = fields[3]
    role = fields[4] == "-" ? "" : fields[4]

    if (length(username) > max_login) problem("username exceeds the platform limit of " max_login " bytes")
    else if (!name_ok(username)) problem("invalid username")
    else if (username == "root") problem("reserved username 'root'")
    else if (username in first_line) {
        problem("duplicate username '" username "' (first seen on line " first_line[username] ")")
    } else first_line[username] = NR

    if (length(full_name) < 1 || length(full_name) > 128 || full_name ~ /[:,|"]/) {
        problem("full_name must have 1..128 bytes without a colon, comma, pipe or double quote")
    }
    if (!name_ok(class)) problem("invalid class group")
    else if (privileged_group(class)) problem("reserved class group '" class "'")
    if (role != "") {
        if (!name_ok(role)) problem("invalid role group")
        else if (privileged_group(role)) problem("reserved role group '" role "'")
    }
    if (!row_bad) {
        printf "%d|%s|%s|%s|%s\n", NR, username, full_name, class, role
        records++
    }
}

END {
    if (!bad && !records) {
        print (separator == "" ? "Missing CSV header" : "No roster rows found") > "/dev/stderr"
        bad = 1
    }
    if (bad) exit 1
}
