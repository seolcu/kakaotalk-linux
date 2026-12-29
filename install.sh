#!/usr/bin/env bash
# Installs KakaoTalk for this user. Needs no root, and changes nothing outside your home folder.
set -Eeuo pipefail

REPO=seolcu/kakaotalk-linux
RELEASE=v0.3.3
SETUP_URL=https://app-pc.kakaocdn.net/talk/win32/x64/KakaoTalk_Setup.exe
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE="${XDG_DATA_HOME:-$HOME/.local/share}/kakaotalk-linux"
BIN="$HOME/.local/bin"
APPS="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
ICONS="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/256x256/apps"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/kakaotalk-linux"

say() { printf '\n==> %s\n' "$1"; }
die() { printf '\n오류: %s\n' "$1" >&2; exit 1; }

# shellcheck source=versions.env
source "$SRC/versions.env"

fetch() { # url file sha256 (empty to skip the check)
    if [ ! -f "$2" ] || { [ -n "$3" ] && ! echo "$3  $2" | sha256sum -c --status -; }; then
        curl -fL --retry 3 --progress-bar -o "$2.part" "$1" ||
            die "$(basename "$2") 파일을 내려받지 못했어요. 인터넷 연결과 남은 디스크 공간을 확인하고 다시 실행해 주세요."
        mv "$2.part" "$2"
    fi
    if [ -n "$3" ]; then
        echo "$3  $2" | sha256sum -c --status - || die "$(basename "$2") 체크섬이 맞지 않아요. 다시 실행해 주세요."
    fi
}

say "설치 조건 확인"
[ "$(uname -m)" = x86_64 ] || die "x86_64 PC만 지원해요."
[ "$(id -u)" != 0 ] || die "root가 아닌 일반 사용자로 실행해 주세요."
for tool in curl tar sha256sum python3 install; do
    command -v "$tool" >/dev/null || die "$tool 이(가) 필요해요. 패키지 관리자로 설치해 주세요."
done
# Proton's wine starts its 32-bit loader first, so the tray's kakao-ctl (run outside the runtime) needs
# 32-bit glibc. Without it every tray command fails silently. Steam installs it, which hid this.
[ -e /lib/ld-linux.so.2 ] || die "32비트 glibc가 필요해요 (트레이 메뉴용).
  Fedora: sudo dnf install glibc.i686
  Ubuntu/Debian: sudo dpkg --add-architecture i386 && sudo apt update && sudo apt install libc6:i386
  Arch: multilib 저장소를 켜고 sudo pacman -S lib32-glibc"
# Not a pipe into grep -q: with pipefail, a long list kills fc-list with SIGPIPE and reads as no fonts.
[ -n "$(fc-list :lang=ko 2>/dev/null)" ] || printf '주의: 한글 글꼴이 없어요. Noto Sans CJK 글꼴 설치를 권해요.\n'

# The chat data may be on a drive that is not connected now, so neither delete the link nor install elsewhere.
for link in "$BASE" "$BASE/prefix"; do
    if [ -L "$link" ] && { [ ! -d "$link" ] || [ ! -r "$link" ] || [ ! -x "$link" ]; }; then
        die "대화 데이터 링크가 가리키는 폴더를 열 수 없어서 설치하지 않았어요.
  링크: $link -> $(readlink -- "$link")
  폴더가 다른 드라이브에 있다면 연결하고, 접근 권한도 확인한 뒤 다시 실행해 주세요.
  처음 설치라서 아직 없는 폴더라면 그 폴더를 먼저 만들고 다시 실행해 주세요.
  그 폴더의 대화 데이터가 필요 없다면 링크만 지우고 다시 실행하세요. 데이터 없이 새로 설치돼요.
    rm -- $(printf %q "$link")"
    fi
done

if [ -x "$BASE/kakaotalk-helper" ] && KAKAO_PREFIX="$BASE/prefix" "$BASE/kakaotalk-helper" running; then
    die "카카오톡을 먼저 종료한 뒤 다시 실행해 주세요."
fi

mkdir -p "$BASE" "$BIN" "$APPS" "$ICONS" "$CACHE"

say "umu-launcher $UMU_VERSION 받기"
fetch "https://github.com/Open-Wine-Components/umu-launcher/releases/download/$UMU_VERSION/umu-launcher-$UMU_VERSION-zipapp.tar" \
    "$CACHE/umu-$UMU_VERSION.tar" "$UMU_SHA256"
tar xf "$CACHE/umu-$UMU_VERSION.tar" -C "$BASE"

say "$PROTON_TAG 받기 (약 570MB)"
# The archive is deleted after unpacking, so one still in the cache means an earlier run was cut short.
if [ ! -f "$BASE/$PROTON_DIR/proton" ] || [ -f "$CACHE/$PROTON_TAG.tar.gz" ]; then
    fetch "https://github.com/GloriousEggroll/proton-ge-custom/releases/download/$PROTON_TAG/$PROTON_TAG-x86_64.tar.gz" \
        "$CACHE/$PROTON_TAG.tar.gz" "$PROTON_SHA256"
    # Unpack beside the target and rename, so an interrupted run never passes for a finished one.
    rm -rf -- "$BASE/proton.part" "${BASE:?}/$PROTON_DIR"
    mkdir "$BASE/proton.part"
    tar xzf "$CACHE/$PROTON_TAG.tar.gz" -C "$BASE/proton.part"
    mv "$BASE/proton.part/$PROTON_DIR" "$BASE/$PROTON_DIR"
    rmdir "$BASE/proton.part"
    rm -f -- "$CACHE/$PROTON_TAG.tar.gz"
fi

say "kakaotalk-linux 구성 요소 설치"
if [ -n "${KAKAOTALK_LINUX_ASSETS:-}" ]; then
    ASSETS="$KAKAOTALK_LINUX_ASSETS"
else
    ASSETS="$CACHE/assets-$RELEASE"
    mkdir -p "$ASSETS"
    for name in kakaotalk-helper kakao-ctl.exe comdlg32.dll win32u.so winex11.so riched20.dll SHA256SUMS; do
        fetch "https://github.com/$REPO/releases/download/$RELEASE/$name" "$ASSETS/$name" ""
    done
    (cd "$ASSETS" && sha256sum -c --status SHA256SUMS) || {
        rm -rf -- "$ASSETS" # Otherwise the next run would reuse the same bad files.
        die "구성 요소 체크섬이 맞지 않아요. 다시 실행해 주세요."
    }
fi
install -m 0755 "$ASSETS/kakaotalk-helper" "$BASE/kakaotalk-helper"
install -m 0644 "$ASSETS/kakao-ctl.exe" "$ASSETS/comdlg32.dll" "$BASE/"
install -m 0644 "$SRC/fonts/NotoEmoji-Regular.ttf" "$SRC/versions.env" "$BASE/"
# Patched Wine modules, built for exactly this Proton version: see wine-patches/.
install -m 0755 "$ASSETS/win32u.so" "$ASSETS/winex11.so" "$BASE/$PROTON_DIR/files/lib/wine/x86_64-unix/"
# The prefix's system32 links here, so this also replaces the DLL KakaoTalk loads.
install -m 0755 "$ASSETS/riched20.dll" "$BASE/$PROTON_DIR/files/lib/wine/x86_64-windows/"
install -m 0755 "$SRC/kakaotalk" "$BIN/kakaotalk"

APP="$BASE/prefix/drive_c/Program Files/Kakao/KakaoTalk/KakaoTalk.exe"
# The setup can write KakaoTalk.exe and still fail, so the file alone does not prove a finished setup.
SETUP_PENDING="$BASE/setup.pending"
if [ ! -f "$APP" ] || [ -e "$SETUP_PENDING" ]; then
    say "카카오 공식 설치 파일 받기"
    # Kakao publishes no checksum and updates this file in place, so never reuse an earlier copy.
    rm -f -- "$CACHE/KakaoTalk_Setup.exe"
    fetch "$SETUP_URL" "$CACHE/KakaoTalk_Setup.exe" ""
    say "카카오톡 설치 (처음에는 실행 환경도 받아서 몇 분 걸려요)"
    : > "$SETUP_PENDING"
    # winemenubuilder would add Wine's own menu entries and desktop shortcuts.
    WINEDLLOVERRIDES="winemenubuilder.exe=d" WINEPREFIX="$BASE/prefix" GAMEID=umu-kakaotalk STORE=none \
        PROTONPATH="$BASE/$PROTON_DIR" PROTON_USE_XALIA=0 \
        python3 -I "$BASE/umu/umu-run" "$CACHE/KakaoTalk_Setup.exe" /S ||
        die "카카오톡 설치에 실패했어요. 위에 나온 메시지를 확인해 주세요."
    [ -f "$APP" ] || die "카카오톡 설치에 실패했어요."
    rm -f -- "$SETUP_PENDING"
    rm -f -- "$CACHE/KakaoTalk_Setup.exe"
fi

"$BASE/kakaotalk-helper" extract-icon "$APP" "$ICONS/kakaotalk.png" || printf '주의: 아이콘을 만들지 못했어요.\n'
# Quote the path as the desktop entry spec asks: a home folder may contain spaces.
EXEC="${BIN//%/%%}/kakaotalk"
while IFS= read -r line; do
    [ "$line" != "Exec=@BIN@/kakaotalk" ] || line="Exec=\"$EXEC\""
    printf '%s\n' "$line"
done < "$SRC/kakaotalk.desktop" > "$APPS/kakaotalk.desktop"
chmod 0644 "$APPS/kakaotalk.desktop"
command -v update-desktop-database >/dev/null && update-desktop-database "$APPS" 2>/dev/null || true
command -v gtk-update-icon-cache >/dev/null && gtk-update-icon-cache -q "${ICONS%/256x256/apps}" 2>/dev/null || true

# fcitx5 offers XIM clients on-the-spot preedit only with UseOnTheSpot=True (off by default), so
# otherwise the syllable being composed shows in fcitx5's own popup instead of the message box.
# The style list is fixed when fcitx5 starts; KWin may own the process, so ask for a re-login.
enable_on_the_spot() { # config file
    mkdir -p "$(dirname "$1")" || return
    if grep -q '^UseOnTheSpot=' "$1" 2>/dev/null; then
        sed -i 's/^UseOnTheSpot=.*/UseOnTheSpot=True/' "$1"
    else
        # The file may lack a final newline; appending would then corrupt its last setting.
        [ ! -s "$1" ] || [ -z "$(tail -c 1 "$1")" ] || echo >> "$1" || return
        printf 'UseOnTheSpot=True\n' >> "$1"
    fi
}
FCITX_RELOGIN=
if command -v fcitx5 >/dev/null; then
    XIM_CONF="${XDG_CONFIG_HOME:-$HOME/.config}/fcitx5/conf/xim.conf"
    if ! grep -qx 'UseOnTheSpot=True' "$XIM_CONF" 2>/dev/null; then
        say "fcitx5 설정: 조합 중인 글자를 입력란 안에 표시"
        # KakaoTalk is installed by now, so a read-only config must not make this look like a failure.
        if enable_on_the_spot "$XIM_CONF"; then
            FCITX_RELOGIN=1
        else
            printf '주의: fcitx5 설정을 바꾸지 못했어요. %s 파일에 UseOnTheSpot=True를 직접 넣어 주세요.\n' "$XIM_CONF"
        fi
    fi
fi

say "설치 완료. 앱 메뉴에서 '카카오톡'을 실행하세요."
[ -z "$FCITX_RELOGIN" ] || printf '\nfcitx5 설정을 바꿨어요. 한글 조합이 입력란 안에 보이도록 한 번 로그아웃했다가 다시 로그인하세요.\n'
case "${XDG_CURRENT_DESKTOP:-}" in
    *GNOME*)
        if ! gdbus call --session --dest org.freedesktop.DBus --object-path /org/freedesktop/DBus \
            --method org.freedesktop.DBus.NameHasOwner org.kde.StatusNotifierWatcher 2>/dev/null | grep -q true; then
            printf '\nGNOME에서 트레이 아이콘을 보려면 "AppIndicator and KStatusNotifierItem Support" 확장이 필요해요.\n'
        fi
        ;;
esac
