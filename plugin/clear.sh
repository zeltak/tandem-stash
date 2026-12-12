#!/bin/bash
# Takes everything off shelf $1, or off all shelves without one or with
# "all" (the files stay), through the Tandem that runs this plugin.
[ "$1" = all ] && shift
# A message for Tandem as one line of JSON, whatever the text holds.
json_message() {
    local m=${1//\\/\\\\}
    m=${m//\"/\\\"}
    m=${m//$'\n'/ }
    printf '{"message": "%s"}\n' "$m"
}
bin=$(ps -o comm= -p $PPID)
[[ $bin == */tandem-fm ]] || bin=/Applications/Tandem.app/Contents/MacOS/tandem-fm
# Look for the option in the program instead of trying it: an older Tandem
# would open a window for an option it doesn't know.
if ! LC_ALL=C grep -q -a -F -- --clear-shelves "$bin"; then
    json_message "This Tandem is too old to clear shelves (needs tandem-fm --clear-shelves)"
    exit 1
fi
if ! out=$("$bin" --clear-shelves "$@" 2>&1); then
    json_message "Could not clear: $out"
    exit 1
fi
if [ $# -eq 0 ]; then
    json_message "All shelves are cleared"
else
    json_message "Shelf $1 is cleared"
fi
