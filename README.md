# kakaotalk-linux

리눅스에서 카카오톡을 쉽게 설치하고, 데스크톱에 어울리게 쓰도록 도와주는 **비공식** 도구예요.
카카오와 관계없는 개인 프로젝트이고, 카카오톡 프로그램을 수정하거나 함께 배포하지 않아요.
설치할 때 카카오 공식 설치 파일을 내려받아 사용해요.

> **아직 초기 버전이에요.** Fedora 44 GNOME에서 시험했어요(새 설치부터 로그인, 트레이, 파일 첨부, 이모지, 한글 입력까지). Fedora 45 KDE Plasma에서는 설치, 트레이 아이콘, 트레이 메뉴의 종료, fcitx5 한글 입력까지 확인했어요. 다른 환경의 결과를 이슈로 알려 주시면 큰 도움이 돼요.

## 설치

```bash
git clone https://github.com/seolcu/kakaotalk-linux.git
cd kakaotalk-linux
./install.sh
```

관리자 권한은 필요 없고, 홈 폴더에만 설치돼요. 내려받는 양이 많아서(약 1.4GB) 처음에는 몇 분 걸려요.
설치가 끝나면 앱 메뉴에서 **카카오톡**을 실행하세요. 처음 실행하면 카카오톡이 스스로 최신 버전으로
업데이트할 수 있어요. 창이 뜨기까지 30초 이상 걸릴 수 있어요.

> 설치에는 `git`도 필요해요. 없다면 GitHub의 **Code → Download ZIP**으로 받아 압축을 풀고
> 그 폴더에서 `./install.sh`를 실행해도 돼요.

필요한 것: x86_64 PC, `python3`, `curl`, `tar`, 한글 글꼴, 32비트 glibc(Fedora `glibc.i686`, Ubuntu `libc6:i386`. Steam이 깔려 있으면 이미 있어요)

**GNOME 사용자:** 트레이 아이콘을 보려면
[AppIndicator 확장](https://extensions.gnome.org/extension/615/appindicator-support/)이 필요해요.
Ubuntu에는 기본으로 들어 있어요.

## 무엇이 다른가요

| 기능 | 내용 |
|---|---|
| **트레이** | 데스크톱이 직접 그리는 메뉴를 써요. GNOME에서는 클릭하면 메뉴가, 더블클릭하면 창이 열려요. |
| **파일 선택창** | 첨부와 저장에 데스크톱의 파일 선택창을 써요. |
| **느린 로그인 방지** | 공용 Wi-Fi에서 Wine에 쌓인 오디오 장치 목록을 실행 전에 정리해요. |
| **이모지와 한글 입력 패치** | 😀 같은 이모지가 네모 대신 표시되고, 입력 중 초성이 바로 보여요. |
| **Steam 불필요** | [umu-launcher](https://github.com/Open-Wine-Components/umu-launcher)와 GE-Proton으로 실행해요. |

## 알려진 문제

- 이모지는 흑백으로 보이고, 국기는 글자 두 개로 보여요. 카카오톡이 쓰는 GDI가 컬러 글꼴을 그리지 못해요.
- 카카오톡이 직접 그리는 본문 창과 알림은 시스템 스타일로 바꿀 수 없어요.
- 카카오톡 업데이트 후 트레이 메뉴 일부가 동작하지 않을 수 있어요. 그러면 이슈로 알려 주세요.
- 카카오톡은 PC 한 대에서만 로그인돼요. 새로 로그인하면 다른 PC의 세션이 끝날 수 있어요.

## 문제 해결

터미널에서 `~/.local/bin/kakaotalk`을 실행하면 오류 메시지를 볼 수 있어요. 이슈를 올릴 때 배포판, 데스크톱 환경과 함께 적어 주세요.

**fcitx5 사용자:** 설치 스크립트가 `~/.config/fcitx5/conf/xim.conf`에 `UseOnTheSpot=True`를 넣어요(fcitx5 설정 → 애드온 → XIM의
"Use On The Spot Style for XIM"). 이 값이 꺼져 있으면 조합 중인 글자가 입력란 대신 fcitx5의 작은 창에 따로 떠요.
바뀐 설정은 다시 로그인해야 적용돼요.

Wayland에서 쓰다가 갑자기 한글 입력이 안 되면 IBus가 재시작되면서 X11용 입력 서버가 꺼진 거예요. `setsid -f /usr/libexec/ibus-x11`로 다시 켜고, 그래도 안 되면 카카오톡을 다시 실행하세요.

공용 Wi-Fi에서 다른 사람의 Mac이 소리 출력 장치로 뜬다면 PipeWire의 AirPlay 자동 발견 때문이에요.
쓰지 않는다면 `~/.config/pipewire/pipewire.conf.d/90-disable-raop.conf`에 아래 내용을 넣고 다시 로그인하세요.

```
context.properties = { module.raop = false }
```

## 삭제

```bash
./uninstall.sh
```

이 PC의 대화 데이터도 함께 지워져요. 데이터 폴더를 심볼릭 링크로 다른 곳에 옮겨 뒀다면 실제 위치를 보여 주고 지울지 따로 물어봐요. 그 위치를 확인할 수 없으면(폴더가 없거나 읽을 수 없는 경우 등) 데이터 링크를 남겨 둬요. 드라이브를 연결하고 다시 실행하세요. 필요 없으면 남은 링크를 직접 지우고, `prefix` 링크였다면 `./uninstall.sh`를 한 번 더 실행해야 남은 데이터 폴더가 지워져요. 이런 링크가 남아 있으면 `./install.sh`는 설치하지 않고 해결 방법을 알려 줘요. 데이터를 지우지 않겠다고 답하거나 일부를 지우지 못하면 데이터는 남고 링크는 지워져요. 다시 실행해도 그 데이터는 찾지 못하니, 안내에 나온 위치를 적어 두고 직접 지우세요. 지울 폴더 안에 다른 폴더나 드라이브가 마운트돼 있으면 그 폴더는 통째로 남겨 두니, 마운트를 해제하고 다시 실행하세요. 마운트한 원래 폴더가 지울 폴더 밖에 있으면 그 파일은 남아요. 내려받은 파일을 두는 `~/.cache/kakaotalk-linux`에 다른 파일이 있으면 그 폴더도 남겨 둬요. 링크가 드라이브의 마운트 지점을 바로 가리키는데 드라이브를 뺀 자리에 빈 폴더가 남아 있으면 지울 것이 없는 폴더로 보고 링크를 지우니, 드라이브를 연결한 채 실행하세요. 다른 앱도 쓸 수 있는 umu 실행 환경(`~/.local/share/umu`)과 위의 fcitx5 설정은 남겨 둬요.

## 더 보기

검증 환경을 포함한 요약과 다른 리눅스·셀프호스팅 문제 해결 노트는 [blog.seolcu.com](https://blog.seolcu.com/projects/kakaotalk-linux/)에 정리돼 있어요.
도움이 되었다면 ⭐ Star나 [GitHub Sponsors](https://github.com/sponsors/seolcu)로 응원해 주세요.

## 라이선스

이 프로젝트의 코드는 MIT 라이선스예요. 릴리스의 `win32u.so`, `winex11.so`, `riched20.dll`은 Wine(LGPL 2.1 이상)을 패치한 빌드로,
패치와 빌드 방법은 `wine-patches/`, `scripts/build-wine-modules.sh`에 있어요.
`fonts/NotoEmoji-Regular.ttf`는 SIL OFL 1.1 글꼴이에요(`fonts/OFL.txt`). 카카오톡은 카카오의 소프트웨어이고 카카오톡 약관을 따라요.
