#!/bin/bash

# T&M Hansson IT AB © - 2027, https://www.hanssonit.se/

true
SCRIPT_NAME="Temporary Fix"
# shellcheck source=lib.sh
source /var/scripts/fetch_lib.sh

# Check for errors + debug code and abort if something isn't right
# 1 = ON
# 0 = OFF
DEBUG=0
debug_mode

# Must be root
root_check

exit
