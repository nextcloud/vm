#!/bin/bash

# T&M Hansson IT AB © - 2026, https://www.hanssonit.se/

true
SCRIPT_NAME="Format sdb"
# shellcheck source=lib.sh
source /var/scripts/fetch_lib.sh

# Check if root
root_check

# Needs a supported Ubuntu release (see lib.sh) and Multiverse
check_distro_version
check_multiverse

MOUNT_=/mnt/"$POOLNAME"

# Needed for partprobe
install_if_not parted

format() {
# Check still not mounted
#These functions return exit codes: 0 = found, 1 = not found
isMounted() { findmnt -rno SOURCE,TARGET "$1" >/dev/null;} #path or device
isPathMounted() { findmnt -rno        TARGET "$1" >/dev/null;} #path   only
# badblocks prints every block that isn't all zeros or can't be read, and that includes an incomplete last block
isEmpty() { local blocks; blocks=$(badblocks -b 4096 -c 1024 -e 1 -t 0 "$1" "$((($(blockdev --getsize64 "$1") - 1) / 4096))") && [ -z "$blocks" ];}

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

# Use the disk that nothing else uses
mapfile -t UNUSED_DISKS < <(get_unused_disks)
if [ "${#UNUSED_DISKS[@]}" -eq 0 ]
then
    msg_box "There is no second disk, or it's already in use.
To be able to put the DATA on a second drive formatted as ZFS you need to add an unused disk to this server.

This script will now exit. Please add a second disk and start over."
    exit 3
elif [ "${#UNUSED_DISKS[@]}" -gt 1 ]
then
    msg_box "There is more than one disk that isn't in use: ${UNUSED_DISKS[*]}

This script can't know which one you want to use for DATA. Please start over and choose '2 Disks Manual' to select it yourself."
    exit 1
fi
DEVTYPE="${UNUSED_DISKS[0]}"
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
    # Never erase anything without a yes. Nobody can answer in provisioning mode, so the whole disk has to be zeros then
    if [ -n "$PROVISIONING" ]
    then
        print_text_in_color "$ICyan" "Checking that $DISKTYPE is empty, this can take long on a large disk..."
    fi
    if { [ -n "$PROVISIONING" ] && ! isEmpty "$DISKTYPE"; } \
    || { [ -z "$PROVISIONING" ] && ! ask_to_format "$DISKTYPE"; }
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
    if grep -r "$POOLNAME" /etc/mtab
    then
        install_if_not zfs-auto-snapshot
        sed -i "s|date --utc|date|g" /usr/sbin/zfs-auto-snapshot
    fi
fi

# Import disk by actual name
if zpool list -v | grep "$DEVTYPE"
then
    # by-id is empty on VMware without disk.EnableUUID
    check_command zpool_reimport /dev/disk/by-id /dev/disk/by-path
fi

# Success!
if grep "$POOLNAME" /etc/mtab
then
    if [ -z "$PROVISIONING" ]
    then
        msg_box "$MOUNT_ mounted successfully as a ZFS volume.

Automatic scrubbing is done monthly via a cronjob that you can find here:
/etc/cron.d/zfsutils-linux

Automatic snapshots are taken with 'zfs-auto-snapshot'. You can list current snapshots with:
'sudo zfs list -t snapshot'.
Manpage is here:
http://manpages.ubuntu.com/manpages/focal/man8/zfs-auto-snapshot.8.html

CURRENT STATUS:
$(zpool status "$POOLNAME")

$(zpool list)"
    fi
fi

exit 0
