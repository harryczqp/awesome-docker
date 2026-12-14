#!/bin/sh
# Render the former /app/server.yaml mount without putting credentials in Git.
set -eu
: "${RUSTDESK_SIGN_KEY?missing RUSTDESK_SIGN_KEY}"
: "${RUSTDESK_SMTP_USERNAME?missing RUSTDESK_SMTP_USERNAME}"
: "${RUSTDESK_SMTP_PASSWORD?missing RUSTDESK_SMTP_PASSWORD}"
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
BEGIN {
    for (i = 1; i < 32; i++) control[sprintf("%c", i)] = sprintf("\\u%04x", i)
}
/^signKey:/ { print "signKey: " json_string(ENVIRON["RUSTDESK_SIGN_KEY"]); sign++; next }
/^[^ \t#]/ { in_smtp = ($0 ~ /^smtpConfig:/) }
in_smtp && /^  username:/ { print "  username: " json_string(ENVIRON["RUSTDESK_SMTP_USERNAME"]); user++; next }
in_smtp && /^  password:/ { print "  password: " json_string(ENVIRON["RUSTDESK_SMTP_PASSWORD"]); pass++; next }
{ print }
END { if (sign != 1 || user != 1 || pass != 1) exit 1 }
' /app/server.template.yaml > /app/server.yaml
exec sh /app/start.sh
