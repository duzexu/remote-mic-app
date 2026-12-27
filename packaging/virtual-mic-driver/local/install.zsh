# Monterey self-use only. Run from a private, verified snapshot, never the live app.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 022
[[ $EUID == 0 && $# == 1 && "$1" =~ ^[0-9A-F-]{36}$ ]] || exit 20
source "${0:A:h}/driver-naming.zsh"
installer_message() { :; }
volume=/
destination="${volume%/}/Library/Audio/Plug-Ins/HAL/MiRemoteV2ch.driver"
driver="${0:A:h}/MiRemoteV2ch.driver"
# The app removes its empty, random permit directory if a session starts during
# authorization. Never read data from or write to that user-controlled location.
permit="/private/tmp/sayall-mic-$1"
permitted() {
  [[ -d "$permit" && ! -L "$permit" ]] || return 1
  local modified="$(/usr/bin/stat -f %m "$permit")" now="$(/bin/date +%s)"
  (( now >= modified && now - modified <= 2 ))
}
permitted || exit 21
# Validate ancestors from the top down before changing any descendant. Only
# remove unsafe write bits from real root-owned audio directories. The PKG's
# broader reconcile mode also moves duplicates, which this installer must not do.
directory="${volume%/}/Library"
[[ ! -L "$directory" ]] || exit 28
driver_naming_safe_directory "$directory" || exit 26
DRIVER_NAMING_SCAN_REPAIRED=0
for component in Audio Plug-Ins HAL; do
  directory="$directory/$component"
  issue="$(driver_naming_directory_issue "$directory")"
  case "$issue" in
    safe) ;;
    symlink) exit 28 ;;
    missing)
      [[ "$component" == HAL ]] || exit 26
      permitted || exit 21
      /bin/mkdir -m 755 "$directory" || exit 29
      ;;
    group_writable|other_writable)
      permitted || exit 21
      level="$(driver_naming_path_level "$volume" "$directory")"
      driver_naming_repair_writable_directory "$directory" "$issue" library "$level" >&2 || exit 26
      ;;
    *) exit 26 ;;
  esac
  driver_naming_safe_directory "$directory" || exit 26
done
[[ ! -L "$destination" ]] || exit 28
[[ ! -e "$destination" ]] || exit 22
if ! check_driver_naming_duplicates "$volume" "$destination"; then
  case "$DRIVER_NAMING_SCAN_REASON" in
    duplicate_driver) exit 23 ;;
    unsafe_hal_entry) exit 28 ;;
    *) exit 26 ;;
  esac
fi
prepare_driver_naming_directory "$volume" || exit 27
[[ -z "$(/usr/bin/find "$driver" -type l -print -quit)" ]] || exit 24
/usr/sbin/chown -R root:wheel "$driver"
/usr/bin/find "$driver" -type d -exec /bin/chmod 755 {} +
/usr/bin/find "$driver" -type f -exec /bin/chmod 644 {} +
/bin/chmod 755 "$driver/Contents/MacOS/MiRemoteV2ch"
[[ "$(driver_naming_variant "$driver")" == brand ]] || exit 24
permitted || exit 21
# Reserve the exact name atomically. Another installer or an existing symlink wins.
if ! /bin/mkdir -m 755 "$destination"; then
  [[ ! -L "$destination" ]] || exit 28
  [[ ! -e "$destination" ]] || exit 22
  exit 29
fi
if ! /bin/mv "$driver/Contents" "$destination/Contents"; then
  rmdir "$destination"
  exit 29
fi
failure=0
if [[ "$(driver_naming_variant "$destination")" != brand ]]; then
  failure=24
elif ! commit_driver_naming_record brand; then
  failure=27
fi
if (( failure )); then
  /bin/mv "$destination/Contents" "$driver/Contents"
  rmdir "$destination"
  exit "$failure"
fi
permitted || exit 25
/usr/bin/killall -TERM coreaudiod || exit 25
