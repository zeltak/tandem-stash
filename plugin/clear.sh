#!/bin/bash
# Takes everything off shelf $1, or off all shelves without one (the files
# stay), through the Tandem that runs this plugin.
bin=$(ps -o comm= -p $PPID)
[[ $bin == */tandem-fm ]] || bin=/Applications/Tandem.app/Contents/MacOS/tandem-fm
# Look for the option in the program instead of trying it: an older Tandem
# would open a window for an option it doesn't know.
if ! LC_ALL=C grep -q -a -F -- --clear-shelves "$bin"; then
    echo '{"message": "This Tandem is too old to clear shelves (needs tandem-fm --clear-shelves)"}'
    exit 1
fi
if ! out=$("$bin" --clear-shelves "$@" 2>&1); then
    echo "{\"message\": \"Could not clear: ${out//\"/\'}\"}"
    exit 1
fi
if [ $# -eq 0 ]; then
    echo '{"message": "All shelves are cleared"}'
else
    echo "{\"message\": \"Shelf $1 is cleared\"}"
fi
