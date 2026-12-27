#!/usr/bin/env bash
set -euo pipefail

LABEL="CHIBIUSA"
MP="/mnt/windows/share/Helios/Chibiusa"

die() { echo "ERROR: $*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || die "Run as root."

# Resolve exactly one existing XFS filesystem; never format a disk.
mapfile -t matches < <(blkid -c /dev/null -t "LABEL=$LABEL" -o device)
[[ ${#matches[@]} -eq 1 ]] || die "Expected exactly one disk labeled $LABEL."
DEVICE="$(readlink -f "${matches[0]}")"
UUID="$(blkid -s UUID -o value "$DEVICE")"
FSTYPE="$(blkid -s TYPE -o value "$DEVICE")"
[[ "$FSTYPE" == xfs && -n "$UUID" ]] || die "$LABEL must be XFS with a UUID."

# Require an existing local mountpoint. Do not create directories.
[[ -d "$MP" && ! -L "$MP" && "$(realpath -e "$MP")" == "$MP" ]] ||
    die "Existing mountpoint required: $MP"
PARENT_FSTYPE="$(findmnt -rn -T "$(dirname "$MP")" -o FSTYPE)"
case "$PARENT_FSTYPE" in
    nfs|nfs4|cifs|smb3|"") die "Parent filesystem is not local." ;;
esac

# Check all current mounts of this device, including duplicate mounts.
ACTIVE="$(findmnt -rn -S "$DEVICE" -o TARGET)" || {
    rc=$?
    [[ "$rc" -eq 1 ]] || exit "$rc"
    ACTIVE=""
}
[[ -z "$ACTIVE" || "$ACTIVE" == "$MP" ]] ||
    die "$LABEL is mounted at an unexpected location: $ACTIVE"

# Check fstab before mounting. Preserve unrelated entries and refuse
# conflicts instead of overwriting existing storage configuration.
FSTAB_EXISTS=false
while read -r SOURCE TARGET TYPE OPTIONS REST; do
    [[ -n "$SOURCE" && "$SOURCE" != \#* ]] || continue
    case "$SOURCE" in
        UUID=*|LABEL=*|PARTUUID=*|PARTLABEL=*)
            RESOLVED="$(findfs "$SOURCE" 2>/dev/null || true)" ;;
        /dev/*)
            RESOLVED="$(readlink -f "$SOURCE" 2>/dev/null || true)" ;;
        *) RESOLVED="" ;;
    esac
    if [[ -n "$RESOLVED" ]]; then
        RESOLVED="$(readlink -f "$RESOLVED" 2>/dev/null || true)"
    fi
    if [[ "$TARGET" == "$MP" ]]; then
        [[ "$RESOLVED" == "$DEVICE" && "$TYPE" == xfs ]] ||
            die "Conflicting fstab entry at $MP"
        [[ "$FSTAB_EXISTS" == false ]] || die "Duplicate fstab entries at $MP"
        FSTAB_EXISTS=true
    elif [[ "$RESOLVED" == "$DEVICE" ]]; then
        die "$LABEL is configured at another mountpoint: $TARGET"
    fi
done < /etc/fstab

if mountpoint -q "$MP"; then
    [[ "$(findmnt -rn -M "$MP" -o UUID)" == "$UUID" ]] ||
        die "Wrong filesystem mounted at $MP"
    echo "$LABEL already mounted correctly."
else
    [[ -z "$(find "$MP" -mindepth 1 -maxdepth 1 -print -quit)" ]] ||
        die "Mountpoint contains files: $MP"
    [[ -z "$ACTIVE" ]] || die "Unexpected existing mount: $ACTIVE"
    mount -t xfs -o defaults,noatime "$DEVICE" "$MP"
    echo "CHANGED: Mounted $LABEL at $MP"
fi

[[ "$(findmnt -rn -M "$MP" -o UUID)" == "$UUID" ]] ||
    die "Mount verification failed for $LABEL"

# Persist only the verified filesystem; do not invoke mount -a.
if [[ "$FSTAB_EXISTS" == false ]]; then
    TEMP="$(mktemp /etc/.fstab.chibiusa.XXXXXX)"
    MANAGED="$(mktemp)"
    trap 'rm -f "$TEMP" "$MANAGED"' EXIT
    printf 'UUID=%s %s xfs defaults,noatime,nofail 0 0\n' "$UUID" "$MP" > "$MANAGED"
    findmnt --verify --tab-file "$MANAGED" || die "New fstab entry failed validation."
    cp -a /etc/fstab "$TEMP"
    printf '\n' >> "$TEMP"
    cat "$MANAGED" >> "$TEMP"
    BACKUP="$(mktemp /etc/fstab.bak.XXXXXX)"
    cp -a /etc/fstab "$BACKUP"
    mv -f "$TEMP" /etc/fstab
    systemctl daemon-reload
    echo "CHANGED: Updated /etc/fstab"
    echo "fstab backup: $BACKUP"
else
    echo "fstab already configured."
fi

echo "SUCCESS: $LABEL"
findmnt -M "$MP"
df -h "$MP"
