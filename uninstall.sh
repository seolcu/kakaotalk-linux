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
if [ -L "$BASE/prefix" ] && ! is_inside "$(realpath -m -- "$BASE/prefix")" "$(realpath -m -- "$BASE")"; then
    LINKS+=("$BASE/prefix")
fi
[ ! -L "$BASE" ] || LINKS+=("$BASE")
for path in "${LINKS[@]}"; do
    printf '데이터 폴더가 다른 위치로 연결돼 있어요: %s -> %s\n' "$path" "$(realpath -m -- "$path")"
done

read -r -p "카카오톡과 이 PC의 대화 데이터를 지울까요? 서버에 있는 대화는 지워지지 않아요. [y/N] " answer
[ "$answer" = y ] || [ "$answer" = Y ] || exit 0

if [ -x "$BASE/kakaotalk-helper" ] && KAKAO_PREFIX="$BASE/prefix" "$BASE/kakaotalk-helper" running; then
    echo "카카오톡을 먼저 종료한 뒤 다시 실행해 주세요."
    exit 1
fi

KEPT=()
for path in "${LINKS[@]}"; do
    real="$(realpath -m -- "$path")"
    if [ ! -d "$real" ]; then # Perhaps on a drive that is not mounted now.
        KEPT+=("$real")
        continue
    fi
    [ -n "$(ls -A -- "$real")" ] || continue
    if is_inside "$(realpath -m -- "$HOME")" "$real" || is_inside "$(realpath -m -- "$DATA")" "$real"; then
        KEPT+=("$real") # Emptying it would take the home folder or other apps' data along.
        continue
    fi
    printf '\n%s 안에 있는 항목:\n' "$real"
    ls -A -- "$real"
    read -r -p "이 폴더의 내용을 모두 지울까요? 카카오톡과 관계없는 파일이 있다면 함께 지워져요. [y/N] " answer || answer=
    if [ "$answer" = y ] || [ "$answer" = Y ]; then
        find "$real" -mindepth 1 -delete
        # The folder may be a mount point, or its parent may not be writable. Empty is good enough.
        rmdir -- "$real" 2>/dev/null || true
    else
        KEPT+=("$real")
    fi
done
CACHE_KEPT=
[ ! -L "$CACHE" ] || CACHE_KEPT="$(realpath -m -- "$CACHE")" # Downloads only, so not worth a question.

rm -rf -- "$BASE" "$CACHE"
rm -f -- "$HOME/.local/bin/kakaotalk" "$DATA/applications/kakaotalk.desktop" \
    "$DATA/icons/hicolor/256x256/apps/kakaotalk.png"
if [ "${#KEPT[@]}" = 0 ]; then
    echo "지웠어요."
else
    echo "카카오톡 메뉴와 실행 명령은 지웠지만, 연결된 아래 위치는 지우지 않았어요. 대화 데이터가 남아 있을 수 있으니 확인하고 직접 지워 주세요."
    printf '  %s\n' "${KEPT[@]}"
fi
[ -z "$CACHE_KEPT" ] || echo "내려받은 설치 파일은 $CACHE_KEPT 에 남아 있어요."
echo "umu 실행 환경(~/.local/share/umu)은 다른 앱이 쓸 수 있어서 남겨 뒀어요."
if grep -qx 'UseOnTheSpot=True' "${XDG_CONFIG_HOME:-$HOME/.config}/fcitx5/conf/xim.conf" 2>/dev/null; then
    echo "fcitx5의 UseOnTheSpot 설정도 그대로 남아 있어요."
fi
