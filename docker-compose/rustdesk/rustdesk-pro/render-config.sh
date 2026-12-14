#!/bin/sh
# Render the configuration consumed from /app/data while preserving existing settings.
set -eu
: "${RUSTDESK_SIGN_KEY?missing RUSTDESK_SIGN_KEY}"
: "${RUSTDESK_SMTP_USERNAME?missing RUSTDESK_SMTP_USERNAME}"
: "${RUSTDESK_SMTP_PASSWORD?missing RUSTDESK_SMTP_PASSWORD}"
mkdir -p /app/data
source=/app/server.template.yaml
if [ -f /app/data/server.yaml ]; then source=/app/data/server.yaml; fi
tmp=$(mktemp /app/data/.server.yaml.XXXXXX)
trap 'rm -f "$tmp"' EXIT HUP INT TERM
awk '
function json_string(s, out, i, c) {
    out = "\""
    for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (c == "\\") out = out "\\\\"
        else if (c == "\"") out = out "\\\""
        else if (c in control) out = out control[c]
        else out = out c
    }
    return out "\""
}
function print_smtp_template(i, line) {
    print "smtpConfig:"
    for (i = 1; i <= smtp_lines; i++) {
        line = smtp_template[i]
        if (line ~ /^[ \t]+username[ \t]*:/) {
            match(line, /^[ \t]+/)
            line = substr(line, 1, RLENGTH) "username: " json_string(ENVIRON["RUSTDESK_SMTP_USERNAME"])
            user++
        } else if (line ~ /^[ \t]+password[ \t]*:/) {
            match(line, /^[ \t]+/)
            line = substr(line, 1, RLENGTH) "password: " json_string(ENVIRON["RUSTDESK_SMTP_PASSWORD"])
            pass++
        }
        print line
    }
}
BEGIN {
    for (i = 1; i < 32; i++) control[sprintf("%c", i)] = sprintf("\\u%04x", i)
}
FNR == NR {
    if (/^smtpConfig:/) { in_template_smtp = 1; next }
    if (in_template_smtp && /^[^ \t#]/) in_template_smtp = 0
    if (in_template_smtp) smtp_template[++smtp_lines] = $0
    next
}
/^signKey:/ { print "signKey: " json_string(ENVIRON["RUSTDESK_SIGN_KEY"]); sign++; next }
/^[^ \t#]/ { in_smtp = ($0 ~ /^smtpConfig:/) }
/^smtpConfig:[ \t]*(null|~|[{][}])[ \t]*(#.*)?$/ {
    smtp++; in_smtp = 0; print_smtp_template(); next
}
/^smtpConfig:/ { smtp++ }
in_smtp && /^[ \t]+username[ \t]*:/ {
    match($0, /^[ \t]+/)
    print substr($0, 1, RLENGTH) "username: " json_string(ENVIRON["RUSTDESK_SMTP_USERNAME"])
    user++; next
}
in_smtp && /^[ \t]+password[ \t]*:/ {
    match($0, /^[ \t]+/)
    print substr($0, 1, RLENGTH) "password: " json_string(ENVIRON["RUSTDESK_SMTP_PASSWORD"])
    pass++; next
}
{ print }
END {
    if (smtp == 0) { print_smtp_template(); smtp++ }
    if (sign != 1 || smtp != 1 || user != 1 || pass != 1) exit 1
}
' /app/server.template.yaml "$source" > "$tmp"
mv -f "$tmp" /app/data/server.yaml
trap - EXIT HUP INT TERM
exec sh /app/start.sh
