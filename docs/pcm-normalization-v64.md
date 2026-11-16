# Android PCM 정규화 수정과 재초기화 순간의 버퍼 측정 — 1.0.64+67

58버전의 UI·OpenSL ES 재생 경로를 기준으로 Android 오디오 정규화만 변경했다. Oboe/AAudio, 페이드, 무음 채우기 또는 원본 파일 변환을 추가하지 않았다.

## 적용한 변경

디코더 바로 뒤에 `af=format=format=float:srate=96000:channels=stereo`를 설치하고 AO도 float/96kHz/stereo로 고정했다. `gapless-audio=yes`, 기존 `audio-buffer=1.0`, OpenSL ES 500ms 요청, 다음 곡 사전 읽기를 유지했다. 중립 pitch=1/speed=1에서도 끼어들던 `scaletempo`를 Android에서 제거했다. just_audio가 초기화 중 보내는 중립 pitch 요청은 성공으로 처리하되 필터를 덮어쓰지 않는다. iOS 재생 경로는 변경하지 않았다.

16비트 ALAC는 `s16p → float`, 24비트 ALAC는 `s32p → float`로 직접 정규화한다. 새 트랙의 입력 변환기 초기화 한 번은 남는다. 모든 mpv 필터/디코더 객체를 트랙 사이에서 영구 유지하도록 바꾼 것은 아니다. 이후 기본 속도 처리와 AO 변환은 동일한 float/96kHz/stereo를 받으며 추가 변환은 비활성이다.

Android의 모든 소스가 이 고정 출력 정책을 사용하므로 44.1/48kHz 소스는 96kHz로 리샘플링되고 다채널은 stereo로 다운믹스된다. 음악 원본 바이트와 표시용 원본 음질 정보는 유지한다. 고정 96kHz가 음질을 향상하거나 하드웨어까지 96kHz/bit-perfect/Atmos 출력을 보장한다는 뜻은 아니다.

## 측정 방법과 범위

ARM64 Android 17/API 37 에뮬레이터 `sdk_gphone16k_arm64`에서 사용자 제공 Beautiful(96kHz/24bit/ALAC) 한 곡을 시작한 뒤 말해! 뭐해?(96kHz/16bit/ALAC)를 대기열에 추가했다. 각 방향의 자동 끝 전환 1회씩, 수동 전환 1회씩을 수정 전후에 동일하게 실행했다. 자동 전환은 끝에서 6초 전으로 탐색한 뒤 실제 파일 끝을 기다렸다. 원본 SHA-256 유지도 검사했다.

mpv v0.35.1을 별도로 빌드해 `configure_lavrr()` 직전·성공 직후에 읽기 전용 `SONORA_PCM` 로그를 추가했다. 두 진단 APK의 libmpv SHA-256은 동일하다. 빌드에는 기존 FFmpeg 캐시와 오디오 전용 빌드용 자막/OSD 호환 스텁이 쓰였다. 이 바이너리는 배포 APK에 포함하지 않았다. 배포용 원래 mpv로 합성 ALAC 전환 검사를 별도로 통과했다.

- `queue_frames`: mpv 비동기 PCM 큐의 오디오 프레임 수(프레임당 채널 전체 포함).
- `pending_frames`: AO가 받아 아직 모두 소비하지 않은 PCM 프레임 수.
- `driver_delay_ms`: mpv의 마지막 출력 시각에 따른 출력 장치 잔량 **추정치**. HAL 하드웨어 큐를 직접 조회한 값이 아니다.
- `total_pcm_ms`: 큐+pending을 96kHz 시간으로 환산하고 driver 추정치를 합한 값.
- `swr_delay`: 현재 resampler의 입력 샘플레이트 기준 지연 샘플 수. 이번 동일 레이트의 포맷 변환에서는 직전·직후 모두 0이다. 이것을 전체 PCM 버퍼 0으로 해석하면 안 된다.
- `ao_available=0`: 최초 재생의 AO 생성 전 상태. PCM 버퍼 부족 판정 대상에서 제외한다.

네이티브 값은 재초기화 지점에서 직접 읽었으며 AudioFlinger 자료는 별도의 전후 스냅샷이다. Dart 로그의 시각은 로그 수신 시각이므로 두 시각 차이로 reinit 수행 시간이나 끊김 길이를 계산하지 않는다. 이 계측은 에뮬레이터에서의 결과이며 사용자 휴대폰의 물리적인 스피커 청취/녹음 결과가 아니다.

## 결과

| 항목 | 수정 전 | 수정 후 |
|---|---|---|
| 16bit ALAC 경로 | s16p → s16 → float | s16p → float |
| 16bit 새 트랙의 swresample init | 2회 | 1회 |
| 24bit 경로 | s32p → float | s32p → float |
| 초기 로드 포함 전체 init(자동 2회+수동 2회) | 7회 | 5회 |
| AO 열기 | 1회 | 1회 |
| AudioFlinger 트랙 ID | 55 유지 | 56 유지 |
| 전후 스냅샷 | 12개, underrun 0 | 12개, underrun 0 |
| 트랙의 PCM 출력 | float/96kHz/stereo | float/96kHz/stereo |

서로 다른 실행의 55/56 ID는 비교할 대상이 아니다. 각 실행 안에서 동일한 출력 트랙이 유지됐다는 뜻이다. 에뮬레이터의 HAL은 양쪽 모두 48kHz PCM16 MIXER이므로 시스템 믹서에서 96→48kHz 변환은 여전히 발생한다.

### 자동 Beautiful → 말해! 뭐해? 전환

수정 전 첫 변환의 직접 측정:

```text
before_swr_init input=s16p output=s16 queue_frames=46848 pending_frames=1248 driver_delay_ms=472.104 total_pcm_ms=973.104 playing=1 swr_delay=0
after_swr_init  input=s16p output=s16 queue_frames=46848 pending_frames=1248 driver_delay_ms=472.087 total_pcm_ms=973.087 playing=1 swr_delay=0
before_swr_init input=s16 output=float queue_frames=46848 pending_frames=1248 driver_delay_ms=470.654 total_pcm_ms=971.654 playing=1 swr_delay=0
after_swr_init  input=s16 output=float queue_frames=46848 pending_frames=1248 driver_delay_ms=470.625 total_pcm_ms=971.625 playing=1 swr_delay=0
```

수정 후:

```text
before_swr_init input=s16p output=float queue_frames=44544 pending_frames=3552 driver_delay_ms=465.120 total_pcm_ms=966.120 playing=1 swr_delay=0
after_swr_init  input=s16p output=float queue_frames=44544 pending_frames=3552 driver_delay_ms=465.095 total_pcm_ms=966.095 playing=1 swr_delay=0
[userspeed] 96000Hz stereo 2ch float
[userspeed] (disabled)
[convert] 96000Hz stereo 2ch float
[convert] (disabled)
[out] 96000Hz stereo 2ch float
```

자동 전환 중 큐와 pending은 0이 되지 않았다. 반대 자동 전환에서도 수정 전 약 977.37ms, 수정 후 약 977.30ms의 총 잔량 추정치가 남았다. 두 번의 초기화 경로는 확인됐으나 **그 초기화가 버퍼를 0으로 만들어 사용자의 끊김을 일으켰다는 가설은 이 측정으로 확인되지 않았다.**

### 수동 곡 넘김

수정 전·후 모두 다음 트랙의 `before_swr_init` 시점부터 `queue_frames=0 pending_frames=0 driver_delay_ms=0 total_pcm_ms=0 playing=0`이고 직후도 0이었다. 즉 수동 전환에서는 PCM이 0인 구간이 있지만, reinit 직전 이미 0이어서 reinit 때문에 양수에서 0으로 바뀌었다는 증거가 아니다. 자동 전환과 수동 명령에 따른 출력 중단을 구분한다.

## 파일과 재현

아래 경로는 별도 진단 ZIP 안의 경로이다. `comparison.json`에 전후 이벤트·전환 단계·출력 트랙 값, `../pcm-proof-baseline` 및 `../pcm-proof-normalized`에 전체/필터 로그·AudioFlinger 덤프·기기 정보가 있다. `native-pcm-instrumentation.patch`는 mpv v0.35.1의 오디오 계측 변경이고 `audio-only-build-compat.patch`는 진단 전용 자막/OSD 빌드 호환 변경이다. `app-normalization.patch`는 앱의 정규화 수정이다. `native-build-metadata.json`에 바이너리 해시와 원본 mpv commit을 기록했다.

원본 두 곡은 배포물에 포함하지 않는다. 제공한 진단 테스트를 별도 프로젝트에 넣고 원본을 `assets/qa-beautiful.m4a`, `assets/qa-malhae.m4a`로 등록한다. 진단 libmpv를 원래 media_kit 네이티브 패키지 대신 사용하는 임시 플러그인에 포함하고, `MediaKitPlayer.qaLastPlayer`와 log listener를 진단 프로젝트에만 추가해야 한다. `capture-*.py`는 이 작업 공간/에뮬레이터의 경로를 사용하므로 `ROOT`, `LOG`, `OUT`, `ADB`, 기기 ID를 환경에 맞춰 바꾸고 시험 전 수집기를 시작한다. 캡처 수집기가 각 전환 지점의 AudioFlinger 덤프를 읽은 후 `run-as` ack 파일을 생성해야 테스트가 진행한다.

일반 배포 프로젝트에서는 원래 바이너리를 사용해 `flutter test integration_test/android_track_transition_test.dart -d <Android기기ID>`로 합성 ALAC 회귀 검사를 재실행한다. 이 테스트는 전용 시험 기기에서 실행한다. 배포 APK의 초기화 옵션은 float/96kHz/stereo, pitch filter 없음이며 내부 PCM 계측은 진단 빌드에만 있다.
