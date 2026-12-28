#!/usr/bin/env bash
# Removes KakaoTalk and its local chat data. Keeps the shared umu runtime and the fcitx5 setting.
set -Eeuo pipefail

DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
BASE="$DATA/kakaotalk-linux"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/kakaotalk-linux"

# rm removes a symlink but not the folder behind it, where the chat data may really be. That folder may
# also hold unrelated files, so show it and ask before emptying it. $BASE goes last: it leads to the prefix.
is_inside() { [ "$1" = "$2" ] || [[ "$1" == "${2%/}/"* ]]; } # path folder
LINKS=()
for path in "$BASE/prefix" "$BASE"; do
    [ -L "$path" ] || continue
    real="$(realpath -m -- "$path")"
    [ ! -L "$real" ] || continue # A link that loops leads to no data.
    # A prefix linked to somewhere inside the data folder goes with that folder.
    if [ "$path" != "$BASE" ] && is_inside "$real" "$(realpath -m -- "$BASE")"; then continue; fi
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
left() { LEFT+=("$1 ($2)"); } # path reason

EMPTIED=/dev/null
for path in "${LINKS[@]}"; do
    real="$(realpath -m -- "$path")"
    if is_inside "$real" "$EMPTIED"; then continue; fi # Went with the folder around it.
    if [ ! -d "$real" ]; then # Perhaps on a drive that is not mounted now.
        left "$real" "찾을 수 없어서 확인하지 못했어요"
        continue
    fi
    if ! entries="$(ls -A -- "$real")"; then
        left "$real" "읽을 수 없어서 확인하지 못했어요"
        STATUS=1
        continue
    fi
    [ -n "$entries" ] || continue
    if is_inside "$(realpath -m -- "$HOME")" "$real" || is_inside "$(realpath -m -- "$DATA")" "$real"; then
        # Emptying it would take the home folder or other apps' data along.
        left "$real" "다른 데이터도 있는 폴더라서 지우지 않았어요"
        continue
    fi
    printf '\n%s 안에 있는 항목:\n%s\n' "$real" "$entries"
    read -r -p "이 폴더의 내용을 모두 지울까요? 카카오톡과 관계없는 파일이 있다면 함께 지워져요. [y/N] " answer || answer=
    if [ "$answer" = y ] || [ "$answer" = Y ]; then
        EMPTIED="$real"
        if find "$real" -mindepth 1 -delete; then
            # The folder may be a mount point, or its parent may not be writable. Empty is good enough.
            rmdir -- "$real" 2>/dev/null || true
        else
            left "$real" "일부를 지우지 못했어요"
            STATUS=1
        fi
    else
        left "$real" "지우지 않았어요"
    fi
done

CACHE_REAL=
[ ! -L "$CACHE" ] || CACHE_REAL="$(realpath -m -- "$CACHE")"
for path in "$BASE" "$CACHE"; do
    rm -rf -- "$path" || { left "$path" "지우지 못했어요"; STATUS=1; }
done
for path in "$HOME/.local/bin/kakaotalk" "$DATA/applications/kakaotalk.desktop" \
    "$DATA/icons/hicolor/256x256/apps/kakaotalk.png"; do
    rm -f -- "$path" || { left "$path" "지우지 못했어요"; STATUS=1; }
done

if [ "${#LEFT[@]}" = 0 ]; then
    echo "지웠어요."
else
    printf '\n아래 위치를 뺀 나머지는 지웠어요. 대화 데이터가 남아 있을 수 있으니 확인하고 직접 지워 주세요.\n'
    printf '  %s\n' "${LEFT[@]}"
fi
# Only downloads, so not worth a question. An empty or missing folder is not worth a mention either.
if [ -d "$CACHE_REAL" ] && { ! entries="$(ls -A -- "$CACHE_REAL" 2>/dev/null)" || [ -n "$entries" ]; }; then
    echo "내려받은 설치 파일은 $CACHE_REAL 에 남아 있어요."
fi
echo "umu 실행 환경(~/.local/share/umu)은 다른 앱이 쓸 수 있어서 남겨 뒀어요."
if grep -qx 'UseOnTheSpot=True' "${XDG_CONFIG_HOME:-$HOME/.config}/fcitx5/conf/xim.conf" 2>/dev/null; then
    echo "fcitx5의 UseOnTheSpot 설정도 그대로 남아 있어요."
fi
exit "$STATUS"
