#!/usr/bin/env bash
# Removes KakaoTalk and its local chat data. Keeps the shared umu runtime and the fcitx5 setting.
set -Eeuo pipefail

DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
BASE="$DATA/kakaotalk-linux"

read -r -p "카카오톡과 이 PC의 대화 데이터를 지울까요? 서버에 있는 대화는 지워지지 않아요. [y/N] " answer
[ "$answer" = y ] || [ "$answer" = Y ] || exit 0

if [ -x "$BASE/kakaotalk-helper" ] && KAKAO_PREFIX="$BASE/prefix" "$BASE/kakaotalk-helper" running; then
    echo "카카오톡을 먼저 종료한 뒤 다시 실행해 주세요."
    exit 1
fi
rm -rf -- "$BASE" "${XDG_CACHE_HOME:-$HOME/.cache}/kakaotalk-linux"
rm -f -- "$HOME/.local/bin/kakaotalk" "$DATA/applications/kakaotalk.desktop" \
    "$DATA/icons/hicolor/256x256/apps/kakaotalk.png"
echo "지웠어요. umu 실행 환경(~/.local/share/umu)은 다른 앱이 쓸 수 있어서 남겨 뒀어요."
if grep -qx 'UseOnTheSpot=True' "${XDG_CONFIG_HOME:-$HOME/.config}/fcitx5/conf/xim.conf" 2>/dev/null; then
    echo "fcitx5의 UseOnTheSpot 설정도 그대로 남아 있어요."
fi
