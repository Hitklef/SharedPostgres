# Reading the "-- key: value" header of an application's file in apps/. Sourced by apply.sh and
# consumers.sh, so both always read a header the same way.

valid_app_name() {
  [[ "$1" =~ ^[a-z][a-z0-9_-]*$ ]]
}

# header <file> <key>: the value of the "-- key: value" line; nothing when the value is "-".
header() {
  awk -v prefix="-- $2:" '
    index($0, prefix) == 1 {
      value = substr($0, length(prefix) + 1)
      gsub(/^[ \t]+|[ \t\r]+$/, "", value)
      if (value != "-") print value
      exit
    }' "$1"
}

# header_declared <file> <key>: true when the file has exactly one such line and it has a value.
# A missing line is a mistake, never a way to say "none": "none" is written "-".
header_declared() {
  [ "$(grep -c "^-- $2:" "$1")" = 1 ] && grep -q "^-- $2:[[:space:]]*[^[:space:]]" "$1"
}
