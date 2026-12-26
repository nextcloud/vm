#!/bin/bash

# T&M Hansson IT AB © - 2026, https://www.hanssonit.se/

true
SCRIPT_NAME="Format Chosen Disk"
# shellcheck source=lib.sh
source /var/scripts/fetch_lib.sh

# Check if root
root_check

# Needs a supported Ubuntu release (see lib.sh) and Multiverse
check_distro_version
check_multiverse

MOUNT_=/mnt/$POOLNAME

# Needed for partprobe
install_if_not parted

format() {
# Check still not mounted
#These functions return exit codes: 0 = found, 1 = not found
isMounted() { findmnt -rno SOURCE,TARGET "$1" >/dev/null;} #path or device
isPathMounted() { findmnt -rno        TARGET "$1" >/dev/null;} #path   only

if isPathMounted "/mnt/ncdata";      #Spaces in path names are ok.
then
    msg_box "/mnt/ncdata is mounted and need to be unmounted before you can run this script."
    exit 1
fi

if zpool list "$POOLNAME" >/dev/null 2>&1
then
    msg_box "There is already a ZFS pool named $POOLNAME. Please export it and disconnect its disk, or destroy it, before you run this script."
    exit 1
fi

# mkdir if not existing
mkdir -p "$MOUNT_"

# Only offer disks that nothing else uses
mapfile -t AVAILABLEDEVICES < <(get_unused_disks)
if [ "${#AVAILABLEDEVICES[@]}" -eq 0 ]
then
    msg_box "There is no second disk, or it's already in use.
To be able to put the DATA on a second drive formatted as ZFS you need to add an unused disk to this server.

This script will now exit. Please add a second disk and start over."
    exit 1
fi
DEVTYPE="${AVAILABLEDEVICES[0]}"

msg_box "You will now see a list with available devices. Choose the device where you want to put your Nextcloud data.
Attention, the selected device will be formatted!"

# Ask for user input
while
    lsblk "${AVAILABLEDEVICES[@]/#//dev/}"
    read -r -e -p "Enter the drive for the Nextcloud data:" -i "$DEVTYPE" userinput
    userinput=$(echo "$userinput" | awk '{print $1}')
        for disk in "${AVAILABLEDEVICES[@]}";
        do
            [[ "$userinput" == "$disk" ]] && devtype_present=1 && DEVTYPE="$userinput"
        done
    [[ -z "${devtype_present+x}" ]]
do
    print_text_in_color "$BRed" "$userinput is not a valid disk. Please try again."
    :
done

DISKTYPE="/dev/$DEVTYPE"
# Keep the disk open until the end, so that no other disk can get its name
exec 9< "$DISKTYPE" || exit 1

# Check if ZFS utils are installed
install_if_not zfsutils-linux 

# Also finds mounted partitions and volumes on the disk
if lsblk -rno MOUNTPOINTS "/dev/$DEVTYPE" | grep -q .
then
    msg_box "/dev/$DEVTYPE is mounted and need to be unmounted before you can run this script."
    exit 1
fi

# Universal:
if isMounted "/mnt/ncdata";
then
    msg_box "/mnt/ncdata is mounted and need to be unmounted before you can run this script."
    exit 1
fi

if lsblk -l -n | grep -v mmcblk | grep disk | awk '{ print $1 }' | tail -1 > /dev/null
then
    # Never erase anything without a yes
    if ! ask_to_format "$DISKTYPE"
    then
        msg_box "$DISKTYPE was not formatted, and this script will now exit. Please start over when you have an empty disk, or choose another one."
        exit 1
    fi
    check_command wipefs -a "$DISKTYPE"
    sleep 0.5
    check_command zpool create -f -o ashift=12 "$POOLNAME" "$DISKTYPE"
    check_command zpool set failmode=continue "$POOLNAME"
    check_command zfs set mountpoint="$MOUNT_" "$POOLNAME"
    check_command zfs set compression=zstd "$POOLNAME"
    check_command zfs set sync=standard "$POOLNAME"
    check_command zfs set xattr=sa "$POOLNAME"
    check_command zfs set primarycache=all "$POOLNAME"
    check_command zfs set atime=off "$POOLNAME"
    check_command zfs set recordsize=128k "$POOLNAME"
    check_command zfs set logbias=latency "$POOLNAME"
    if [ -d /sys/firmware/efi ]
    then
        # dnodesize can't boot on BIOS, only UEFI mode
        check_command zfs set dnodesize=auto "$POOLNAME"
    fi

else
    msg_box "It seems like /dev/$DEVTYPE does not exist.
This script requires that you mount a second drive to hold the data.

Please shutdown the server and mount a second drive, then start this script again.

If you want help you can buy support in our shop:
https://shop.hanssonit.se/product/premium-support-per-30-minutes/"
    countdown "Please press 'CTRL+C' to abort this script and shutdown the server with 'sudo poweroff'" "120"
    exit 1
fi
}
format

# Do a backup of the ZFS mount
if is_this_installed zfsutils-linux
then
    if grep -r $POOLNAME /etc/mtab
    then
        install_if_not zfs-auto-snapshot
        sed -i "s|date --utc|date|g" /usr/sbin/zfs-auto-snapshot
    fi
fi

# Check if UUID is used
if zpool list -v | grep "$DEVTYPE"
then
    # Import disk by actual name
    # by-id is empty on VMware without disk.EnableUUID
    check_command zpool_reimport /dev/disk/by-id /dev/disk/by-path
fi

# Success!
if grep "$POOLNAME" /etc/mtab
then
    msg_box "$MOUNT_ mounted successfully as a ZFS volume.

Automatic scrubbing is done monthly via a cronjob that you can find here:
/etc/cron.d/zfsutils-linux

Automatic snapshots are taken with 'zfs-auto-snapshot'. You can list current snapshots with:
'sudo zfs list -t snapshot'.
Manpage is here:
http://manpages.ubuntu.com/manpages/focal/man8/zfs-auto-snapshot.8.html

CURRENT STATUS:
$(zpool status $POOLNAME)

$(zpool list)"
fi

exit 0
