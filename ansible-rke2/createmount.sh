#!/usr/bin/env bash
set -euo pipefail

# ==========================================
# Chaos Cauldron Multi-Drive Mount Setup
# Rocky Linux 9
# ==========================================

# Ordered configuration: parent drive first.
LABELS=("CC" "APPLE")

MOUNTPOINTS=(
    "/mnt/windows/share/Lunap/Chaos_Cauldron"
    "/mnt/windows/share/Lunap/Chaos_Cauldron/Apple"
)

LEGACY_MOUNTPOINTS=(
    "/mnt/windows/share/Chaos_Cauldron"
    "/mnt/windows/share/Chaos_Cauldron/Apple"
)

echo "=========================================="
echo " Chaos Cauldron XFS Mount Setup"
echo "=========================================="

if [[ $EUID -ne 0 ]]; then
    echo "ERROR: Run as root."
    exit 1
fi

# ==========================================
# Preflight: Resolve and validate both drives
# ==========================================

declare -a DEVICES UUIDS

for i in "${!LABELS[@]}"; do
    LABEL="${LABELS[$i]}"
    MP="${MOUNTPOINTS[$i]}"

    DEVICE="$(blkid -L "$LABEL" 2>/dev/null || true)"

    if [[ -z "$DEVICE" ]]; then
        echo "ERROR: Cannot find drive labeled $LABEL"
        lsblk -f
        exit 1
    fi

    DEVICE="$(readlink -f "$DEVICE")"
    FSTYPE="$(blkid -s TYPE -o value "$DEVICE" || true)"
    UUID="$(blkid -s UUID -o value "$DEVICE" || true)"

    if [[ "$FSTYPE" != "xfs" || -z "$UUID" ]]; then
        echo "ERROR: $LABEL must be an XFS filesystem with a UUID."
        exit 1
    fi

    DEVICES[$i]="$DEVICE"
    UUIDS[$i]="$UUID"

    echo "$LABEL: $DEVICE -> $MP"
    echo "UUID: $UUID"
done

if [[ "${UUIDS[0]}" == "${UUIDS[1]}" ]]; then
    echo "ERROR: Both drives have the same filesystem UUID."
    exit 1
fi

# Find only known old or intended mount locations. Never relocate an
# unexpected mount, or unmount a filesystem we have not identified.
declare -a ACTIVE_MOUNTS
for i in "${!LABELS[@]}"; do
    active="$(findmnt -rn -S "${DEVICES[$i]}" -o TARGET)" || {
        rc=$?
        if [[ "$rc" -ne 1 ]]; then exit "$rc"; fi
        active=""
    }
    case "$active" in
        ""|"${MOUNTPOINTS[$i]}"|"${LEGACY_MOUNTPOINTS[$i]}") ;;
        *) echo "ERROR: Unexpected mount location for ${LABELS[$i]}: $active"; exit 1 ;;
    esac
    if [[ -n "$active" ]]; then
        actual="$(findmnt -rn -M "$active" -o UUID)"
        [[ "$actual" == "${UUIDS[$i]}" ]] || {
            echo "ERROR: Unexpected filesystem at $active"; exit 1;
        }
    fi
    ACTIVE_MOUNTS[$i]="$active"
done

# Check the new parent before unmounting anything. The Apple directory
# is inside CC, so inspect it only once CC is at its intended location.
parent="${MOUNTPOINTS[0]}"
if [[ ! -d "$parent" || -L "$parent" || "$(realpath -e "$parent")" != "$parent" ]]; then
    echo "ERROR: Existing mountpoint required: $parent"
    exit 1
fi
parent_fs="$(findmnt -rn -T "$(dirname "$parent")" -o FSTYPE)"
case "$parent_fs" in
    nfs|nfs4|cifs|smb3|"") echo "ERROR: Parent mountpoint is not local"; exit 1 ;;
esac
if mountpoint -q "$parent"; then
    [[ "$(findmnt -rn -M "$parent" -o UUID)" == "${UUIDS[0]}" ]] || {
        echo "ERROR: Wrong filesystem mounted at $parent"; exit 1;
    }
else
    contents="$(find "$parent" -mindepth 1 -maxdepth 1 -print -quit)"
    [[ -z "$contents" ]] || {
        echo "ERROR: Mountpoint contains files: $parent"; exit 1;
    }
fi

# Relocate only the identified legacy mounts, child first.
# A busy filesystem fails normally; never force or lazy unmount.
for i in 1 0; do
    if [[ "${ACTIVE_MOUNTS[$i]}" == "${LEGACY_MOUNTPOINTS[$i]}" ]]; then
        umount "${LEGACY_MOUNTPOINTS[$i]}"
        echo "CHANGED: Unmounted ${LABELS[$i]} from ${LEGACY_MOUNTPOINTS[$i]}"
    fi
done

# ==========================================
# Mount helper
# ==========================================

mount_drive() {
    local LABEL="$1"
    local DEVICE="$2"
    local UUID="$3"
    local MP="$4"

    echo
    echo "=========================================="
    echo " Processing $LABEL"
    echo "=========================================="

    if [[ ! -d "$MP" || -L "$MP" || "$(realpath -e "$MP")" != "$MP" ]]; then
        echo "ERROR: Existing mountpoint required: $MP"
        echo "Prepare it manually. No directory will be created."
        exit 1
    fi

    # Refuse to mount into a remote filesystem.
    local PARENT_FSTYPE
    PARENT_FSTYPE="$(findmnt -rn -T "$(dirname "$MP")" -o FSTYPE)"
    case "$PARENT_FSTYPE" in
        nfs|nfs4|cifs|smb3)
            echo "ERROR: Parent of $MP is a remote filesystem."
            exit 1
            ;;
    esac

    # Check if already mounted at target
    local CURRENT_UUID
    CURRENT_UUID="$(
        findmnt -rn -M "$MP" -o UUID 2>/dev/null || true
    )"

    if mountpoint -q "$MP"; then
        if [[ "$CURRENT_UUID" != "$UUID" ]]; then
            echo "ERROR: Wrong filesystem mounted at $MP"
            exit 1
        fi
        echo "$LABEL already mounted correctly."
    else
        # Don't hide existing files
        local CONTENTS
        CONTENTS="$(find "$MP" -mindepth 1 -maxdepth 1 -print -quit)"
        if [[ -n "$CONTENTS" ]]; then
            echo "ERROR: Mountpoint contains files:"
            ls -lah "$MP"
            exit 1
        fi

        # Don't mount the same drive in two places
        local OTHER_MOUNTS
        OTHER_MOUNTS="$(
            findmnt -rn -S "$DEVICE" -o TARGET 2>/dev/null || true
        )"

        if [[ -n "$OTHER_MOUNTS" ]]; then
            echo "ERROR: $LABEL is already mounted at:"
            echo "$OTHER_MOUNTS"
            exit 1
        fi
    fi

    # Mount if not already mounted
    if ! mountpoint -q "$MP"; then
        echo "Mounting $LABEL..."
        mount -t xfs -o defaults,noatime "$DEVICE" "$MP"
        echo "CHANGED: Mounted $LABEL at $MP"
    fi

    # Verify UUID
    CURRENT_UUID="$(
        findmnt -rn -M "$MP" -o UUID 2>/dev/null || true
    )"

    if [[ "$CURRENT_UUID" != "$UUID" ]]; then
        echo "ERROR: Mount verification failed for $LABEL"
        exit 1
    fi

    echo "SUCCESS: $LABEL"
    findmnt -M "$MP"
    df -h "$MP"
}

# ==========================================
# Mount parent, then child
# ==========================================

for i in "${!LABELS[@]}"; do
    mount_drive \
        "${LABELS[$i]}" \
        "${DEVICES[$i]}" \
        "${UUIDS[$i]}" \
        "${MOUNTPOINTS[$i]}"
done

# ==========================================
# Update /etc/fstab after successful mounts
# ==========================================

echo
echo "=== Updating /etc/fstab ==="

# Validate only these two managed entries. An unrelated stale NFS
# mount must not prevent persisting successfully mounted local disks.
TEMP="$(mktemp /etc/.fstab.cc.XXXXXX)"
MANAGED="$(mktemp)"
trap 'rm -f "$TEMP" "$MANAGED"' EXIT

printf 'UUID=%s %s xfs defaults,noatime,nofail 0 0\n' \
    "${UUIDS[0]}" "${MOUNTPOINTS[0]}" > "$MANAGED"
printf 'UUID=%s %s xfs defaults,noatime,nofail,x-systemd.requires-mounts-for=%s 0 0\n' \
    "${UUIDS[1]}" "${MOUNTPOINTS[1]}" \
    "${MOUNTPOINTS[0]}" >> "$MANAGED"

if ! findmnt --verify --tab-file "$MANAGED"; then
    echo "ERROR: Physical disk fstab validation failed."
    echo "Original fstab remains unchanged."
    exit 1
fi

# Preserve all unrelated rows and the position of existing managed rows.
# Refuse to replace an unexpected source at a managed target or to
# silently remove a configured mount at an unexpected path.
if ! awk \
    -v mp1="${MOUNTPOINTS[0]}" -v mp2="${MOUNTPOINTS[1]}" \
    -v old1="${LEGACY_MOUNTPOINTS[0]}" -v old2="${LEGACY_MOUNTPOINTS[1]}" \
    -v uuid1="${UUIDS[0]}" -v uuid2="${UUIDS[1]}" \
    -v label1="${LABELS[0]}" -v label2="${LABELS[1]}" \
    -v dev1="${DEVICES[0]}" -v dev2="${DEVICES[1]}" '
    NR == FNR { entry[FNR] = $0; next }
    /^[[:space:]]*#/ || NF == 0 { print; next }
    {
        disk = 0
        if ($1 == "UUID=" uuid1 || $1 == "LABEL=" label1 || $1 == dev1 ||
            $1 == "/dev/disk/by-uuid/" uuid1 || $1 == "/dev/disk/by-label/" label1) disk = 1
        if ($1 == "UUID=" uuid2 || $1 == "LABEL=" label2 || $1 == dev2 ||
            $1 == "/dev/disk/by-uuid/" uuid2 || $1 == "/dev/disk/by-label/" label2) disk = 2
        if ((disk == 1 && $2 != mp1 && $2 != old1) ||
            (disk == 2 && $2 != mp2 && $2 != old2) ||
            ($2 == mp1 && disk != 1) || ($2 == mp2 && disk != 2)) {
            print "ERROR: Conflicting physical disk fstab entry at " $2 > "/dev/stderr"
            failed = 1
            next
        }
        if (disk) {
            if (!seen[disk]++) print entry[disk]
            next
        }
        print
    }
    END {
        if (failed) exit 1
        for (i = 1; i <= 2; i++) if (!seen[i]) print entry[i]
    }
' "$MANAGED" /etc/fstab > "$TEMP"; then
    echo "Original fstab remains unchanged."
    exit 1
fi

if cmp -s /etc/fstab "$TEMP"; then
    echo "fstab already up to date."
else
    BACKUP="$(mktemp /etc/fstab.bak.XXXXXX)"
    cp -a /etc/fstab "$BACKUP"
    # Preserve the original file metadata and replace atomically.
    chown --reference=/etc/fstab "$TEMP"
    chmod --reference=/etc/fstab "$TEMP"
    if command -v selinuxenabled >/dev/null && selinuxenabled; then
        chcon --reference=/etc/fstab "$TEMP"
    fi
    mv -f "$TEMP" /etc/fstab
    echo "CHANGED: Updated physical disk fstab entries"
    systemctl daemon-reload
    echo "fstab backup: $BACKUP"
fi

# ==========================================
# Final verification
# ==========================================

echo
echo "=========================================="
echo " Final Mount Verification"
echo "=========================================="

for i in "${!LABELS[@]}"; do
    LABEL="${LABELS[$i]}"
    MP="${MOUNTPOINTS[$i]}"
    UUID="${UUIDS[$i]}"

    ACTUAL_UUID="$(
        findmnt -rn -M "$MP" -o UUID 2>/dev/null || true
    )"

    if [[ "$ACTUAL_UUID" != "$UUID" ]]; then
        echo "ERROR: $LABEL verification failed."
        exit 1
    fi

    echo
    echo "Label: $LABEL"
    echo "UUID:  $UUID"
    findmnt -M "$MP"
    df -h "$MP"
done

echo
echo "=========================================="
echo " SUCCESS - BOTH DRIVES MOUNTED"
echo "=========================================="

echo
echo "CC:    ${MOUNTPOINTS[0]}"
echo "Apple: ${MOUNTPOINTS[1]}"
echo
