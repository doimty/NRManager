# Routine progress stays quiet: package managers print stderr in red, so only
# warnings (something the user must act on) are written there.
note() {
    :
}

warn() {
    printf 'NR Manager: warning — %s\n' "$1" >&2
}

# The jailbreak root. On roothide the shell dpkg runs us with already sees the
# jailbreak root at "/", so bare paths are tried first and `jbroot` is only a
# fallback; on rootless everything lives under /var/jb.
JBROOT_PREFIX=''
if [ -n "$NEEDS_JBROOT" ]; then
    _jbroot="$(jbroot 2>/dev/null)"
    _jbroot="${_jbroot%/}"
    case "$_jbroot" in
        /*) [ -d "$_jbroot" ] && JBROOT_PREFIX="$_jbroot" ;;
    esac
    PREFIX_PRIMARY=''
    PREFIX_FALLBACK="$JBROOT_PREFIX"
else
    PREFIX_PRIMARY="$SCHEME_PREFIX"
    PREFIX_FALLBACK=''
fi

# Every Preferences directory our files can be in, one per line, de-duplicated.
pref_dirs() {
    _seen=''
    for _prefix in "$PREFIX_PRIMARY" "$PREFIX_FALLBACK" "$SCHEME_PREFIX"; do
        _dir="${_prefix}/var/mobile/Library/Preferences"
        [ -d "$_dir" ] || continue
        case " $_seen " in *" $_dir "*) continue ;; esac
        _seen="$_seen $_dir"
        printf '%s\n' "$_dir"
    done
}

tmp_dirs() {
    for _prefix in "$PREFIX_PRIMARY" "$PREFIX_FALLBACK" "$SCHEME_PREFIX"; do
        [ -d "${_prefix}/var/tmp" ] && printf '%s\n' "${_prefix}/var/tmp"
    done
}

# Pre-2.0 files that hold restore-critical evidence (an old baseline or an
# interrupted policy transition). Only the 2.0 engine may delete these, and only
# after it has migrated them into the new state file.
is_legacy_critical() {
    case "$1" in
        *.n78-policy.*baseline.plist|*.n78-policy.*state.plist|*.n78-policy.*intent.plist|*.n78-policy.*inflight.plist)
            return 0 ;;
    esac
    return 1
}

is_current_file() {
    case "$1" in
        com.doimty.nrmanager.plist|com.doimty.nrmanager.lock|com.doimty.nrmanager.request|com.doimty.nrmanager.result)
            return 0 ;;
    esac
    return 1
}

# Removes pre-2.0 litter that holds nothing restore-critical: removal guards,
# old band selections, serving caches, maintenance owner/record/status files,
# diagnostic band-write dumps, and everything under the old me.nixuge name.
remove_noncritical_legacy() {
    pref_dirs | while IFS= read -r _dir; do
        for _file in "$_dir"/com.doimty.nrmanager.* "$_dir"/me.nixuge.networkmanager*; do
            [ -e "$_file" ] || continue
            _name="${_file##*/}"
            is_current_file "$_name" && continue
            is_legacy_critical "$_name" && continue
            rm -f "$_file" 2>/dev/null
        done
    done
    tmp_dirs | while IFS= read -r _dir; do
        for _file in "$_dir"/com.doimty.nrmanager.*serving* "$_dir"/me.nixuge.networkmanager*; do
            [ -e "$_file" ] && rm -f "$_file" 2>/dev/null
        done
    done
}

# Prints the directory holding restore-critical state (2.0 or legacy), if any.
find_state_dir() {
    pref_dirs | while IFS= read -r _dir; do
        if [ -e "$_dir/com.doimty.nrmanager.plist" ]; then
            printf '%s\n' "$_dir"
            return 0
        fi
        for _file in "$_dir"/com.doimty.nrmanager.* "$_dir"/me.nixuge.networkmanager*; do
            [ -e "$_file" ] || continue
            if is_legacy_critical "${_file##*/}"; then
                printf '%s\n' "$_dir"
                return 0
            fi
        done
    done | sed -n '1p'
}

remove_all_files() {
    pref_dirs | while IFS= read -r _dir; do
        rm -f "$_dir"/com.doimty.nrmanager.* "$_dir"/me.nixuge.networkmanager* 2>/dev/null
    done
    tmp_dirs | while IFS= read -r _dir; do
        rm -f "$_dir"/com.doimty.nrmanager.* "$_dir"/me.nixuge.networkmanager* 2>/dev/null
    done
}
