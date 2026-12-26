#!/bin/bash
true
# see https://github.com/koalaman/shellcheck/wiki/Directive

IRed='\e[0;91m'         # Red
IGreen='\e[0;92m'       # Green
IYellow='\e[0;93m'      # Yellow
ICyan='\e[0;96m'        # Cyan
Color_Off='\e[0m'       # Text Reset
print_text_in_color() {
    printf "%b%s%b\n" "$1" "$2" "$Color_Off"
}

if [[ "$EUID" -ne 0 ]]
then
    print_text_in_color "$IRed" "You must run fetch_lib with sudo privileges, or directly as root!"
    print_text_in_color "$ICyan" "Please report this to https://github.com/nextcloud/vm/issues if you think it's a bug."
    exit 1
fi

# Write the library to a temporary folder first, so that a failed download never replaces the one that works
# Takes the command that writes it, which gets the path as its last argument
replace_lib() {
    local tmp result
    tmp=$(mktemp -d -p /var/scripts) || return 1
    "$@" "$tmp"/lib.sh && mv -T "$tmp"/lib.sh /var/scripts/lib.sh
    result=$?
    rm -rf "$tmp"
    return "$result"
}

mkdir -p /var/scripts
if ! [ -f /var/scripts/lib.sh ] || ! [ -f /var/scripts/nextcloud-startup-script.sh ]
then
    if ! replace_lib curl -sfL https://raw.githubusercontent.com/nextcloud/vm/main/lib.sh -o
    then
        # Try Statically.io CDN
        if replace_lib curl -sfL https://cdn.statically.io/gh/nextcloud/vm/main/lib.sh -o
        then
            print_text_in_color "$IGreen" "✓ Used Statically.io CDN"
        # Try local backup
        elif [ -f /var/scripts/vm-repo-backup/lib.sh ] && replace_lib cp /var/scripts/vm-repo-backup/lib.sh
        then
            print_text_in_color "$IYellow" "⚠ GitHub unavailable, using local backup: lib.sh"
        elif ! [ -f /var/scripts/lib.sh ]
        then
            print_text_in_color "$IRed" "You don't seem to have an internet \
connection and the local lib isn't available. Hence you cannot run this script."
            exit 1
        fi
    fi
fi

# shellcheck source=lib.sh
source /var/scripts/lib.sh
