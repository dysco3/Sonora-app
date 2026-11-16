# 목록 버튼과 미니플레이어 동작 — 1.0.139+143

## 적용 기준

사용자가 최종 명시한 버튼 정책을 적용했다. 화면 배치/표지/폰트/색/아이콘 리소스는 교체하지 않았다.

| 조작 | 셔플 | 반복 |
| --- | --- | --- |
| 보관함·앨범·플레이리스트의 상단 셔플 | 켜짐 | 꺼짐 |
| 같은 목록의 상단 재생/모두 재생 | 꺼짐 | 꺼짐 |
| 같은 목록의 곡 직접 선택 | 꺼짐 | 마지막으로 직접 선택한 꺼짐/전체/한 곡 복원 |
| 미니플레이어 재생·일시정지 | 유지 | 유지 |

임시 반복 해제는 저장된 명시적 반복 선택을 덮어쓰지 않는다. 복원은 플레이어 메모리에서 수행하고, 곡 선택 때 반복 값을 파일에서 읽지 않는다. 대기열 안의 곡 이동은 현재 큐 모드를 유지한다. 대기열의 셔플 토글과 반복 순환은 기존 독립 제어를 유지한다. 반복 버튼의 순서는 꺼짐→전체→한 곡→꺼짐이다.

제공된 Android Apple Music 7.0.0-beta APK SHA256은 79b92787ac3ea98e846dc5d2c0a7e3911ec9fe8f4a7af7c5f92784104331ed8e다. e1.D0의 play-when-ready 기반 토글, e1.h의 반복 순환과 셔플 분기 및 e1.I0/J0의 상태별 표시를 재확인했다. APK의 일반 로컬 컬렉션 경로는 반복 값을 유지하는 것으로 읽히지만, 본 앱의 상단 버튼 정책에는 사용자의 위 명시적 조건을 우선했다. APK 정적 분석과 사용자 지정 정책을 같은 것으로 주장하지 않는다. Apple 원본 소스가 제공된 것은 아니며 iOS/macOS 내부 코드나 로그인 계정의 동작을 실행 분석한 것은 아니다. 분석용 DEX·Apple 바이너리/리소스는 Sonora 프로젝트/APK에 포함하지 않았다.

## 실제 재생 의도와 준비 상태

미니플레이어와 Now Playing의 재생/일시정지 표시는 요청된 재생 의도를 따른다. 준비 중 일시정지를 누르면 자동 재생 요청을 취소하며, 준비 중 다시 재생을 누르면 준비 완료 뒤 그 요청을 수행한다. 실제 source 준비가 끝난 뒤에는 대기열 파일 저장이 남아 있어도 재생 요청을 즉시 엔진에 보낸다. 파일 저장을 오디오 buffering 상태로 표시하지 않는다. 준비 중 모드 버튼의 비활성화는 저장된 반복 값을 변경하지 않는다. 실패한 source의 재생 버튼은 비활성화한다.

138의 시작 시 실제 선택 곡 준비는 유지한다. 미니플레이어 재생은 전체 대기열을 다시 로드하거나 셔플/반복을 초기화하지 않는다. 새 파일을 여는 시간, 출력 장치 및 운영체제의 처리 시간까지 0ms가 된다는 뜻은 아니다.

## 검증

- Unit/widget 256개 및 정적 분석 통과.
- Android native 엔진: 위 세 전환, 전체/한 곡 반복 복원, 현재 곡을 유지하는 큐 셔플/순서 이동, 저장 대기열/위치 복원 확인.
- 실제 UI의 준비 중 pause, 준비 중 pause→play: 준비 후 자동 재생 여부와 mpv audio-pts 증가 확인.
- 대기열 파일 저장을 시험에서 보류한 상태에서도 실제 UI pause→play가 재개되고, Android mpv의 audio-pts가 증가함을 확인. UI playing 표시만을 출력 증거로 사용하지 않았다.
- iOS native 엔진도 동일한 세 정책과 준비된 곡 재개, 저장 보류 중 pause→play 통과. iOS의 준비 중 native load 지연을 인위적으로 만드는 시험은 Android 전용이며 iOS에 수행했다고 주장하지 않는다.

Android mpv/OpenSL ES와 float/96kHz/stereo, audio-buffer=1.0 및 OpenSL ES 500ms 설정, 137의 ALAC packet recovery 코드는 변경하지 않았다. 테스트는 작업용 에뮬레이터·시뮬레이터와 자체 생성 ALAC fixture로 수행했으며 실제 휴대폰 청취/최초 스피커 출력 시간 측정은 수행하지 않았다. 원본 사용자 음악은 결과물에 포함하지 않았다.

원자료: playback-buttons-verification.json, buttons139-android-modes-results.json, buttons139-ios-modes-results.json 및 build-logs/buttons139-*.log.

Android ARM64 release 및 iOS Simulator 앱 대상 빌드 통과. Release APK의 첫 실제 mini-player 터치가 playing으로 관찰되기까지 shell 입력/상태 조회 포함 약 58ms였다. 최초 스피커 소리 시간과는 다르다. 기존 138 release 파일은 작업 폴더에 남아 있지 않아 업데이트 설치는 동일 서명 139 profile→139 release를 사용했고, 가상 보관함·정렬·가사·반복·셔플·저장 위치 보존을 확인했다. 비교한 libmpv.so 및 libmediakitandroidhelper.so는 동일했으며 profile/release의 libapp/libflutter/libdartjni 차이는 별도로 기록했다. iOS 실제 기기 서명 배포는 검증하지 않았다.
