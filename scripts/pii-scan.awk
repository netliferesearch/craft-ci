# Reads a SQL dump on stdin and prints "<table>\t<emails>\t<phones>" for every table with matches.
# Never prints a matched value. Only INSERT lines are read, and only text inside quoted SQL values is examined. POSIX awk only.
# Allow-list: addresses at example.com, example.test, netlife.no, netlife.com, feed.no (and subdomains), which
# covers scripts/scrub.sql's replacement user<id>@example.test. scrub.sql's other replacement,
# scrubbed-<id> for GraphQL tokens, holds no address or number.

function allowed(addr,    d) {
  d = tolower(substr(addr, index(addr, "@") + 1))
  return (d == "example.com" || d == "example.test" || d == "netlife.no" || d == "netlife.com" || d == "feed.no" \
    || d ~ /\.example\.com$/ || d ~ /\.example\.test$/ || d ~ /\.netlife\.no$/ || d ~ /\.netlife\.com$/ || d ~ /\.feed\.no$/)
}

# Examines one quoted value: adds to e (e-mails) and p (phones).
function scan(s,    pre, post, rest, addr) {
  # Craft uids and other UUID-shaped values are identifiers, never personal data.
  if (length(s) == 36 && s ~ /^[0-9A-Fa-f]+-[0-9A-Fa-f]+-[0-9A-Fa-f]+-[0-9A-Fa-f]+-[0-9A-Fa-f]+$/) return
  rest = s
  while (match(rest, /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z][A-Za-z]+/)) {
    addr = substr(rest, RSTART, RLENGTH)
    if (!allowed(addr)) e++
    rest = substr(rest, 1, RSTART - 1) " " substr(rest, RSTART + RLENGTH)
  }
  # Norwegian numbers: optional +47, then 4 or 9 and seven more digits, with optional spaces. Not part of a longer digit run.
  while (match(rest, /(\+47 ?)?[49][0-9][0-9] ?[0-9][0-9] ?[0-9][0-9][0-9]/)) {
    pre = (RSTART > 1) ? substr(rest, RSTART - 1, 1) : ""
    post = substr(rest, RSTART + RLENGTH, 1)
    if (pre !~ /[0-9A-Za-z-]/ && post !~ /[0-9A-Za-z-]/) p++
    rest = substr(rest, 1, RSTART - 1) " " substr(rest, RSTART + RLENGTH)
  }
}

{
  line = $0
  if (line ~ /^CREATE TABLE/) { table = ""; next }
  if (line !~ /^INSERT INTO /) next
  if (match(line, /INSERT INTO `[^`]+`/)) {
    table = substr(line, RSTART + 13, RLENGTH - 14)
    if (!(table in seen)) { seen[table] = 1; order[++n] = table }
  }
  if (table == "") next
  e = 0; p = 0
  np = split(line, parts, "'")
  inq = 0; cur = ""
  for (i = 1; i <= np; i++) {
    if (inq) {
      cur = cur parts[i]
      # A part ending in an odd number of backslashes means the quote was escaped: still inside the value.
      m = match(parts[i], /\\+$/)
      if (m && (RLENGTH % 2) == 1 && i < np) { cur = cur "'"; continue }
      scan(cur); cur = ""; inq = 0
    } else {
      inq = 1
    }
  }
  if (inq && cur != "") scan(cur)
  em[table] += e; ph[table] += p
}

END {
  for (i = 1; i <= n; i++) {
    t = order[i]
    if (em[t] + ph[t] > 0) printf "%s\t%d\t%d\n", t, em[t], ph[t]
  }
}
