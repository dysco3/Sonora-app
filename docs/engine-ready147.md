# 재생 엔진 준비를 통합 147 순서로 변경 — 2026-10-23

현재 1.0.146+150에서 재생 엔진 준비 부분만 Musicolet 통합 147(빌드 148)의 `SonoraActivity` 코드로 되돌렸습니다. 앱 전체를 147로 복원한 변경은 아닙니다.

## 준비 순서

1. 보관함·설정을 읽습니다.
2. 보관함 프레임 이후 `library_ready`를 보고합니다.
3. Android가 Flutter UI를 표시한 상태이면 지연 플러그인을 등록하고 파일 worker에서 `libmpv`를 로딩합니다. 아직 UI가 표시되지 않았다면 통합 147과 동일하게 표시 콜백 뒤 100ms 지연 경로에서 시작합니다.
4. 오디오 플러그인 등록이 끝나면 대기 중인 재생 요청을 해제합니다.
5. 기존 AudioService·AudioSession·저장된 모드 초기화, 엔진 준비 및 대기열 복원으로 이어집니다.

첫 화면 직후 독립적으로 libmpv를 미리 로딩하는 최근 최적화의 `startPlaybackLibraryLoad`·`finishPlaybackBackend`와 관련 상태 필드를 제거했습니다. `provideFlutterEngine`, `registerDeferredPlugins`, `awaitPlaybackBackend`, `failPlaybackBackend` 네 함수는 보관된 통합 147 소스의 함수 본문과 일치합니다.

파일 불러오기 진행 곡 수, 현재 파일·폴더 선택과 권한, Musicolet 태그 엔진·캐시·읽기 우선순위, 편집 화면, mpv/OpenSL ES·PCM·오디오 버퍼·음량 보정과 셔플·반복 정책은 유지합니다. 준비 중 첫 재생 터치와 저장된 곡·위치·순서를 보존하는 기존 플레이어 코드도 그대로입니다.

검증은 시작 화면·오류 처리 3개 호스트 검사, 정적 분석, Android profile의 합성 617곡 대기열 복원 및 준비 중 한 번의 미니플레이어 터치 후 실제 위치 증가 검사입니다. ARM64 release 빌드·서명·정렬 결과는 `engine-ready147-verification.json`, `engine-ready147-native-results.json`, `build-logs/*engine-ready147*`에 기록합니다. 실제 휴대폰 청취와 iOS 재빌드는 이번에 수행하지 않았습니다. 이 변경이 모든 기기에서 더 빠르다는 뜻은 아닙니다.
