#!/usr/bin/env bash
# Runs install.sh and uninstall.sh in throwaway home folders, with downloads and Proton stubbed out.
# Usage: tests/test-scripts.sh. Needs no network and never touches the real home folder.
# Tests with a bind mount make it in a namespace of their own, and are skipped where that is not allowed.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'chmod -R u+rwX "$TMP"; rm -rf -- "$TMP"' EXIT
[ "$(id -u)" != 0 ] || { echo "Run as a normal user: root ignores the permissions these tests set."; exit 1; }
FAILED=0

fail() { printf '    %s\n' "$1"; exit 1; }
has() { grep -qF -- "$1" "$OUT" || { cat "$OUT"; fail "expected in output: $1"; }; }
hasnt() { ! grep -qF -- "$1" "$OUT" || { cat "$OUT"; fail "unexpected in output: $1"; }; }
exists() { [ -e "$1" ] || fail "should still exist: $1"; }
gone() { [ ! -e "$1" ] && [ ! -L "$1" ] || fail "should be gone: $1"; }

stub() { # name, body on stdin
    { printf '#!/usr/bin/env bash\n'; cat; } > "$STUBS/$1"
    chmod +x "$STUBS/$1"
}

run() { # script, answers on stdin
    env -i HOME="$HOME" PATH="$STUBS:/usr/bin:/bin" LC_ALL=C.UTF-8 STUB_LOG="$LOG" SETUP_FAILS="${SETUP_FAILS:-}" \
        CURL_FAILS="${CURL_FAILS:-}" XDG_DATA_HOME="${TEST_DATA_HOME:-}" XDG_CACHE_HOME="${TEST_CACHE_HOME:-}" \
        KAKAOTALK_LINUX_ASSETS="${TEST_ASSETS-$T/assets}" "${MOUNT[@]}" bash "$1" > "$OUT" 2>&1
}

MOUNT=()
mounted() { # folder or existing file, where run must also show it
    unshare -rm mount --bind "$TMP" "$TMP" 2>/dev/null || exit 77
    if [ -f "$1" ]; then touch "$2"; else mkdir -p "$1" "$2"; fi
    # shellcheck disable=SC2016
    MOUNT=(unshare -rm bash -c 'mount --bind "$1" "$2" && shift 2 && exec "$@"' _ "$1" "$2")
}

setup() {
    T="$TMP/$1" OUT="$TMP/$1/out" LOG="$TMP/$1/log" STUBS="$TMP/$1/stubs"
    export HOME="$T/home folder"
    BASE="$HOME/.local/share/kakaotalk-linux"
    mkdir -p "$HOME" "$STUBS" "$T/src" "$T/assets"
    : > "$LOG"

    stub uname <<< 'echo x86_64'
    stub id <<< 'echo 1000'
    stub fc-list <<< 'echo "/fonts/ko.ttc: Noto Sans CJK KR"'
    stub gdbus <<< 'echo true'
    stub curl << 'STUB'
[ -z "$CURL_FAILS" ] || exit 22
echo curl >> "$STUB_LOG"
while [ "$1" != -o ]; do shift; done
echo setup > "$2"
STUB
    # Stands in for umu-run running Kakao's setup, which writes the program before it is finished.
    stub python3 << 'STUB'
echo setup >> "$STUB_LOG"
app="$WINEPREFIX/drive_c/Program Files/Kakao/KakaoTalk"
mkdir -p "$(readlink -m "$WINEPREFIX")" "$app" # umu also makes the folder that a broken link leads to.
echo exe > "$app/KakaoTalk.exe"
[ -z "$SETUP_FAILS" ] || exit 1
echo done > "$app/finished"
STUB
}

prepare_install() {
    local asset proton=GE-Test umu
    cp -R "$ROOT/fonts" "$ROOT/kakaotalk" "$ROOT/kakaotalk.desktop" "$T/src/"
    # The 32-bit loader check uses an absolute path, which a test machine may lack.
    sed 's|/lib/ld-linux.so.2|/bin/sh|' "$ROOT/install.sh" > "$T/src/install.sh"
    for asset in kakao-ctl.exe comdlg32.dll win32u.so winex11.so riched20.dll; do echo x > "$T/assets/$asset"; done
    printf '#!/bin/sh\n[ "$1" != running ]\n' > "$T/assets/kakaotalk-helper"
    umu="$HOME/.cache/kakaotalk-linux/umu-1.tar"
    mkdir -p "$BASE/$proton/files/lib/wine/"{x86_64-unix,x86_64-windows} "${umu%/*}" "$T/umu"
    touch "$BASE/$proton/proton" "$T/umu/umu-run"
    tar cf "$umu" -C "$T" umu
    cat > "$T/src/versions.env" <<ENV
UMU_VERSION=1
UMU_SHA256=$(sha256sum "$umu" | cut -d' ' -f1)
PROTON_DIR=$proton
PROTON_TAG=$proton
PROTON_SHA256=none
ENV
}

setups() { grep -c '^setup$' "$LOG" || true; }

test_install_retries_failed_setup() {
    prepare_install
    ! SETUP_FAILS=1 run "$T/src/install.sh" || fail "install passed though the setup failed"
    has "카카오톡 설치에 실패했어요"
    exists "$BASE/prefix/drive_c/Program Files/Kakao/KakaoTalk/KakaoTalk.exe"
    # A retry that cannot even download the setup must not make the next one skip it.
    ! CURL_FAILS=1 run "$T/src/install.sh" || fail "install passed though the download failed"
    run "$T/src/install.sh" || { cat "$OUT"; fail "retry failed"; }
    has "설치 완료"
    [ "$(setups)" = 2 ] || fail "setup ran $(setups) times, not 2"
    exists "$BASE/prefix/drive_c/Program Files/Kakao/KakaoTalk/finished"
    run "$T/src/install.sh" || fail "reinstall failed"
    [ "$(setups)" = 2 ] || fail "a finished setup ran again"
}

test_install_keeps_existing_kakaotalk() { # Installed before setup.pending existed.
    prepare_install
    mkdir -p "$BASE/prefix/drive_c/Program Files/Kakao/KakaoTalk"
    echo exe > "$BASE/prefix/drive_c/Program Files/Kakao/KakaoTalk/KakaoTalk.exe"
    echo old > "$HOME/.cache/kakaotalk-linux/KakaoTalk_Setup.exe" # v0.3.2 left this after a good install.
    run "$T/src/install.sh" || { cat "$OUT"; fail "install failed"; }
    [ "$(setups)" = 0 ] || fail "setup ran over a working KakaoTalk"
}

test_install_finds_many_fonts() {
    prepare_install
    stub fc-list <<< 'for i in {1..20000}; do echo "/fonts/$i.ttc: Noto Sans CJK KR" || exit 141; done'
    run "$T/src/install.sh" || { cat "$OUT"; fail "install failed"; }
    hasnt "한글 글꼴이 없어요"
}

test_install_warns_without_fonts() {
    prepare_install
    stub fc-list <<< 'exit 0'
    run "$T/src/install.sh" || { cat "$OUT"; fail "install failed"; }
    has "한글 글꼴이 없어요"
}

prepare_uninstall() { # data folder, prefix folder
    mkdir -p "$1" "$2/drive_c" "$HOME/.local/bin" "$HOME/.local/share" "$HOME/.cache/kakaotalk-linux"
    echo chat > "$2/drive_c/chat.db"
    touch "$1/versions.env" "$HOME/.local/bin/kakaotalk"
    [ "$1" = "$BASE" ] || ln -s "$1" "$BASE"
    [ "$2" = "$1/prefix" ] || ln -s "$2" "$BASE/prefix"
}

test_uninstall_plain() {
    prepare_uninstall "$BASE" "$BASE/prefix"
    run "$ROOT/uninstall.sh" <<< y || fail "uninstall failed"
    gone "$BASE"
    gone "$HOME/.local/bin/kakaotalk"
    gone "$HOME/.cache/kakaotalk-linux"
    has "지웠어요."
    hasnt "연결"
}

test_uninstall_cancel() {
    prepare_uninstall "$T/disk" "$T/disk/prefix"
    run "$ROOT/uninstall.sh" <<< n || fail "uninstall failed"
    has "$T/disk"
    exists "$BASE/prefix/drive_c/chat.db"
    exists "$HOME/.local/bin/kakaotalk"
}

test_uninstall_linked_data_confirmed() {
    prepare_uninstall "$T/my disk" "$T/my disk/prefix"
    touch "$T/my disk/.hidden"
    stub find <<< 'exit 127' # Not installed everywhere, such as in a minimal openSUSE.
    run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "uninstall failed"
    has "$T/my disk"
    gone "$T/my disk"
    gone "$BASE"
    has "지웠어요."
    hasnt "아래 위치"
}

test_uninstall_linked_data_declined() {
    prepare_uninstall "$T/disk" "$T/disk/prefix"
    touch "$T/disk/family-photo.jpg"
    run "$ROOT/uninstall.sh" <<< y || fail "uninstall failed" # No second answer means no.
    has "family-photo.jpg"
    exists "$T/disk/prefix/drive_c/chat.db"
    exists "$T/disk/family-photo.jpg"
    gone "$BASE"
    has "$T/disk (지우지 않았어요)"
    ! grep -q '^지웠어요' "$OUT" || fail "claims the data is deleted"
}

test_uninstall_linked_prefix() {
    prepare_uninstall "$BASE" "$T/prefix"
    mkdir "$T/outside"
    touch "$T/outside/file"
    ln -s "$T/outside" "$T/prefix/drive_c/link"
    run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "uninstall failed"
    gone "$T/prefix"
    gone "$BASE"
    exists "$T/outside/file"
    hasnt "아래 위치"
}

test_uninstall_linked_data_and_prefix() {
    prepare_uninstall "$T/disk" "$T/prefix"
    run "$ROOT/uninstall.sh" <<< $'y\nn\ny' || fail "uninstall failed"
    exists "$T/prefix/drive_c/chat.db"
    gone "$T/disk"
    has "  $T/prefix"
}

test_uninstall_prefix_linked_inside_data() { # Goes with the data folder, so there is nothing to ask.
    prepare_uninstall "$BASE" "$BASE/real-prefix"
    run "$ROOT/uninstall.sh" <<< y || fail "uninstall failed"
    gone "$BASE"
    hasnt "연결"
}

test_uninstall_never_empties_home() {
    prepare_uninstall "$BASE" "$HOME"
    run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "uninstall failed"
    exists "$HOME/drive_c/chat.db"
    has "  $HOME (다른 데이터도 있는 폴더라서 지우지 않았어요)"
}

test_uninstall_missing_target() {
    prepare_uninstall "$T/disk" "$T/disk/prefix"
    mv "$T/disk" "$T/unmounted"
    run "$ROOT/uninstall.sh" <<< y || fail "uninstall failed"
    has "$T/disk (찾을 수 없어서 확인하지 못했어요)"
}

test_uninstall_linked_cache() {
    prepare_uninstall "$BASE" "$BASE/prefix"
    rmdir "$HOME/.cache/kakaotalk-linux"
    mkdir "$T/cache"
    touch "$T/cache/umu-1.tar"
    ln -s "$T/cache" "$HOME/.cache/kakaotalk-linux"
    run "$ROOT/uninstall.sh" <<< y || fail "uninstall failed"
    exists "$T/cache"
    has "내려받은 설치 파일은 $T/cache"
}

test_uninstall_goes_on_after_delete_error() { # Such as lost+found at the root of a drive.
    prepare_uninstall "$T/disk" "$T/disk/prefix"
    mkdir "$T/disk/lost+found"
    touch "$T/disk/lost+found/entry"
    chmod 500 "$T/disk/lost+found"
    ! run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "exit code hides the error"
    gone "$T/disk/prefix"
    gone "$BASE"
    gone "$HOME/.local/bin/kakaotalk"
    gone "$HOME/.cache/kakaotalk-linux"
    exists "$T/disk/lost+found/entry"
    has "$T/disk (일부를 지우지 못했어요)"
    ! grep -q '^지웠어요' "$OUT" || fail "claims the data is deleted"
}

test_uninstall_goes_on_after_plain_delete_error() {
    prepare_uninstall "$BASE" "$BASE/prefix"
    chmod 500 "$BASE/prefix/drive_c"
    ! run "$ROOT/uninstall.sh" <<< y || fail "exit code hides the error"
    gone "$HOME/.local/bin/kakaotalk"
    exists "$BASE/prefix/drive_c/chat.db"
    has "$BASE (지우지 못했어요)"
    ! grep -q '^지웠어요' "$OUT" || fail "claims the data is deleted"
}

test_uninstall_unreadable_target() {
    prepare_uninstall "$T/disk" "$T/disk/prefix"
    chmod 000 "$T/disk"
    ! run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "exit code hides the error"
    chmod 700 "$T/disk"
    exists "$T/disk/prefix/drive_c/chat.db"
    gone "$HOME/.local/bin/kakaotalk"
    has "$T/disk (읽을 수 없어서 확인하지 못했어요)"
    ! grep -q '^지웠어요' "$OUT" || fail "claims the data is deleted"
}

test_uninstall_without_answer() {
    prepare_uninstall "$BASE" "$BASE/prefix"
    run "$ROOT/uninstall.sh" < /dev/null || fail "no answer should mean no, not an error"
    exists "$BASE/prefix/drive_c/chat.db"
    exists "$HOME/.local/bin/kakaotalk"
}

test_uninstall_prefix_linked_around_data() {
    prepare_uninstall "$T/outer/inner" "$T/outer"
    run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "uninstall failed"
    gone "$T/outer"
    has "지웠어요."
    hasnt "아래 위치"
}

# Ubuntu 26.04 has the realpath from uutils, which fails for links that loop. GNU prints the path.
stub_uutils_realpath() {
    stub realpath << 'STUB'
path="${*: -1}"
if [ -L "$path" ] && [ ! -e "$path" ]; then
    echo "realpath: $path: Too many levels of symbolic links" >&2
    exit 1
fi
PATH=/usr/bin:/bin exec realpath "$@"
STUB
}

test_uninstall_looping_links() {
    stub_uutils_realpath
    prepare_uninstall "$BASE" "$BASE/prefix"
    rm -r "$BASE" "$HOME/.cache/kakaotalk-linux"
    ln -s "$BASE" "$BASE"
    ln -s "$HOME/.cache/kakaotalk-linux" "$HOME/.cache/kakaotalk-linux"
    run "$ROOT/uninstall.sh" <<< y || fail "uninstall failed"
    gone "$BASE"
    gone "$HOME/.cache/kakaotalk-linux"
    has "지웠어요."
    hasnt "연결"
    hasnt "남아 있어요"
}

test_uninstall_missing_cache_target() {
    prepare_uninstall "$BASE" "$BASE/prefix"
    rmdir "$HOME/.cache/kakaotalk-linux"
    ln -s "$T/nowhere" "$HOME/.cache/kakaotalk-linux"
    run "$ROOT/uninstall.sh" <<< y || fail "uninstall failed"
    hasnt "내려받은 설치 파일"
}

test_uninstall_looping_cache_and_linked_data() {
    stub_uutils_realpath
    prepare_uninstall "$T/disk" "$T/disk/prefix"
    rmdir "$HOME/.cache/kakaotalk-linux"
    ln -s other "$HOME/.cache/kakaotalk-linux"
    ln -s kakaotalk-linux "$HOME/.cache/other"
    run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "uninstall failed"
    gone "$T/disk"
    gone "$BASE"
    gone "$HOME/.local/bin/kakaotalk"
    gone "$HOME/.cache/kakaotalk-linux"
    has "지웠어요."
}

test_uninstall_looping_prefix() {
    stub_uutils_realpath
    prepare_uninstall "$BASE" "$BASE/prefix"
    rm -r "$BASE/prefix"
    ln -s prefix "$BASE/prefix"
    run "$ROOT/uninstall.sh" <<< y || fail "uninstall failed"
    gone "$BASE"
    has "지웠어요."
}

test_uninstall_relative_link_chain() {
    prepare_uninstall "$BASE" "$BASE/prefix"
    mkdir "$T/real" "$T/links"
    mv "$BASE" "$T/real/data"
    ln -s "$T/real" "$T/links/dir"
    ln -s dir/data/ "$T/links/data"
    ln -s ../../../links/data "$BASE"
    run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "uninstall failed"
    has "$BASE -> $T/real/data"
    gone "$T/real/data"
    gone "$BASE"
    has "지웠어요."
}

declined_is_kept() { # chat data folder
    exists "$1/drive_c/chat.db"
    gone "$HOME/.local/bin/kakaotalk"
    has "(지우지 않았어요)"
    ! grep -q '^지웠어요' "$OUT" || fail "claims the data is deleted"
}

test_uninstall_declined_inside_cache() {
    prepare_uninstall "$HOME/.cache/kakaotalk-linux/data" "$HOME/.cache/kakaotalk-linux/data/prefix"
    run "$ROOT/uninstall.sh" <<< $'y\nn' || fail "uninstall failed"
    declined_is_kept "$HOME/.cache/kakaotalk-linux/data/prefix"
    has "$HOME/.cache/kakaotalk-linux (지우지 않은 폴더가 들어 있어서 남겨 뒀어요)"
}

test_uninstall_declined_is_cache() {
    prepare_uninstall "$BASE" "$HOME/.cache/kakaotalk-linux"
    run "$ROOT/uninstall.sh" <<< $'y\nn' || fail "uninstall failed"
    declined_is_kept "$HOME/.cache/kakaotalk-linux"
    gone "$BASE"
}

test_uninstall_declined_around_cache() {
    prepare_uninstall "$BASE" "$HOME/.cache"
    touch "$HOME/.cache/kakaotalk-linux/file"
    run "$ROOT/uninstall.sh" <<< $'y\nn' || fail "uninstall failed"
    declined_is_kept "$HOME/.cache"
    exists "$HOME/.cache/kakaotalk-linux/file"
}

test_uninstall_declined_through_linked_cache_parent() { # The same folder under two names.
    prepare_uninstall "$BASE" "$BASE/prefix"
    mv "$HOME/.cache" "$T/cache"
    ln -s "$T/cache" "$HOME/.cache"
    mv "$BASE/prefix" "$T/cache/kakaotalk-linux/prefix"
    ln -s "$T/cache/kakaotalk-linux/prefix" "$BASE/prefix"
    run "$ROOT/uninstall.sh" <<< $'y\nn' || fail "uninstall failed"
    declined_is_kept "$T/cache/kakaotalk-linux/prefix"
}

test_uninstall_declined_around_data() { # The second folder is part of the one already declined.
    prepare_uninstall "$T/outer/inner" "$T/outer"
    run "$ROOT/uninstall.sh" <<< $'y\nn\ny' || fail "uninstall failed"
    declined_is_kept "$T/outer"
    exists "$T/outer/inner/versions.env"
}

test_uninstall_deletes_no_folder_as_launcher() {
    prepare_uninstall "$BASE" "$BASE/prefix"
    rm "$HOME/.local/bin/kakaotalk"
    mkdir "$HOME/.local/bin/kakaotalk"
    touch "$HOME/.local/bin/kakaotalk/file"
    ! run "$ROOT/uninstall.sh" <<< y || fail "exit code hides the error"
    exists "$HOME/.local/bin/kakaotalk/file"
}

hidden_is_reported() { # folder to lock, then each path in it that must be reported
    local folder="$1" path
    shift
    prepare_uninstall "$BASE" "$BASE/prefix"
    mkdir -p "$HOME/.local/share/applications" "$HOME/.local/share/icons/hicolor/256x256/apps"
    touch "$HOME/.local/share/applications/kakaotalk.desktop" \
        "$HOME/.local/share/icons/hicolor/256x256/apps/kakaotalk.png"
    chmod 000 "$folder"
    ! run "$ROOT/uninstall.sh" <<< y || fail "exit code hides the error"
    chmod 700 "$folder"
    ! grep -q '^지웠어요' "$OUT" || fail "claims the data is deleted"
    for path in "$@"; do
        exists "$path"
        has "  $path (접근할 수 없어서 확인하지 못했어요)"
    done
    [ "$(grep -c '^  ' "$OUT")" = "$#" ] || { cat "$OUT"; fail "reported more than $# paths"; }
}

test_uninstall_hidden_data_folder() {
    hidden_is_reported "$HOME/.local/share" "$BASE" "$HOME/.local/share/applications/kakaotalk.desktop" \
        "$HOME/.local/share/icons/hicolor/256x256/apps/kakaotalk.png"
    exists "$BASE/prefix/drive_c/chat.db"
    gone "$HOME/.local/bin/kakaotalk"
    gone "$HOME/.cache/kakaotalk-linux"
}

test_uninstall_hidden_launcher() {
    hidden_is_reported "$HOME/.local/bin" "$HOME/.local/bin/kakaotalk"
    gone "$BASE"
}

test_uninstall_hidden_menu_entry() {
    hidden_is_reported "$HOME/.local/share/applications" "$HOME/.local/share/applications/kakaotalk.desktop"
    gone "$BASE"
}

test_uninstall_hidden_icon() { # The locked folder is not the one right above the file.
    hidden_is_reported "$HOME/.local/share/icons" "$HOME/.local/share/icons/hicolor/256x256/apps/kakaotalk.png"
    gone "$BASE"
}

test_uninstall_hidden_cache() {
    hidden_is_reported "$HOME/.cache" "$HOME/.cache/kakaotalk-linux"
    gone "$BASE"
}

test_uninstall_hidden_link_targets() {
    prepare_uninstall "$T/locked/disk" "$T/locked/disk/prefix"
    rmdir "$HOME/.cache/kakaotalk-linux"
    mkdir "$T/locked/cache"
    touch "$T/locked/cache/umu-1.tar"
    ln -s "$T/locked/cache" "$HOME/.cache/kakaotalk-linux"
    chmod 000 "$T/locked"
    ! run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "exit code hides the error"
    chmod 700 "$T/locked"
    exists "$T/locked/disk/prefix/drive_c/chat.db"
    has "$T/locked/disk (접근할 수 없어서 확인하지 못했어요)"
    has "내려받은 설치 파일은 $T/locked/cache"
}

test_uninstall_not_installed() {
    run "$ROOT/uninstall.sh" <<< y || fail "uninstall failed"
    [ "$(cat "$OUT")" = "실행 파일과 메뉴 항목은 남아 있지 않아요.
$BASE 폴더가 없어서 지울 대화 데이터를 찾지 못했어요. 전에 다른 위치에 남긴 데이터가 있다면 그대로 있어요.
umu 실행 환경(~/.local/share/umu)은 다른 앱이 쓸 수 있어서 남겨 뒀어요." ] || { cat "$OUT"; fail "wrong output"; }
    # Folders on the way that are a file, or a link that loops, hold nothing either.
    touch "$HOME/.local"
    ln -s .cache "$HOME/.cache"
    run "$ROOT/uninstall.sh" <<< y || { cat "$OUT"; fail "uninstall failed"; }
    has "$BASE 폴더가 없어서"
    hasnt "아래 위치"
}

test_uninstall_target_name_ends_with_newline() {
    prepare_uninstall "$T/disk"$'\n' "$T/disk"$'\n/prefix'
    mkdir "$T/disk"
    touch "$T/disk/family-photo.jpg"
    ! run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "exit code hides the error"
    exists "$T/disk/family-photo.jpg"
    exists "$BASE/prefix/drive_c/chat.db"
    exists "$HOME/.local/bin/kakaotalk"
    has "아무것도 지우지 않았어요"
    # Nor may the other folder be emptied while the real one is not mounted.
    mv "$T/disk"$'\n' "$T/unmounted"
    ! run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "exit code hides the error"
    exists "$T/disk/family-photo.jpg"
}

# ~/.cache is linked to a folder whose name ends with a newline, and the chat data is in there.
declined_in_newline_cache() { # link to that folder
    rmdir "$HOME/.cache/kakaotalk-linux" "$HOME/.cache"
    mkdir -p "$T/cache"$'\n'/kakaotalk-linux
    ln -s "$1" "$HOME/.cache"
    prepare_uninstall "$BASE" "$T/cache"$'\n'/kakaotalk-linux/prefix
    run "$ROOT/uninstall.sh" <<< $'y\nn' || fail "uninstall failed"
    declined_is_kept "$T/cache"$'\n'/kakaotalk-linux/prefix
    has "$HOME/.cache/kakaotalk-linux (지우지 않은 폴더가 들어 있어서 남겨 뒀어요)"
}

test_uninstall_declined_in_newline_cache() {
    mkdir "$HOME/.cache" "$HOME/.cache/kakaotalk-linux"
    declined_in_newline_cache "$T/cache"$'\n'
}

test_uninstall_declined_behind_newline_link() { # readlink output loses the newline too.
    mkdir "$HOME/.cache" "$HOME/.cache/kakaotalk-linux"
    ln -s "cache"$'\n' "$T/hop"$'\n'
    declined_in_newline_cache "$T/hop"$'\n'
}

test_uninstall_declined_around_cache_behind_newline_link() {
    rmdir "$HOME/.cache/kakaotalk-linux" 2>/dev/null || true
    mkdir -p "$T/prefix/cache/kakaotalk-linux"
    touch "$T/prefix/cache/kakaotalk-linux/file"
    ln -s "$T/prefix/cache" "$T/hop"$'\n'
    ln -s "$T/hop"$'\n' "$HOME/.cache"
    prepare_uninstall "$BASE" "$T/prefix"
    run "$ROOT/uninstall.sh" <<< $'y\nn' || fail "uninstall failed"
    declined_is_kept "$T/prefix"
    exists "$T/prefix/cache/kakaotalk-linux/file"
}

test_uninstall_never_empties_around_home_behind_newline_link() {
    mkdir "$T/outer"
    mv "$HOME" "$T/outer/home"
    mkdir "$T/local" # Outside, so that only the home folder is in the way.
    ln -s "$T/local" "$T/outer/home/.local"
    ln -s "$T/outer/home" "$T/hop"$'\n'
    ln -s "$T/hop"$'\n' "$HOME"
    prepare_uninstall "$BASE" "$T/outer"
    run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "uninstall failed"
    exists "$T/outer/drive_c/chat.db"
    has "  $T/outer (다른 데이터도 있는 폴더라서 지우지 않았어요)"
}

# A second run must not claim that data it never saw is deleted.
unverified_stays_reported() { # link that must stay, target to report
    run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "uninstall failed"
    [ -L "$1" ] || fail "link should stay: $1"
    gone "$HOME/.local/bin/kakaotalk"
    run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "second run failed"
    has "  $2 (찾을 수 없어서 확인하지 못했어요)"
    ! grep -q '^지웠어요' "$OUT" || fail "claims the data is deleted"
}

test_uninstall_keeps_link_to_missing_data() {
    prepare_uninstall "$T/disk" "$T/disk/prefix"
    mv "$T/disk" "$T/unmounted"
    unverified_stays_reported "$BASE" "$T/disk"
    # Once the folder is back, everything can be deleted.
    mv "$T/unmounted" "$T/disk"
    run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "uninstall failed"
    gone "$T/disk"
    gone "$BASE"
    has "지웠어요."
}

test_uninstall_keeps_link_to_missing_prefix() {
    prepare_uninstall "$BASE" "$T/prefix"
    mv "$T/prefix" "$T/unmounted"
    unverified_stays_reported "$BASE/prefix" "$T/prefix"
}

test_uninstall_keeps_missing_prefix_link_in_linked_data() {
    prepare_uninstall "$T/disk" "$T/prefix"
    mv "$T/prefix" "$T/unmounted"
    unverified_stays_reported "$BASE/prefix" "$T/prefix"
    [ -L "$BASE" ] || fail "data link should stay"
}

test_uninstall_keeps_link_to_hidden_data() {
    prepare_uninstall "$T/locked/disk" "$T/locked/disk/prefix"
    chmod 000 "$T/locked"
    ! run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "exit code hides the error"
    ! run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "second run hides the error"
    chmod 700 "$T/locked"
    [ -L "$BASE" ] || fail "data link should stay"
    ! grep -q '^지웠어요' "$OUT" || fail "claims the data is deleted"
}

test_uninstall_keeps_link_to_unreadable_data() {
    prepare_uninstall "$T/disk" "$T/disk/prefix"
    chmod 000 "$T/disk"
    ! run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "exit code hides the error"
    ! run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "second run hides the error"
    chmod 700 "$T/disk"
    [ -L "$BASE" ] || fail "data link should stay"
    ! grep -q '^지웠어요' "$OUT" || fail "claims the data is deleted"
}

test_uninstall_link_through_file() {
    prepare_uninstall "$BASE" "$BASE/prefix"
    rm -r "$BASE"
    touch "$T/file"
    ln -s "$T/file/" "$BASE"
    ! run "$ROOT/uninstall.sh" <<< y || fail "exit code hides the error"
    exists "$HOME/.local/bin/kakaotalk"
    has "폴더가 아닌 파일"
    hasnt "줄바꿈"
}

test_uninstall_cache_linked_to_file() {
    prepare_uninstall "$BASE" "$BASE/prefix"
    rmdir "$HOME/.cache/kakaotalk-linux"
    touch "$T/file"
    ln -s "$T/file" "$HOME/.cache/kakaotalk-linux"
    run "$ROOT/uninstall.sh" <<< y || fail "uninstall failed"
    exists "$T/file"
    hasnt "내려받은 설치 파일"
}

# The chat data and the home folder are both in the folder that is also this app's cache folder.
home_in_cache() { # link to the home folder
    local folder="$T/x/kakaotalk-linux"
    mkdir -p "$folder/home" "$T/d"
    echo chat > "$folder/chat.db"
    touch "$folder/home/photo"
    rmdir "$HOME"
    ln -s "$1" "$HOME"
    ln -s "$folder" "$T/d/kakaotalk-linux"
    TEST_DATA_HOME="$T/d" TEST_CACHE_HOME="$T/x" run "$ROOT/uninstall.sh" <<< $'y\nn' || fail "uninstall failed"
    exists "$folder/chat.db"
    exists "$folder/home/photo"
    has "다른 데이터도 있는 폴더라서 지우지 않았어요"
    ! grep -q '^지웠어요' "$OUT" || fail "claims the data is deleted"
}

test_uninstall_refused_cache_around_home() {
    home_in_cache "$T/x/kakaotalk-linux/home"
}

test_uninstall_refused_cache_around_home_behind_newline_link() {
    ln -s "$T/x/kakaotalk-linux/home" "$T/hop"$'\n'
    home_in_cache "$T/hop"$'\n'
}

test_uninstall_refused_folder_keeps_cache_behind_newline_link() {
    mkdir "$T/outer" "$T/local" # ~/.local is outside, so that only the home folder is in the way.
    mv "$HOME" "$T/outer/home"
    ln -s "$T/local" "$T/outer/home/.local"
    ln -s "$T/outer/home" "$T/hop"$'\n'
    ln -s "$T/hop"$'\n' "$HOME"
    prepare_uninstall "$BASE" "$T/outer"
    touch "$HOME/.cache/kakaotalk-linux/umu-1.tar"
    run "$ROOT/uninstall.sh" <<< $'y\nn' || fail "uninstall failed"
    exists "$T/outer/drive_c/chat.db"
    exists "$T/outer/home/.cache/kakaotalk-linux/umu-1.tar"
}

test_uninstall_never_empties_around_data_behind_newline_link() {
    mkdir -p "$T/outer/share" "$HOME/.local"
    ln -s "$T/outer/share" "$T/hop"$'\n'
    ln -s "$T/hop"$'\n' "$HOME/.local/share"
    prepare_uninstall "$BASE" "$T/outer"
    run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "uninstall failed"
    exists "$T/outer/drive_c/chat.db"
    exists "$T/outer/share/kakaotalk-linux/versions.env"
    has "  $T/outer (다른 데이터도 있는 폴더라서 지우지 않았어요)"
}

test_uninstall_keeps_launcher_in_declined_folder_behind_newline_link() {
    mkdir -p "$T/prefix/bin" "$HOME/.local"
    ln -s "$T/prefix/bin" "$T/hop"$'\n'
    ln -s "$T/hop"$'\n' "$HOME/.local/bin"
    prepare_uninstall "$BASE" "$T/prefix"
    run "$ROOT/uninstall.sh" <<< $'y\nn' || fail "uninstall failed"
    exists "$T/prefix/bin/kakaotalk"
    has "kakaotalk (지우지 않은 폴더 안에 있어서 남겨 뒀어요)"
}

# With XDG_DATA_HOME and XDG_CACHE_HOME set to one folder, the data folder is also the cache folder.
unverified_stays_in_shared_folder() { # link
    TEST_DATA_HOME="$T/x" TEST_CACHE_HOME="$T/x" run "$ROOT/uninstall.sh" <<< y || fail "uninstall failed"
    [ -L "$1" ] || fail "link should stay: $1"
    TEST_DATA_HOME="$T/x" TEST_CACHE_HOME="$T/x" run "$ROOT/uninstall.sh" <<< y || fail "second run failed"
    has "$T/nowhere (찾을 수 없어서 확인하지 못했어요)"
    ! grep -q '^지웠어요' "$OUT" || fail "claims the data is deleted"
}

test_uninstall_keeps_data_link_that_is_also_the_cache() {
    mkdir "$T/x"
    ln -s "$T/nowhere" "$T/x/kakaotalk-linux"
    unverified_stays_in_shared_folder "$T/x/kakaotalk-linux"
}

test_uninstall_keeps_prefix_link_in_folder_that_is_also_the_cache() {
    mkdir -p "$T/x/kakaotalk-linux"
    ln -s "$T/nowhere" "$T/x/kakaotalk-linux/prefix"
    unverified_stays_in_shared_folder "$T/x/kakaotalk-linux/prefix"
}

# A bind mount shows the declined folder at a second path, through which it must not be deleted.
declined_through_mount() { # chat data folder, answers
    local status=0
    run "$ROOT/uninstall.sh" <<< "$2" || status=$?
    declined_is_kept "$1"
    [ "$status" = 0 ] || { cat "$OUT"; fail "uninstall failed"; }
    has "(지우지 않은 폴더가 들어 있어서 남겨 뒀어요)"
}

test_uninstall_declined_in_mounted_data() {
    mounted "$T/disk" "$T/mnt"
    prepare_uninstall "$T/disk" "$T/disk/real"
    rm "$BASE/prefix"
    ln -s "$T/mnt/real" "$BASE/prefix"
    declined_through_mount "$T/disk/real" $'y\nn\ny'
}

test_uninstall_declined_mount_of_folder_in_linked_data() {
    mounted "$T/disk/real" "$T/mnt"
    prepare_uninstall "$T/disk" "$T/disk/real"
    rm "$BASE/prefix"
    ln -s "$T/mnt" "$BASE/prefix"
    declined_through_mount "$T/disk/real" $'y\nn\ny'
}

test_uninstall_declined_mount_of_folder_in_data() {
    mounted "$BASE/real" "$T/my 1\\2 disk" # mountinfo escapes such names.
    prepare_uninstall "$BASE" "$BASE/real"
    ln -s "$T/my 1\\2 disk" "$BASE/prefix.new"
    mv -T "$BASE/prefix.new" "$BASE/prefix"
    declined_through_mount "$BASE/real" $'y\nn'
}

test_uninstall_declined_folder_with_mount_from_data() {
    mounted "$BASE/drive_c" "$T/prefix/drive_c"
    prepare_uninstall "$BASE" "$T/prefix"
    mv "$T/prefix/drive_c/chat.db" "$BASE/drive_c/" # The same place, once mounted.
    run "$ROOT/uninstall.sh" <<< $'y\nn' || fail "uninstall failed"
    exists "$BASE/drive_c/chat.db"
    has "$BASE (지우지 않은 폴더가 들어 있어서 남겨 뒀어요)"
}

test_uninstall_declined_folder_mounted_in_cache() {
    mounted "$T/prefix/drive_c" "$HOME/.cache/kakaotalk-linux/mnt"
    prepare_uninstall "$BASE" "$T/prefix"
    declined_through_mount "$T/prefix" $'y\nn'
    gone "$BASE"
}

test_uninstall_never_empties_around_mounted_home() {
    mkdir -p "$T/disk/homes" "$T/share"
    mv "$HOME" "$T/disk/homes/me"
    mounted "$T/disk/homes" "$T/homes"
    echo photo > "$T/disk/homes/me/photo"
    ln -s "$T/disk" "$T/share/kakaotalk-linux"
    HOME="$T/homes/me" TEST_DATA_HOME="$T/share" run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "uninstall failed"
    exists "$T/disk/homes/me/photo"
    has "  $T/disk (다른 데이터도 있는 폴더라서 지우지 않았어요)"
}

test_uninstall_mounted_data_confirmed() { # The checks above must not get in the way of a yes.
    mounted "$T/disk" "$T/mnt"
    prepare_uninstall "$T/disk" "$T/disk/real"
    rm "$BASE/prefix"
    ln -s "$T/mnt/real" "$BASE/prefix"
    run "$ROOT/uninstall.sh" <<< $'y\ny\ny' || fail "uninstall failed"
    gone "$T/disk/real"
    gone "$BASE"
    has "지웠어요."
    hasnt "아래 위치"
}

test_uninstall_declined_on_unrelated_mount() { # So the data folder can still go.
    mounted "$T/source" "$T/mnt"
    prepare_uninstall "$T/disk" "$T/source/prefix"
    rm "$BASE/prefix"
    ln -s "$T/mnt/prefix" "$BASE/prefix"
    run "$ROOT/uninstall.sh" <<< $'y\nn\ny' || fail "uninstall failed"
    declined_is_kept "$T/source/prefix"
    gone "$T/disk"
}

# The link to folders that are left goes, so a second run cannot know of them and must not claim otherwise.
left_is_not_claimed_deleted() { # chat data folder, folder that is left
    local first
    first="$(cat "$OUT")"
    exists "$1/drive_c/chat.db"
    gone "$BASE"
    run "$ROOT/uninstall.sh" <<< y || fail "second run failed"
    exists "$1/drive_c/chat.db"
    ! grep -q '^지웠어요' "$OUT" || { cat "$OUT"; fail "claims the data is deleted"; }
    has "전에 다른 위치에 남긴 데이터가 있다면 그대로 있어요"
    [[ "$first" == *"데이터 링크는 지웠으니"*"$2 ("* ]] || fail "first run does not say that the link is gone"
}

test_uninstall_again_after_declined_data() {
    prepare_uninstall "$T/disk" "$T/disk/prefix"
    run "$ROOT/uninstall.sh" <<< $'y\nn' || fail "uninstall failed"
    left_is_not_claimed_deleted "$T/disk/prefix" "$T/disk"
}

test_uninstall_again_after_declined_prefix() {
    prepare_uninstall "$BASE" "$T/prefix"
    run "$ROOT/uninstall.sh" <<< $'y\nn' || fail "uninstall failed"
    left_is_not_claimed_deleted "$T/prefix" "$T/prefix"
}

test_uninstall_again_after_delete_error() {
    prepare_uninstall "$T/disk" "$T/disk/prefix"
    chmod 500 "$T/disk/prefix/drive_c"
    ! run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "exit code hides the error"
    left_is_not_claimed_deleted "$T/disk/prefix" "$T/disk"
}

test_uninstall_tells_of_deleted_link_when_data_folder_stays() {
    prepare_uninstall "$BASE" "$T/prefix"
    mkdir "$BASE/locked"
    touch "$BASE/locked/file"
    chmod 500 "$BASE/locked"
    ! run "$ROOT/uninstall.sh" <<< $'y\nn' || fail "exit code hides the error"
    exists "$T/prefix/drive_c/chat.db"
    gone "$BASE/prefix"
    [[ "$(cat "$OUT")" == *"데이터 링크는 지웠으니"*"$T/prefix ("* ]] || { cat "$OUT"; fail "does not say that the link is gone"; }
}

# What is mounted inside a folder is really somewhere else, so deleting the folder must not take it along.
mount_is_left() { # file behind the mount, folder that stays, answers, reason if another
    run "$ROOT/uninstall.sh" <<< "$3" || true
    exists "$1"
    has "$2 (${4:-안에 마운트된 곳이 있어서 지우지 않았어요}"
    has "먼저 마운트를 해제하고 다시 실행해 주세요"
    gone "$HOME/.local/bin/kakaotalk"
    # Without the mount, the next run can finish.
    MOUNT=()
    run "$ROOT/uninstall.sh" <<< $'y\ny\ny' || { cat "$OUT"; fail "uninstall failed without the mount"; }
    gone "$BASE"
    gone "$HOME/.cache/kakaotalk-linux"
    exists "$1"
}

test_uninstall_keeps_folder_mounted_in_data() {
    mounted "$HOME/Documents" "$BASE/docs"
    touch "$HOME/Documents/file"
    prepare_uninstall "$BASE" "$BASE/prefix"
    mount_is_left "$HOME/Documents/file" "$BASE" y
}

test_uninstall_keeps_folder_mounted_in_cache() {
    mounted "$HOME/Documents" "$HOME/.cache/kakaotalk-linux/docs"
    touch "$HOME/Documents/file"
    prepare_uninstall "$BASE" "$BASE/prefix"
    mount_is_left "$HOME/Documents/file" "$HOME/.cache/kakaotalk-linux" y "내려받은 설치 파일이 아닌 것도 있어서"
}

test_uninstall_keeps_folder_mounted_among_downloads() { # Its name does not tell.
    mounted "$HOME/Documents" "$HOME/.cache/kakaotalk-linux/assets-v1"
    touch "$HOME/Documents/file"
    prepare_uninstall "$BASE" "$BASE/prefix"
    mount_is_left "$HOME/Documents/file" "$HOME/.cache/kakaotalk-linux" y
}

test_uninstall_keeps_folder_mounted_in_linked_data() {
    mounted "$HOME/Documents" "$T/disk/docs"
    touch "$HOME/Documents/file"
    prepare_uninstall "$T/disk" "$T/disk/prefix"
    mount_is_left "$HOME/Documents/file" "$T/disk" $'y\ny'
    gone "$T/disk"
}

# The prefix is deleted while the data folder stays, which must not leave a broken link that stops the next run.
test_uninstall_finishes_after_unmount_with_linked_prefix() {
    mounted "$HOME/Documents" "$BASE/docs"
    touch "$HOME/Documents/file"
    prepare_uninstall "$BASE" "$T/prefix"
    mount_is_left "$HOME/Documents/file" "$BASE" $'y\ny'
    gone "$T/prefix"
}

test_uninstall_finishes_after_unmount_with_linked_data_and_prefix() {
    mounted "$HOME/Documents" "$T/disk/docs"
    touch "$HOME/Documents/file"
    prepare_uninstall "$T/disk" "$T/prefix"
    mount_is_left "$HOME/Documents/file" "$T/disk" $'y\ny\ny'
    gone "$T/prefix"
    gone "$T/disk"
}

test_uninstall_finishes_after_unmount_with_prefix_in_cache() {
    mounted "$HOME/Documents" "$BASE/docs"
    touch "$HOME/Documents/file"
    prepare_uninstall "$BASE" "$BASE/prefix"
    rm -r "$BASE/prefix"
    mkdir "$HOME/.cache/kakaotalk-linux/prefix"
    ln -s "$HOME/.cache/kakaotalk-linux/prefix" "$BASE/prefix"
    mount_is_left "$HOME/Documents/file" "$BASE" y
}

# The same, when the link cannot be deleted in the first run.
finishes_with_access_back() { # prefix folder
    local first
    prepare_uninstall "$BASE" "$1"
    chmod 500 "$BASE"
    ! run "$ROOT/uninstall.sh" <<< $'y\ny' || fail "exit code hides the error"
    gone "$1/drive_c"
    has "$BASE (지우지 못했어요)"
    first="$(cat "$OUT")"
    chmod 700 "$BASE"
    run "$ROOT/uninstall.sh" <<< y || { cat "$OUT"; fail "uninstall failed with access back"; }
    gone "$BASE"
    has "지웠어요."
    hasnt "아래 위치"
    [[ "$first" == *"$1 에는 빈 폴더를 남겨 뒀어요"* ]] || fail "first run does not tell of the empty folder"
}

test_uninstall_finishes_after_read_only_data_folder() {
    finishes_with_access_back "$T/prefix"
}

test_uninstall_finishes_after_read_only_data_folder_with_prefix_in_cache() {
    finishes_with_access_back "$HOME/.cache/kakaotalk-linux/prefix"
}

test_uninstall_keeps_link_to_empty_prefix() { # Perhaps where a drive goes.
    mounted "$HOME/Documents" "$BASE/docs"
    prepare_uninstall "$BASE" "$T/prefix"
    rm -r "$T/prefix/drive_c"
    ! run "$ROOT/uninstall.sh" <<< y || fail "exit code hides what is left"
    [ -L "$BASE/prefix" ] || fail "prefix link should stay"
}

test_uninstall_keeps_data_mounted_in_prefix() { # A yes for the prefix is not yet one for the data folder.
    mounted "$T/disk" "$T/prefix/mnt"
    prepare_uninstall "$T/disk" "$T/prefix"
    ! run "$ROOT/uninstall.sh" <<< $'y\ny\nn' || fail "exit code hides what is left"
    exists "$T/disk/versions.env"
    exists "$T/prefix/drive_c/chat.db"
    [ -L "$BASE" ] || fail "data link should stay for the next run"
}

test_uninstall_refused_home_mounted_in_data() {
    mounted "$HOME/drive_c" "$BASE/in"
    prepare_uninstall "$BASE" "$HOME"
    ! run "$ROOT/uninstall.sh" <<< y || { exists "$HOME/drive_c/chat.db"; fail "exit code hides what is left"; }
    exists "$HOME/drive_c/chat.db"
    has "  $HOME (다른 데이터도 있는 폴더라서 지우지 않았어요)"
    has "$BASE (안에 마운트된 곳이 있어서 지우지 않았어요"
}

test_uninstall_declined_folder_with_unrelated_mount() { # A no for it must not keep the rest.
    mounted "$HOME/Documents" "$T/prefix/docs"
    touch "$HOME/Documents/file"
    prepare_uninstall "$BASE" "$T/prefix"
    run "$ROOT/uninstall.sh" <<< $'y\nn' || { cat "$OUT"; fail "uninstall failed"; }
    declined_is_kept "$T/prefix"
    exists "$HOME/Documents/file"
    gone "$BASE"
    has "폴더째 지우면 마운트한 원래 폴더의 파일까지 지워져요"
    hasnt "다시 실행해 주세요" # It would not find the folder.
}

test_uninstall_data_mounted_in_refused_home() {
    mounted "$BASE/real" "$HOME/drive_c"
    prepare_uninstall "$BASE" "$HOME"
    mv "$HOME/drive_c/chat.db" "$BASE/real/" # The same place, once mounted.
    ! run "$ROOT/uninstall.sh" <<< y || fail "exit code hides what is left"
    exists "$BASE/real/chat.db"
    has "$BASE (지우지 않은 폴더에 마운트돼 있어서 남겨 뒀어요"
}

# The home folder is refused, and what is mounted in it must stay whichever link leads to the home folder.
mounted_in_refused_home_stays() { # chat data file, folder that stays, link to it
    ! run "$ROOT/uninstall.sh" <<< $'y\ny' || { exists "$1"; fail "exit code hides what is left"; }
    exists "$1"
    has "  $HOME (다른 데이터도 있는 폴더라서 지우지 않았어요)"
    has "  $2 (지우지 않은 폴더에 마운트돼 있어서 남겨 뒀어요"
    has "먼저 마운트를 해제하고 다시 실행해 주세요"
    has "남겨 뒀어요: $HOME/" # Which mount it is.
    [ -L "$3" ] || fail "link should stay for the next run: $3"
    MOUNT=()
    run "$ROOT/uninstall.sh" <<< $'y\ny' || { cat "$OUT"; fail "uninstall failed without the mount"; }
    gone "$2"
    gone "$BASE"
}

test_uninstall_linked_data_mounted_in_refused_home() {
    mounted "$T/disk/real" "$HOME/drive_c"
    prepare_uninstall "$T/disk" "$HOME"
    mv "$HOME/drive_c/chat.db" "$T/disk/real/" # The same place, once mounted.
    mounted_in_refused_home_stays "$T/disk/real/chat.db" "$T/disk" "$BASE"
}

test_uninstall_linked_prefix_mounted_in_refused_home() {
    mounted "$T/prefix/drive_c" "$HOME/drive_c"
    prepare_uninstall "$HOME" "$T/prefix"
    mounted_in_refused_home_stays "$T/prefix/drive_c/chat.db" "$T/prefix" "$HOME/prefix"
}

test_uninstall_linked_data_file_mounted_in_refused_home() {
    prepare_uninstall "$T/disk" "$HOME"
    mv "$HOME/drive_c/chat.db" "$T/disk/"
    mounted "$T/disk/chat.db" "$HOME/chat.db"
    mounted_in_refused_home_stays "$T/disk/chat.db" "$T/disk" "$BASE"
}

test_uninstall_linked_prefix_file_mounted_in_refused_home() {
    prepare_uninstall "$HOME" "$T/prefix"
    mounted "$T/prefix/drive_c/chat.db" "$HOME/chat.db"
    mounted_in_refused_home_stays "$T/prefix/drive_c/chat.db" "$T/prefix" "$HOME/prefix"
}

test_uninstall_linked_prefix_mounted_in_refused_home_under_another_name() {
    prepare_uninstall "$HOME" "$T/prefix"
    ln -sfn "$T/alias" "$BASE"
    mounted "$HOME" "$T/alias"
    mkdir "$HOME/drive_c"
    # shellcheck disable=SC2016
    local alias=("${MOUNT[@]}") inner='mount --bind "$1" "$2" && shift 2 && exec "$@"'
    MOUNT+=(bash -c "$inner" _ "$T/prefix/drive_c" "$T/alias/drive_c")
    ! run "$ROOT/uninstall.sh" <<< $'y\ny' || { exists "$T/prefix/drive_c/chat.db"; fail "exit code hides what is left"; }
    exists "$T/prefix/drive_c/chat.db"
    has "  $T/alias (다른 데이터도 있는 폴더라서 지우지 않았어요)"
    has "  $T/prefix (지우지 않은 폴더에 마운트돼 있어서 남겨 뒀어요: $T/alias/drive_c)"
    MOUNT=("${alias[@]}")
    run "$ROOT/uninstall.sh" <<< $'y\ny' || { cat "$OUT"; fail "uninstall failed without the mount"; }
    gone "$T/prefix"
}

test_uninstall_without_mount_information() {
    mounted "$T/disk" "$T/mnt"
    # shellcheck disable=SC2016
    MOUNT+=(bash -c 'mount -t tmpfs none /proc && exec "$@"' _)
    prepare_uninstall "$T/disk" "$T/disk/real"
    rm "$BASE/prefix"
    ln -s "$T/mnt/real" "$BASE/prefix"
    ! run "$ROOT/uninstall.sh" <<< $'y\nn\ny' || { exists "$T/disk/real/drive_c/chat.db"; fail "exit code hides the error"; }
    exists "$T/disk/real/drive_c/chat.db"
    exists "$HOME/.local/bin/kakaotalk"
    has "마운트 정보(/proc/self/mountinfo)를 읽을 수 없어서 아무것도 지우지 않았어요"
}

declined_stays_after_second_run() { # where the declined folder is also mounted
    mounted "$T/prefix/drive_c" "$1"
    prepare_uninstall "$BASE" "$T/prefix"
    run "$ROOT/uninstall.sh" <<< $'y\nn' || true
    exists "$T/prefix/drive_c/chat.db"
    run "$ROOT/uninstall.sh" <<< y || true
    exists "$T/prefix/drive_c/chat.db"
    has "$HOME/.cache/kakaotalk-linux ("
}

test_uninstall_again_with_declined_mounted_in_cache() {
    declined_stays_after_second_run "$HOME/.cache/kakaotalk-linux/mnt"
}

test_uninstall_again_with_declined_mounted_as_cache() {
    declined_stays_after_second_run "$HOME/.cache/kakaotalk-linux"
}

test_uninstall_again_with_declined_inside_cache() {
    prepare_uninstall "$BASE" "$HOME/.cache/kakaotalk-linux/prefix"
    run "$ROOT/uninstall.sh" <<< $'y\nn' || fail "uninstall failed"
    run "$ROOT/uninstall.sh" <<< y || fail "second run failed"
    exists "$HOME/.cache/kakaotalk-linux/prefix/drive_c/chat.db"
    has "$HOME/.cache/kakaotalk-linux (내려받은 설치 파일이 아닌 것도 있어서 지우지 않았어요"
    has "대화 데이터가 남아 있을 수 있으니"
}

test_uninstall_names_other_file_in_cache() { # Such as one from a file manager. It is no chat data.
    prepare_uninstall "$BASE" "$BASE/prefix"
    touch "$HOME/.cache/kakaotalk-linux/umu-1.tar" "$HOME/.cache/kakaotalk-linux/.directory"
    run "$ROOT/uninstall.sh" <<< y || { cat "$OUT"; fail "uninstall failed"; }
    exists "$HOME/.cache/kakaotalk-linux/.directory"
    gone "$BASE"
    has "$HOME/.cache/kakaotalk-linux (내려받은 설치 파일이 아닌 것도 있어서 지우지 않았어요: .directory)"
    hasnt "대화 데이터가 남아 있을 수 있으니"
}

test_uninstall_other_file_in_cache_hides_no_chat_data() { # Only plain files, and nothing else left, are harmless.
    local cache="$HOME/.cache/kakaotalk-linux"
    prepare_uninstall "$BASE" "$cache/prefix"
    touch "$cache/a-file"
    run "$ROOT/uninstall.sh" <<< $'y\nn' || fail "uninstall failed"
    run "$ROOT/uninstall.sh" <<< y || fail "second run failed"
    has "대화 데이터가 남아 있을 수 있으니"
    mv "$cache/prefix" "$T/prefix"
    ln -s "$T/prefix/drive_c/chat.db" "$cache/link"
    run "$ROOT/uninstall.sh" <<< y || fail "run with a link failed"
    has "대화 데이터가 남아 있을 수 있으니"
    rm "$cache/link"
    mkdir "$BASE"
    ln -s "$T/prefix" "$BASE/prefix"
    run "$ROOT/uninstall.sh" <<< $'y\nn' || fail "run with a declined folder failed"
    has "$cache (내려받은 설치 파일이 아닌 것도 있어서 지우지 않았어요: a-file)"
    has "대화 데이터가 남아 있을 수 있으니"
}

test_uninstall_chat_file_mounted_in_cache() {
    prepare_uninstall "$BASE" "$T/prefix"
    mounted "$T/prefix/drive_c/chat.db" "$HOME/.cache/kakaotalk-linux/chat.db"
    rm "$BASE/prefix"
    run "$ROOT/uninstall.sh" <<< y || { cat "$OUT"; fail "uninstall failed"; }
    exists "$T/prefix/drive_c/chat.db"
    has "대화 데이터가 남아 있을 수 있으니"
}

# Mounts around or right at the folders are ordinary, and must not get in the way.
test_uninstall_home_on_mount() {
    mounted "$T/disk" "$HOME"
    (HOME="$T/disk" BASE="$T/disk/.local/share/kakaotalk-linux"; prepare_uninstall "$BASE" "$BASE/prefix")
    run "$ROOT/uninstall.sh" <<< y || { cat "$OUT"; fail "uninstall failed"; }
    gone "$T/disk/.local/share/kakaotalk-linux"
    gone "$T/disk/.local/bin/kakaotalk"
    gone "$T/disk/.cache/kakaotalk-linux"
    has "지웠어요."
    hasnt "아래 위치"
}

test_uninstall_linked_to_mount_point() {
    mounted "$T/source" "$T/drive"
    prepare_uninstall "$T/source" "$T/source/prefix"
    ln -sfn "$T/drive" "$BASE"
    run "$ROOT/uninstall.sh" <<< $'y\ny' || { cat "$OUT"; fail "uninstall failed"; }
    gone "$T/source/prefix"
    gone "$BASE"
    has "지웠어요."
    hasnt "아래 위치"
}

test_uninstall_data_folder_is_mount_point() { # Emptied, though the folder itself cannot go.
    mounted "$T/source" "$BASE"
    prepare_uninstall "$T/source.new" "$T/source.new/prefix"
    rm "$BASE/kakaotalk-linux" 2>/dev/null || true
    mv "$T/source.new/prefix" "$T/source/"
    ! run "$ROOT/uninstall.sh" <<< y || fail "exit code hides what is left"
    gone "$T/source/prefix"
    hasnt "마운트"
}

test_uninstall_cache_folder_is_mount_point() {
    mounted "$T/cache" "$HOME/.cache/kakaotalk-linux"
    prepare_uninstall "$BASE" "$BASE/prefix"
    touch "$T/cache/umu-1.4.4.tar" "$T/cache/GE-Proton10-1.tar.gz.part" "$T/cache/KakaoTalk_Setup.exe"
    mkdir "$T/cache/assets-v0.3.3"
    ! run "$ROOT/uninstall.sh" <<< y || fail "exit code hides what is left"
    [ -z "$(ls -A "$T/cache")" ] || fail "downloads should be gone"
    gone "$BASE"
}

install_explains_broken_link() { # link, its target
    ! run "$T/src/install.sh" || fail "install passed without the data folder"
    has "링크: $1 -> $2"
    has "링크만 지우고 다시 실행하세요"
    hasnt "File exists"
    [ -L "$1" ] || fail "link should stay: $1"
    gone "$2"
    gone "$HOME/.local/bin/kakaotalk"
    [ "$(setups)" = 0 ] || fail "setup ran without the data folder"
    # The command it shows must work as it is.
    (eval "$(grep '^    rm -- ' "$OUT")")
    gone "$1"
}

test_install_explains_missing_data() {
    prepare_install
    mv "$BASE" "$T/unmounted"
    ln -s "$T/disk" "$BASE"
    install_explains_broken_link "$BASE" "$T/disk"
    mv "$T/unmounted" "$T/disk"
    ln -s "$T/disk" "$BASE"
    run "$T/src/install.sh" || { cat "$OUT"; fail "install failed with the folder back"; }
    exists "$T/disk/prefix/drive_c/Program Files/Kakao/KakaoTalk/finished"
}

test_install_explains_unreadable_folder() {
    local link
    prepare_install
    mv "$BASE" "$T/disk"
    mkdir "$T/prefix"
    ln -s "$T/disk" "$BASE"
    ln -s "$T/prefix" "$BASE/prefix"
    for link in "$BASE/prefix" "$BASE"; do
        chmod 000 "$(readlink "$link")"
        ! run "$T/src/install.sh" || fail "install passed without access"
        has "링크: $link -> $(readlink "$link")"
        has "접근 권한도 확인한 뒤"
        chmod 700 "$(readlink "$link")"
    done
    run "$T/src/install.sh" || { cat "$OUT"; fail "install failed with access back"; }
}

test_install_to_new_linked_prefix() { # As the message says for a first install.
    prepare_install
    ln -s "$T/new" "$BASE/prefix"
    ! run "$T/src/install.sh" || fail "install made the folder, maybe in place of a drive"
    has "그 폴더를 먼저 만들고 다시 실행해 주세요"
    gone "$T/new"
    mkdir "$T/new"
    run "$T/src/install.sh" || { cat "$OUT"; fail "install failed with the folder made"; }
    exists "$T/new/drive_c/Program Files/Kakao/KakaoTalk/finished"
}

test_install_explains_missing_prefix() {
    prepare_install
    ln -s "$T/prefix" "$BASE/prefix"
    install_explains_broken_link "$BASE/prefix" "$T/prefix"
    run "$T/src/install.sh" || { cat "$OUT"; fail "install failed without the link"; }
    exists "$BASE/prefix/drive_c/Program Files/Kakao/KakaoTalk/finished"
}

test_uninstall_deletes_cache_made_by_install() { # Whatever names install.sh gives its downloads.
    prepare_install
    (cd "$T/assets" && sha256sum -- * > SHA256SUMS)
    mv "$HOME/.cache/kakaotalk-linux/umu-1.tar" "$T/assets/umu-launcher-1-zipapp.tar"
    stub curl << STUB
file="$T/assets/\$(basename "\${*: -1}")"
while [ "\$1" != -o ]; do shift; done
if [ -f "\$file" ]; then cp "\$file" "\$2"; else echo setup > "\$2"; fi
STUB
    # The setup is deleted once it worked, so let it fail.
    ! TEST_ASSETS='' SETUP_FAILS=1 run "$T/src/install.sh" || fail "install passed though the setup failed"
    [ "$(setups)" = 1 ] || { cat "$OUT"; fail "install did not get to the setup"; }
    [ "$(find "$HOME/.cache/kakaotalk-linux" -mindepth 1 -maxdepth 1 | wc -l)" = 3 ] || fail "expected 3 downloads"
    run "$ROOT/uninstall.sh" <<< y || { cat "$OUT"; fail "uninstall failed"; }
    gone "$HOME/.cache/kakaotalk-linux"
    has "지웠어요."
    hasnt "아래 위치"
}

test_reinstall_after_uninstall() {
    prepare_install
    cp -R "$BASE" "$T/disk"
    cp -R "$HOME/.cache/kakaotalk-linux" "$T/cache"
    rm -r "$BASE"
    ln -s "$T/disk" "$BASE"
    run "$T/src/install.sh" || { cat "$OUT"; fail "install failed"; }
    run "$ROOT/uninstall.sh" <<< $'y\nn' || fail "uninstall failed"
    # Stands in for downloading again.
    cp -R "$T/cache" "$HOME/.cache/kakaotalk-linux"
    mkdir "$BASE"
    cp -R "$T/disk/GE-Test" "$BASE/"
    run "$T/src/install.sh" || { cat "$OUT"; fail "reinstall failed"; }
    exists "$BASE/prefix/drive_c/Program Files/Kakao/KakaoTalk/finished"
    exists "$T/disk/prefix/drive_c/Program Files/Kakao/KakaoTalk/finished"
}

test_install_finishes_with_read_only_fcitx_config() {
    prepare_install
    stub fcitx5 <<< 'exit 0'
    mkdir -p "$HOME/.config/fcitx5/conf"
    printf 'Other=1' > "$HOME/.config/fcitx5/conf/xim.conf"
    chmod 400 "$HOME/.config/fcitx5/conf/xim.conf"
    run "$T/src/install.sh" || { cat "$OUT"; fail "install failed"; }
    has "fcitx5 설정을 바꾸지 못했어요"
    has "설치 완료"
    hasnt "다시 로그인하세요"
    chmod 600 "$HOME/.config/fcitx5/conf/xim.conf"
    run "$T/src/install.sh" || { cat "$OUT"; fail "install failed"; }
    has "다시 로그인하세요"
    [ "$(cat "$HOME/.config/fcitx5/conf/xim.conf")" = $'Other=1\nUseOnTheSpot=True' ] || fail "wrong fcitx5 config"
}

for name in $(compgen -A function test_); do
    # Not "if (...)": that would turn off set -e inside the test.
    set +e
    (set -e; setup "$name"; "$name")
    status=$?
    set -e
    if [ "$status" = 0 ]; then
        echo "ok   $name"
    elif [ "$status" = 77 ]; then
        echo "SKIP $name (not allowed to bind mount here)"
    else
        echo "FAIL $name"
        FAILED=1
    fi
done
exit "$FAILED"
