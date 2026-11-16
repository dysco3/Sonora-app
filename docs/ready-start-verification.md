# 실제 재생 준비를 마친 뒤 보관함 표시 — 1.0.138+142

## 수정

136/137은 화면을 빨리 보여주기 위해 저장 대기열을 `preload:false`로 metadata/cursor만 복원했다. Android 라이브러리와 native player 및 원본 파일을 처음 재생할 때 초기화하고, 저장된 순서/위치를 다시 제공하는 별도 재로드가 필요했다. 보관함을 보여준 다음 frame에서 복원을 시작했으므로 그 사이의 입력도 `_restoringQueue`/`_loading` guard에 막힐 수 있었다.

138은 Android MediaKit 라이브러리를 startup에 초기화하고, `restoreQueue`의 선택 source를 `preload:true`로 실제 엔진에 준비한다. `initializeSonora`는 그 준비 완료를 기다린 뒤 SonoraApp을 반환한다. 첫 로딩 화면은 유지하지만 준비 중인 보관함/미니플레이어를 먼저 보여주지 않는다. 재생은 준비된 엔진에 바로 요청하며 `_lazyQueue` 재로드 분기는 제거했다. paused 상태로 준비하므로 앱 실행만으로 음악을 재생하지 않는다. 초기 source 오류를 UI 구독 이전에 받아도 보관함 진입 시 기존 오류 안내가 보인다.

저장 snapshot이 없으면 재생할 source는 선택하지 않는다. Android native 라이브러리는 초기화하지만 첫 곡을 사용자가 고를 때 해당 원본을 열어야 한다. 새로운 파일 접근/decoder/output 기동 시간을 0ms로 보장하는 변경은 아니다.

## Android 실제 엔진 검증

동일한 자체 생성 24-bit/96kHz ALAC를 617개의 source ID로 구성한 profile startup 시험:

- 보관함의 첫 표시 때 실제 engine `ProcessingState.ready`, paused 상태.
- 저장한 index 308, position 3,000ms, 전체 617곡 역순 shuffle order 보존.
- 첫 mini-player 재생 터치를 한 번 수행하고 실제 engine position 증가 확인.
- 시험 진입 이후 첫 로딩 frame 39.479ms, initialize 완료 1,033.359ms, 보관함 표시 1,173.043ms.
- 터치→playing 관찰 4.843ms는 제어 상태 측정이다. 스피커의 최초 소리 시간이 아니다.
- 터치→3,250ms 이상 engine position 관찰 629.265ms는 engine position의 250ms 진행 및 관찰 간격을 포함한다. 이 역시 최초 스피커 출력 시간과 구분한다.

별도의 native mode/재시작 시험에서는 준비된 동일한 MediaKit player를 재사용함을 확인하고 mpv 자체 `audio-pts`가 3.092277→3.204246으로 증가하는 것을 검사했다. `core-idle`, `paused-for-cache`, `pause`, `seeking`, `eof-reached`가 모두 no인 실제 출력 상태를 확인했다. 첫 resume의 processing state는 ready였으며 loading 상태가 다시 발생하지 않았다. 셔플·반복 복원, 다음/이전/대기열 선택, 모두 재생/셔플/곡 선택 전환과 재정렬도 통과했다.

137→138 release 업데이트 설치도 통과했다. ARM64 전용, 기존 서명 및 native audio .so 동일. 가사/정렬/반복/셔플/선택 곡/재생 위치가 보존됐고, 실제 UI 첫 mini-player 터치로 Android media session이 paused에서 playing으로 바뀌었다. shell 입력/상태 조회를 포함한 playing 관찰은 약 67ms였다. 이 값도 최초 스피커 소리 측정은 아니다.

## 검증 범위

전체 unit/widget 테스트 254개 및 정적 분석 통과. Android ARM64 release와 iOS Simulator 앱(lib/main.dart 대상) 빌드 통과. iOS 실제 기기용 서명 빌드는 수행하지 않았다. iOS Simulator의 native mode/재시작 시험에서도 실제 준비 상태 ready, 저장 위치/순서 보존, 첫 resume에서 재로드 없이 진행하는 동작이 통과했다. iOS 실제 startup 시험에서도 보관함의 첫 표시 때 선택 source가 ready였고, 저장 index 308/3,000ms 및 617곡 순서를 유지한 상태에서 mini-player 첫 터치로 재생이 진행됐다. iOS는 기존 just_audio native backend를 유지한다.

Android는 기존 mpv/OpenSL ES, float/96kHz/stereo, audio-buffer=1.0 및 OpenSL ES 500ms 설정을 유지했다. 137의 packet recovery 코드도 바꾸지 않았다. UI 배치/색/폰트/애니메이션은 변경하지 않았으며 startup 실패 알림만 보완했다. 실제 휴대폰 청취나 전체 OS cold-launch/스피커 latency 측정은 수행하지 않았다. 원본 사용자 음악은 APK/ZIP에 포함하지 않았다.

원자료: ready138-startup-results.json, ready138-modes-results.json, ready138-ios-modes-results.json, ready138-ios-startup-results.json, ready138-release-verification.json 및 build-logs/ready138-*.log.
