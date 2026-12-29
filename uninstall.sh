#!/usr/bin/env bash
# Removes KakaoTalk and its local chat data. Keeps the shared umu runtime and the fcitx5 setting.
set -Eeuo pipefail

DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
BASE="$DATA/kakaotalk-linux"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/kakaotalk-linux"

is_inside() { [ "$1" = "$2" ] || [[ "$1" == "${2%/}/"* ]]; } # path folder

# Prints the real location of a path, which need not exist. Fails only for links that loop. Not realpath:
# GNU and uutils (Ubuntu 26.04) disagree on loops, and an error there would stop this script midway.
resolve() {
    local path="$1" target dir _
    for _ in {1..40}; do # Linux gives up after 40 links too.
        while [[ "$path" == ?*/ ]]; do path="${path%/}"; done
        if [ ! -L "$path" ]; then
            if dir="$(CDPATH='' cd -P -- "$path" 2>/dev/null && pwd -P)"; then
                path="$dir"
            elif dir="$(CDPATH='' cd -P -- "${path%/*}/" 2>/dev/null && pwd -P)"; then
                path="${dir%/}/${path##*/}"
            fi
            printf '%s\n' "$path"
            return
        fi
        target="$(readlink -- "$path")" || return
        [[ "$target" == /* ]] || target="${path%/*}/$target"
        path="$target"
    done
    return 1
}

# Whether a path is known not to exist. [ -e ] is also false for what this user may not look at, such as
# anything in a folder without the x permission. Only the error from opening it tells the two apart.
is_missing() { # path
    local error
    if [ -e "$1" ] || [ -L "$1" ]; then return 1; fi
    error="$(LC_ALL=C; { : < "$1"; } 2>&1)" || true
    case "$error" in
        *": No such file or directory" | *": Not a directory" | *": Too many levels of symbolic links") return 0 ;;
    esac
    return 1
}

# A bind mount shows one folder at several paths, and neither the text of a path nor its .. tells. So this sets
# PLACES to where in its file system a folder is, followed by the same for everything mounted inside it.
# PLACES stays empty for a folder that cannot be opened. MOUNTED is set to the paths mounted inside the folder,
# which may be single files, and MOUNTED_PLACES to where each of them is.
find_places() { # folder
    local folder mount id device root point key value
    PLACES=()
    MOUNTED=()
    MOUNTED_PLACES=()
    # The dot keeps $(...) from dropping newlines at the end of the name.
    folder="$(CDPATH='' cd -P -- "${1:-/}" 2>/dev/null && pwd -P && echo .)" || return 0
    folder="${folder%$'\n.'}"
    mount="$({ while read -r key value; do [ "$key" != mnt_id: ] || echo "$value"; done; } \
        2>/dev/null 3< "$folder" < /proc/self/fdinfo/3)" || return 0
    [ -n "$mount" ] || return 0
    while read -r id _ device root point _; do
        # Special characters are written as \040. printf wants \0040.
        printf -v root %b "${root//\\/\\0}"
        printf -v point %b "${point//\\/\\0}"
        if [ "$id" = "$mount" ]; then
            PLACES=("$device:${root%/}${folder#"${point%/}"}" "${PLACES[@]}")
        elif is_inside "$point" "$folder"; then
            PLACES+=("$device:${root%/}")
            # A later mount can hide this one. Then it is not in the folder any more.
            if [ "$point" = "$folder" ] || is_missing "$point"; then continue; fi
            MOUNTED+=("$point")
            MOUNTED_PLACES+=("$device:${root%/}")
        fi
    done < /proc/self/mountinfo
}

# Whether deleting one folder would delete anything in the other, even through a mount inside either.
shares_files() { # folder folder
    local one other places
    find_places "$1"
    places=("${PLACES[@]}")
    find_places "$2"
    for one in "${places[@]}"; do
        for other in "${PLACES[@]}"; do
            if is_inside "$one" "$other" || is_inside "$other" "$one"; then return 0; fi
        done
    done
    return 1
}

# Whether a path is the folder or inside it, told by the files themselves. Comparing text alone misses when
# $(...) has dropped a newline at the end of a name, so this only ever adds protection to is_inside.
is_under() { # path folder
    local place="$1" start other
    [ ! "$place" -ef "$2" ] || return 0
    [ -d "$place" ] || place="${place%/*}"
    find_places "$place"
    start="${PLACES[0]:-}"
    while [ -e "$place" ]; do
        [ ! "$place" -ef "$2" ] || return 0
        if [ "$place" -ef "$place/.." ]; then break; fi # The root.
        place="$place/.."
    done
    [ -n "$start" ] || return 1
    find_places "$2"
    for other in "${PLACES[@]}"; do
        if is_inside "$start" "$other"; then return 0; fi
    done
    return 1
}

# Without mount information, nothing below could tell that a folder the user keeps is also in one to delete.
# /proc shows itself when it works, and KakaoTalk does not run without it either.
find_places /proc 2>/dev/null || true
if [ "${#PLACES[@]}" = 0 ]; then
    echo "마운트 정보(/proc/self/mountinfo)를 읽을 수 없어서 아무것도 지우지 않았어요. /proc을 읽을 수 있는 환경에서 다시 실행해 주세요."
    exit 1
fi

# rm removes a symlink but not the folder behind it, where the chat data may really be. That folder may
# also hold unrelated files, so show it and ask before emptying it. $BASE goes last: it leads to the prefix.
# These are resolved only once, because deleting one folder can change where the other link leads.
REALS=()
LINKS=()
for path in "$BASE/prefix" "$BASE"; do
    [ -L "$path" ] || continue
    real="$(resolve "$path")" || continue # A link that loops leads to no data.
    # $(...) drops newlines at the end of a folder name, and what is left may name an unrelated folder.
    if { [ -e "$path" ] || [ -e "$real" ]; } && ! [ "$path" -ef "$real" ]; then
        if [ ! -e "$path" ] && [[ "$(LC_ALL=C; { : < "$path"; } 2>&1)" == *": Not a directory" ]]; then
            printf '%s 링크의 경로에 폴더가 아닌 파일이 있어서 아무것도 지우지 않았어요. 링크를 확인해 주세요.\n' "$path"
            exit 1
        fi
        printf '%s 링크가 가리키는 폴더를 정확히 알 수 없어서 아무것도 지우지 않았어요. 폴더 이름 끝에 줄바꿈이 있는지 확인해 주세요.\n' "$path"
        exit 1
    fi
    # A prefix linked to somewhere inside the data folder goes with that folder.
    if [ "$path" != "$BASE" ] && is_inside "$real" "$(resolve "$BASE")"; then continue; fi
    REALS+=("$real")
    LINKS+=("$path")
    printf '데이터 폴더가 다른 위치로 연결돼 있어요: %s -> %s\n' "$path" "$real"
done

read -r -p "카카오톡과 이 PC의 대화 데이터를 지울까요? 서버에 있는 대화는 지워지지 않아요. [y/N] " answer || answer=
[ "$answer" = y ] || [ "$answer" = Y ] || exit 0

if [ -x "$BASE/kakaotalk-helper" ] && KAKAO_PREFIX="$BASE/prefix" "$BASE/kakaotalk-helper" running; then
    echo "카카오톡을 먼저 종료한 뒤 다시 실행해 주세요."
    exit 1
fi

# One thing that cannot be deleted must not stop the rest, so note it, go on, and exit with an error.
LEFT=()
STATUS=0
MOUNTS_LEFT=
UNMOUNT_HELPS= # Whether the next run could delete more without the mounts. Not so for a folder the user kept.
LINKED_LEFT=
left() { # path reason
    LEFT+=("$1 ($2)")
    find_places "$1"
    [ "${#MOUNTED[@]}" != 0 ] || return 0
    MOUNTS_LEFT=1
    [ -z "$LINKED_LEFT" ] || UNMOUNT_HELPS=1 # Not a linked folder, so the next run finds it again.
}

# Folders the user kept, or that could not be checked. Nothing below may delete them, or anything in them.
KEPT=()
keep() { KEPT+=("$1"); left "$@"; } # path reason
# For a folder that a later run may be able to delete. The data link must then stay too: without it, that run
# would not know of this folder and would claim that everything is deleted.
UNVERIFIED=
unverified() { UNVERIFIED=1; keep "$@"; } # path reason
# rm also deletes what is mounted inside a folder, though it is really somewhere else and may be unrelated, or
# a folder that the user kept in an earlier run. So a folder with mounts inside is left as a whole.
has_mounts() { # folder
    find_places "$1"
    [ "${#MOUNTED[@]}" != 0 ] || return 1
    UNMOUNT_HELPS=1
    MOUNT_REASON="안에 마운트된 곳이 있어서 지우지 않았어요: ${MOUNTED[0]}"
    STATUS=1
}
# Folders left because the home folder is in them, so what this script deletes may be in them too. They must still
# not lose what is only mounted there.
REFUSED=()
is_around_home() { is_inside "$(resolve "$HOME")" "$1" || is_inside "$(resolve "$DATA")" "$1"; } # real path
is_mounted_in_refused() { # folder, its real path
    local refused place places i
    find_places "$1"
    places=("${PLACES[@]}")
    for refused in "${REFUSED[@]}"; do
        find_places "$refused"
        for i in "${!MOUNTED[@]}"; do
            if is_inside "$2" "${MOUNTED[i]}"; then continue; fi
            for place in "${places[@]}"; do
                if is_inside "$place" "${MOUNTED_PLACES[i]}" || is_inside "${MOUNTED_PLACES[i]}" "$place"; then
                    UNMOUNT_HELPS=1
                    MOUNT_REASON="지우지 않은 폴더에 마운트돼 있어서 남겨 뒀어요: ${MOUNTED[i]}"
                    STATUS=1
                    return 0
                fi
            done
        done
    done
    return 1
}
# The cache folder may hold something that install.sh did not download there, even a folder that the user kept in
# an earlier run. That run has deleted the link to it, so only its name can tell.
# OTHER is set to the name of one such thing. Chat data comes in folders, so MAYBE_CHAT tells if there is more
# than plain files.
OTHER=
MAYBE_CHAT=
has_other_files() { # cache folder
    local entry inner
    for entry in "$1"/* "$1"/.[!.]* "$1"/..?*; do
        if is_missing "$entry"; then continue; fi # A pattern without a match.
        # An empty folder is no loss, such as one that something was mounted on.
        if [ -d "$entry" ] && inner="$(ls -A -- "$entry" 2>/dev/null)" && [ -z "$inner" ]; then continue; fi
        case "${entry##*/}" in
            umu-*.tar* | GE-Proton*.tar.gz* | assets-v* | KakaoTalk_Setup.exe* | lost+found) ;;
            *)
                OTHER="${entry##*/}"
                if [ ! -f "$entry" ] || [ -L "$entry" ]; then MAYBE_CHAT=1; return 0; fi
                ;;
        esac
    done
    [ -n "$OTHER" ]
}
is_kept() { # path
    local kept
    for kept in "${KEPT[@]}"; do
        if is_inside "$1" "$kept" || is_under "$1" "$kept"; then return 0; fi
    done
    return 1
}
# Deletes a path unless that would touch a kept folder. A link is deleted without following it.
remove() { # rm-options path
    local options="$1" place target kept
    shift
    # The data folder, already reported as kept for its link. The cache folder is the same path when
    # XDG_DATA_HOME and XDG_CACHE_HOME are.
    if [ -n "$UNVERIFIED" ] && [ "${1##*/}" = "${BASE##*/}" ] && [ "${1%/*}" -ef "$DATA" ]; then return; fi
    if is_missing "$1"; then return; fi
    if [ ! -e "$1" ] && [ ! -L "$1" ]; then
        left "$1" "접근할 수 없어서 확인하지 못했어요"
        STATUS=1
        return
    fi
    place="$(resolve "${1%/*}")/${1##*/}"
    # rm does not follow a link, so for a link only the folders around it are looked at, never its target.
    target="$1"
    [ ! -L "$1" ] || target="${1%/*}"
    for kept in "${KEPT[@]}"; do
        if is_inside "$place" "$kept" || is_under "$target" "$kept"; then
            left "$1" "지우지 않은 폴더 안에 있어서 남겨 뒀어요"
            return
        fi
    done
    for kept in "${KEPT[@]}"; do
        if is_inside "$kept" "$place" ||
            { [ ! -L "$1" ] && { is_under "$kept" "$1" || shares_files "$kept" "$1"; }; }; then
            left "$1" "지우지 않은 폴더가 들어 있어서 남겨 뒀어요"
            return
        fi
    done
    # Such as a cache folder with the home folder in it, which may have been refused above.
    if [ ! -L "$1" ] && [ -d "$1" ] && { is_under "$HOME" "$1" || is_under "$DATA" "$1"; }; then
        left "$1" "다른 데이터도 있는 폴더라서 지우지 않았어요"
        return
    fi
    if [ "$1" = "$CACHE" ] && [ ! -L "$1" ] && ! [ "$1" -ef "$BASE" ] && has_other_files "$1"; then
        left "$1" "내려받은 설치 파일이 아닌 것도 있어서 지우지 않았어요: $OTHER"
        return
    fi
    if [ ! -L "$1" ] && has_mounts "$1"; then
        keep "$1" "$MOUNT_REASON"
        return
    fi
    if [ ! -L "$1" ] && is_mounted_in_refused "$1" "$place"; then
        keep "$1" "$MOUNT_REASON"
        return
    fi
    rm "$options" -- "$1" || { left "$1" "지우지 못했어요"; STATUS=1; }
}

NO_DATA=
if is_missing "$BASE"; then NO_DATA=1; fi
EMPTIED=/dev/null
PREFIX_EMPTIED=
PREFIX_WAS_EMPTY=
# Known before anything is deleted, because the data folder may be the one that is refused.
for real in "${REALS[@]}"; do
    if is_around_home "$real" || is_under "$HOME" "$real" || is_under "$DATA" "$real"; then REFUSED+=("$real"); fi
done
for real in "${REALS[@]}"; do
    if is_inside "$real" "$EMPTIED"; then continue; fi # Went with the folder around it.
    if is_kept "$real"; then continue; fi # Kept with the folder around it.
    if [ ! -e "$real" ] && ! is_missing "$real"; then
        unverified "$real" "접근할 수 없어서 확인하지 못했어요"
        STATUS=1
        continue
    fi
    if [ ! -d "$real" ]; then # Perhaps on a drive that is not mounted now.
        unverified "$real" "찾을 수 없어서 확인하지 못했어요"
        continue
    fi
    if ! entries="$(ls -A -- "$real")"; then
        unverified "$real" "읽을 수 없어서 확인하지 못했어요"
        STATUS=1
        continue
    fi
    if [ -z "$entries" ]; then
        [ "$real" != "${REALS[0]}" ] || PREFIX_WAS_EMPTY=1
        continue
    fi
    # Emptying it would take the home folder or other apps' data along.
    if is_around_home "$real"; then
        left "$real" "다른 데이터도 있는 폴더라서 지우지 않았어요"
        continue
    fi
    # Only the files show it, so without this check the user would be asked, and could say no. Keep it as if
    # they had, with the downloads and anything else in it.
    if is_under "$HOME" "$real" || is_under "$DATA" "$real"; then
        keep "$real" "다른 데이터도 있는 폴더라서 지우지 않았어요"
        continue
    fi
    # The prefix comes first, so this is the data folder, with the prefix link somewhere in it.
    if [ -n "$UNVERIFIED" ]; then
        keep "$real" "위 폴더로 가는 링크가 들어 있어서 남겨 뒀어요"
        continue
    fi
    # Not asked about, because a yes would also delete the folder kept just now.
    for kept in "${KEPT[@]}"; do
        if shares_files "$kept" "$real"; then
            keep "$real" "지우지 않은 폴더가 들어 있어서 남겨 뒀어요"
            continue 2
        fi
    done
    printf '\n%s 안에 있는 항목:\n%s\n' "$real" "$entries"
    read -r -p "이 폴더의 내용을 모두 지울까요? 카카오톡과 관계없는 파일이 있다면 함께 지워져요. [y/N] " answer || answer=
    if [ "$answer" != y ] && [ "$answer" != Y ]; then
        keep "$real" "지우지 않았어요"
    elif has_mounts "$real" || is_mounted_in_refused "$real" "$real"; then
        unverified "$real" "$MOUNT_REASON"
    else
        EMPTIED="$real"
        if (shopt -s dotglob nullglob; rm -rf -- "${real:?}"/*); then
            # The folder may be a mount point, or its parent may not be writable. Empty is good enough.
            rmdir -- "$real" 2>/dev/null || true
            [ "$real" != "${REALS[0]}" ] || PREFIX_EMPTIED=1
        else
            keep "$real" "일부를 지우지 못했어요"
            STATUS=1
        fi
    fi
done

LINKED_LEFT="${#LEFT[@]}"
CACHE_REAL=
[ ! -L "$CACHE" ] || CACHE_REAL="$(resolve "$CACHE")" || CACHE_REAL=
if [ -n "$UNVERIFIED" ]; then
    left "$BASE" "위 폴더로 가는 링크를 남겨 두려고 지우지 않았어요"
else
    remove -rf "$BASE"
fi
remove -rf "$CACHE"
remove -f "$HOME/.local/bin/kakaotalk"
remove -f "$DATA/applications/kakaotalk.desktop"
remove -f "$DATA/icons/hicolor/256x256/apps/kakaotalk.png"

if [ "${#LEFT[@]}" = 0 ]; then
    if [ -n "$NO_DATA" ]; then echo "실행 파일과 메뉴 항목은 남아 있지 않아요."; else echo "지웠어요."; fi
else
    if [ "${#LEFT[@]}" = 1 ] && [ -n "$OTHER" ] && [ -z "$MAYBE_CHAT$MOUNTS_LEFT" ]; then # Only the cache folder.
        printf '\n아래 폴더를 뺀 나머지는 지웠어요. 필요한 파일이 있는지 확인하고 직접 지워 주세요.\n'
    else
        printf '\n아래 위치를 뺀 나머지는 지웠어요. 대화 데이터가 남아 있을 수 있으니 확인하고 직접 지워 주세요.\n'
    fi
    printf '  %s\n' "${LEFT[@]}"
    for link in "${LINKS[@]}"; do
        if [ "$LINKED_LEFT" = 0 ] || [ -L "$link" ]; then continue; fi
        echo "데이터 링크는 지웠으니, 다시 실행해도 아래 위치에 남은 데이터는 찾지 못해요. 위치를 적어 두세요."
        printf '  %s\n' "${LEFT[@]:0:LINKED_LEFT}"
        break
    done
    if [ -n "$MOUNTS_LEFT" ]; then
        echo "남은 폴더 안에 마운트된 곳이 있어요. 폴더째 지우면 마운트한 원래 폴더의 파일까지 지워져요."
        [ -z "$UNMOUNT_HELPS" ] || echo "먼저 마운트를 해제하고 다시 실행해 주세요. 마운트한 원래 폴더가 지울 폴더 밖에 있으면 그 파일은 남아요."
    fi
fi
# When the data folder stays, so does the prefix link in it. If the prefix was deleted above, the next run would
# take the link for one to a folder that is not there now, and never finish. A folder that was already empty may
# be where a drive goes, so then the link goes only if the folder is gone too, such as with the cache.
if [ "${LINKS[0]:-}" = "$BASE/prefix" ] && [ -L "$BASE/prefix" ] &&
    { [ -n "$PREFIX_EMPTIED" ] || { [ -n "$PREFIX_WAS_EMPTY" ] && [ ! -e "$BASE/prefix" ]; }; }; then
    # If the link cannot go, the empty folder must be there for the next run.
    if ! rm -f -- "$BASE/prefix"; then
        STATUS=1
        if mkdir -p -- "${REALS[0]}"; then
            echo "${REALS[0]} 에는 빈 폴더를 남겨 뒀어요. 데이터 폴더의 권한을 고치고 다시 실행해서 제거가 끝나면 지워도 돼요."
        fi
    fi
fi
# An earlier run deletes the link to a folder that it leaves, so there may still be data somewhere.
if [ -n "$NO_DATA" ]; then
    echo "$BASE 폴더가 없어서 지울 대화 데이터를 찾지 못했어요. 전에 다른 위치에 남긴 데이터가 있다면 그대로 있어요."
fi
# Only downloads, so not worth a question. An empty or missing folder is not worth a mention either.
if [ -n "$CACHE_REAL" ] && ! is_missing "$CACHE_REAL" && { [ -d "$CACHE_REAL" ] || [ ! -e "$CACHE_REAL" ]; } \
    && { ! entries="$(ls -A -- "$CACHE_REAL" 2>/dev/null)" || [ -n "$entries" ]; }; then
    echo "내려받은 설치 파일은 $CACHE_REAL 에 남아 있어요."
fi
echo "umu 실행 환경(~/.local/share/umu)은 다른 앱이 쓸 수 있어서 남겨 뒀어요."
if grep -qx 'UseOnTheSpot=True' "${XDG_CONFIG_HOME:-$HOME/.config}/fcitx5/conf/xim.conf" 2>/dev/null; then
    echo "fcitx5의 UseOnTheSpot 설정도 그대로 남아 있어요."
fi
exit "$STATUS"
