# 셔플 재생 시작 지연 추적 — 2026-10-14

대상: Sonora 1.0.135+139. 이번 작업은 원인 추적이며, 제품의 재생 코드·UI·오디오 설정·배포 APK는 변경하지 않았다. 진단 테스트와 기록만 추가했다.

## 확인된 원인

Android에서 셔플을 켜면 재생 전에 mpv 대기열 순서를 곡마다 하나씩 옮긴다. 기존 대기열이 일반 순서인 경우, 이전에 기억한 셔플 순서로 먼저 정렬한 뒤 새 셔플 순서를 만들어 다시 정렬한다. 두 정렬 작업의 완료를 기다린 다음 재생 명령을 보낸다.

1. `lib/services/player.dart:183`: `startTracks()`가 `setShuffleMode(..., remember: false)` 완료를 기다린다.
2. `vendor/just_audio_media_kit/lib/mediakit_player.dart:545`: `setShuffleMode()`가 기존 `_shuffleOrder`로 `_syncOrder()`를 실행한다.
3. `lib/services/player.dart:273`: `loadTracks()`가 다시 `engine.shuffle()` 완료를 기다린다. just_audio가 새 permutation을 만들고 `setShuffleOrder()`를 호출한다.
4. `vendor/just_audio_media_kit/lib/mediakit_player.dart:560`: 새 순서에 맞춰 `_syncOrder()`를 또 실행한다.
5. `vendor/just_audio_media_kit/lib/mediakit_player.dart:90`: 정렬은 루프에서 각 곡에 `await _player.move(...)`를 실행한다.
6. `lib/services/player.dart:291`: 마지막 대기열 snapshot 저장까지 기다린 뒤 `play()`를 요청한다.

`media_kit 1.2.6`의 `NativePlayer.move()`는 곡 하나를 옮길 때마다 전체 Media 목록으로 SplayTreeMap을 만들어 새 목록을 구성하고, playlist stream에 상태를 보내고, mpv `playlist-move` 명령 완료를 기다린다. 따라서 JavaScript/Dart에서 임의의 첫 곡 번호를 선택하는 작업보다 native 대기열 동기화 비용이 훨씬 크다. 목록 탐색·재구성과 곡별 이벤트 발행도 반복된다.

## 실제 native 엔진 측정

환경: macOS ARM64 호스트의 Android ARM64 AVD `Simulator`, Flutter profile 모드. 실제 mpv/MediaKit 엔진과 앱의 현재 `startTracks/loadTracks` 코드를 사용했다. Sonora의 기존 float/96kHz/stereo, audio-buffer=1.0, OpenSL ES 설정을 유지했다. 실제 휴대폰 시간은 측정하지 않았다.

자체 생성한 24-bit/96kHz stereo ALAC tone 하나를 여러 개의 독립적인 source ID/track ID로 구성했다. 각 작업 직전에 일시정지했다. 파일 접근 성능을 비교하려는 시험이 아니라 대기열 크기에 따른 정렬 비용을 분리하는 시험이다. 617개의 서로 다른 실제 음악 파일이나 SAF URI를 재생한 시험은 아니다. 곡 수별 1회 측정으로, 임의의 순서와 실행 환경에 따라 이동 횟수·시간은 달라진다.

| 항목 수 | 일반 순서에서 셔플: native 이동 횟수 | 곡 이동 누적 시간 | 최종 앱 재생 요청까지 |
| --- | ---: | ---: | ---: |
| 5 | 5 | 10ms | 113ms |
| 100 | 188 | 316ms | 358ms |
| 617 | 1,219 | 2,306ms | 2,369ms |

617곡의 세부 경로:

- 기존 셔플 순서 적용: 610회 이동, 1,140ms.
- 선택 곡으로 이동: 23ms.
- 새 셔플 순서 적용: 609회 이동, 1,176ms.
- 최종 앱 재생 요청: 누적 2,369ms.
- mpv가 pause=no/core-idle=no이고 audio-pts>0.01로 관찰된 시점: 누적 2,395ms.

두 정렬의 합은 재생 요청 전 시간의 약 98%였다. 이미 셔플 상태에서 다시 셔플을 누르면 첫 정렬의 실제 이동은 0회였지만, 새 순서의 609회 이동 때문에 재생 요청까지 1,042ms가 걸렸다. 최초 617곡 셔플 로드도 새 정렬을 기다려 재생 요청까지 1,266ms가 걸렸다. 셔플 뒤 모두 재생도 일반 순서를 복구하는 611회 이동을 기다려 1,197ms가 걸렸다.

audio-pts는 native 오디오 진행 확인이다. `startTracks()` 반환 이후 표본을 읽으므로 최초 PCM 출력 순간을 정확히 측정하는 지표는 아니며, 스피커 소리를 청취하거나 HAL 출력 지연을 측정한 것은 아니다. 위 원인 비교는 `tap → app.playRequest`와 그 앞의 정렬 시간에 근거한다.

## 원인 분리 비교

시험용 bridge subclass에서만 `TRACE_SKIP_OLD_ORDER=true`를 적용했다. 일반 순서에서 셔플을 켤 때 오래된 permutation 적용을 생략하고, 앱이 다음 단계에서 생성하는 새 순서만 적용했다. 제품 코드에는 적용하지 않았다.

| 617곡 일반 순서 → 셔플 | 기존 제품 경로 | 시험용 기존 순서 적용 생략 |
| --- | ---: | ---: |
| 기존 순서 이동 | 610회 | 0회 |
| 새 순서 이동 | 609회 | 609회 |
| 앱 재생 요청까지 | 2,369ms | 1,212ms |
| native audio-pts 관찰 | 2,395ms | 1,231ms |

실제 엔진의 최종 순서가 just_audio의 effectiveIndices와 같은지, 선택 곡의 source ID와 인덱스가 맞는지도 검사했다. 기본 profile 시험과 비교 시험 모두 통과했다. 이 비교로 불필요한 첫 정렬이 약 1.1초를 더하는 것을 확인했다. 첫 정렬만 없애도 두 번째 곡별 이동 비용은 남는다.

## 수정 방향

새 셔플 순서를 먼저 확정해 이전 permutation을 적용하지 않도록 해야 한다. 새 대기열은 처음부터 최종 순서로 열고, 이미 로드된 대기열에는 곡마다 전체 목록을 재구성하고 이벤트를 발행하는 정렬을 줄여야 한다. Dart와 mpv 순서는 항상 같아야 하므로 native 임의 셔플만 켜는 변경은 다음 곡·이전 곡·대기열 선택의 불일치를 만들 수 있다. 현재곡 보존, 셔플 해제, 반복모드 복원, 대기열 저장·복원까지 함께 검증해야 한다.

snapshot 저장도 재생 요청 앞에서 await하고 있지만 이번 617곡 warm 측정에서는 수십 ms 이하로, 초 단위 지연의 주원인이 아니었다. 원본 참조 방식의 첫 로드에는 별도 비용이 있다: media_kit이 content URI의 descriptor를 열고 fd:// 목록을 `loadfile append`로 하나씩 넣는다. 이 SAF 최초 로드 비용은 이번 시험에서 측정하지 않았다.

## 기록과 재현

- `integration_test/shuffle_latency_diagnostics_test.dart`: 제품 코드를 상속하여 단계별 시간과 native move 횟수를 수집하는 진단 시험. native 순서·선택 source ID 일치 검사 포함.
- `test_driver/shuffle_latency.dart`: Android logcat의 긴 줄 잘림을 피하여 전체 응답을 JSON으로 저장하는 driver.
- `docs/shuffle-latency-profile-results.json`: 기본 profile 경로의 전체 타임라인.
- `docs/shuffle-latency-ab-results.json`: 첫 정렬 생략 비교의 전체 타임라인.
- `docs/build-logs/shuffle-latency-native.log`: debug 엔진 시험도 통과. 617곡 warm 경로에서 1,220회 이동, 재생 요청 2,735ms.
- `docs/build-logs/shuffle-latency-profile.log`, `shuffle-latency-ab.log`: profile 시험 결과.

재현 명령(프로젝트 폴더에서 실행, 독립적인 Android 시험 기기 사용):

```sh
SHUFFLE_TRACE_OUTPUT=/absolute/path/profile-results.json flutter drive --profile --driver=test_driver/shuffle_latency.dart --target=integration_test/shuffle_latency_diagnostics_test.dart -d emulator-5554
SHUFFLE_TRACE_OUTPUT=/absolute/path/ab-results.json flutter drive --profile --driver=test_driver/shuffle_latency.dart --target=integration_test/shuffle_latency_diagnostics_test.dart --dart-define=TRACE_COUNTS=617 --dart-define=TRACE_SKIP_OLD_ORDER=true -d emulator-5554
```

이번 진단 실행 후 생성한 앱 내부 ALAC 파일·설정은 삭제했다. 진단용 emulator는 종료했다. 배포 ZIP/APK는 기존 135 결과물을 유지했다.
