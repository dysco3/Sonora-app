# 재생 시작·앱 실행 지연 수정 — 1.0.136+140

Android ARM64 APK와 Android/iOS Flutter 프로젝트. 135의 반복모드 전환, UI 배치 및 기존 음질/출력 설정을 유지한다.

## 셔플과 재생 시작

선택 곡의 오디오 준비가 끝나면 새 셔플 순서 동기화와 대기열 파일 저장보다 먼저 재생을 요청한다. Android에서 전체 목록을 곡마다 재구성하고 playlist 이벤트를 보내던 `MediaKit.move()` 루프를 제거했다. 숫자로만 구성된 이동 계획을 mpv command list 한 번으로 적용하고, 완료 뒤 MediaKit의 current/state와 native source ID 순서를 한 번 갱신한다. 이동 중의 일시적인 인덱스 이벤트는 억제하며, 현재곡과 재생 위치를 유지한다. 이전 순서 적용·새 순서 적용 호출은 존재하지만, 곡별 응답과 화면 상태 갱신을 수백 번 기다리지 않는다.

Android AVD, profile 모드, 동일한 자체 생성 24-bit/96kHz ALAC fixture를 617개의 독립 source ID로 사용한 비교:

| 일반 순서에서 셔플 | 135 | 136 |
| --- | ---: | ---: |
| native play 호출 진입 | 2,370ms | 64ms |
| native play 응답 | 2,374ms | 90ms |
| audio-pts 진행 관찰 | 2,394ms | 180ms |

새 버전의 이전 순서 동기화는 9ms, 새 순서는 12ms였다. 새 순서의 최종 갱신과 snapshot 저장 전에 play가 시작됐다. 617곡 전체 native 순서와 Dart effectiveIndices, 선택 곡의 source ID/인덱스가 일치하는지 검사했다. 기존 순서에서 셔플, 셔플 상태에서 다시 셔플, 셔플 뒤 모두 재생, 617곡에서 5곡으로 대기열 교체를 검사했다.

이는 일시정지 상태의 같은 목록을 다시 재생한 1회 비교이며, 임의 순서와 시험 기기 상태에 따라 시간은 달라진다. 최초 재생은 decoder/오디오 장치 준비와 원본 파일 접근 시간이 필요하다. 실제 휴대폰과 SAF URI 617개에 대한 시간 보장은 아니다. audio-pts는 작업 반환 뒤 관찰하므로 스피커의 최초 출력 순간 측정이나 청취 결과가 아니다.

## 앱 실행

이전 main은 보관함·미디어 서비스·오디오 세션 초기화를 모두 기다린 뒤 runApp을 호출했고, 직후 저장 대기열 전체를 native 엔진에 열었다. 표지 복구 사전 검사에도 동기 파일 존재 검사가 있었다.

136은 첫 Flutter 화면을 먼저 표시한 뒤 초기화한다. 보관함 설정 읽기와 폴더 준비를 겹쳐 실행하고, 큰 JSON 파싱은 별도 isolate로 옮겼다. 미디어 서비스 연결과 오디오 세션 설정도 겹쳐 실행한다. 표지 파일 존재 확인은 비동기로 수행한다.

저장 대기열은 `preload:false`로 곡·순서·커서만 복원한다. Android의 mpv 라이브러리 초기화와 실제 음악 파일 열기는 명시적인 재생 시점으로 옮겼다. idle backend에 보이는 인덱스·위치·셔플 순서를 채우고, 실제 재생 활성화 시 해당 커서와 순서를 다시 제공한다. 기존 앱 실행 시 자동 재생하지 않는 동작을 유지한다. 초기화 오류 안내와 보관함 백업 복구도 유지한다.

실제 Android profile 시작 시험에서 617곡 보관함 및 저장 대기열을 사용했다. Flutter 시험 진입 이후 첫 로딩 화면 14ms, 초기화 완료 214ms, 보관함 화면 관찰 581ms, 617곡 대기열 복원 관찰 715ms였다. Android 프로세스/Flutter 엔진 구동 시간은 포함하지 않는다. 이 시험에서는 보관함이 표시되고 대기열이 복원된 시점까지 `NativeLibrary.path`가 초기화되지 않은 상태임을 검사했다. 이후 재생했을 때 선택 인덱스 308, 저장 위치 3,000ms, 전체 셔플 순서가 유지되고 실제 엔진이 ready/playing이 되는지 검사했다.

## 회귀 검사

- 전체 테스트 245개와 정적 분석 통과.
- Android 및 iOS Simulator native 엔진의 셔플/반복모드, 다음/이전 및 대기열 선택, 순서 이동, 일시정지 재시작과 지연 활성화 후 이어 듣기 통과.
- 같은 snapshot이 메모리에 이미 있어도 진행 중인 파일 저장은 기다리도록 수정. 명시적인 pause/seek 직후 stop/dispose가 저장 완료 전에 이전 위치를 읽는 문제 방지.
- Android ARM64 release 및 iOS Simulator 빌드 통과. iOS 배포 서명/실제 기기 설치는 수행하지 않았다.
- 135→136 업데이트 설치, 기존 서명 유지, 가사·노래 정렬·반복·셔플 설정 및 저장 대기열/위치 보존 확인.
- release 실행에서 QA 3의 metadata/위치가 복원되고 native mpv player가 생성되지 않는 것을 확인.
- native audio `.so` 파일은 135와 동일. Android mpv/OpenSL ES, float/96kHz/stereo, audio-buffer=1.0 설정 유지.
- UI 화면 배치/텍스트/아이콘 변경 없음. 초기화 동안만 로딩 표시를 추가.

전체 기록은 `fast-start-verification.json`, `fast136-shuffle-results.json`, `fast136-startup-results.json` 및 `build-logs/fast136-*.log`에 있다. 실제 휴대폰 청취 검사는 수행하지 않았다.
