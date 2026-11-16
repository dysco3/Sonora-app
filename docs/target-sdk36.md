# Android targetSdk 36 전환

앱 버전 1.0.146+150 / dev.sonora.sonora / minSdk 24 / arm64-v8a.

## 변경 범위

- Gradle의 targetSdk를 36으로 고정.
- 통합 스크립트도 최종 apktool.yml의 targetSdkVersion을 36으로 설정. 원본 APK의 28로 덮어쓰지 않음.
- 기존 시작 권한 컨트롤러의 허용·거부 분기는 유지하되, 요청 이름만 Android 13 이상 READ_MEDIA_AUDIO, Android 10–12 READ_EXTERNAL_STORAGE, 이전 WRITE_EXTERNAL_STORAGE로 선택.
- WRITE_EXTERNAL_STORAGE의 maxSdkVersion은 28, READ_EXTERNAL_STORAGE의 maxSdkVersion은 32. FOREGROUND_SERVICE_MEDIA_PLAYBACK 선언을 최종 통합 APK에 추가.
- 원본 편집기 초기화 PendingIntent에 FLAG_IMMUTABLE을 추가해 API 31 이상 오류를 방지. 원본 Tag2Activity는 기존 뒤로가기·미저장 확인 처리를 유지하도록 predictive back을 해당 화면에만 끔.
- 기존 파일 헬퍼의 DocumentFile 조회 시작점에 이미 저장된 파일·폴더 URI 권한 조회를 추가했습니다. Android 11 이상에서만 적용하며, 원본 파일 스트림 복사·태그 파서·태그 저장 제어는 유지합니다. 새 조회는 사용자가 읽기·쓰기를 허용한 문서만 반환합니다. 태그 초기화 작업자도 시작 화면과 같은 음악 읽기 권한을 검사합니다.
- 파일/폴더 선택, 보관함 등록·읽기, 태그 파서·저장 제어, 재생 엔진, Dart UI, 앱 버전은 이번 작업에서 변경하지 않음.

## 확인

최종 APK의 targetSdkVersion=36, minSdkVersion=24 및 arm64 전용 구성을 확인했습니다. 이전 APK에서 업데이트 설치한 뒤 실제 음악 권한 대화상자를 허용하고, Android 시스템 폴더 선택기로 두 곡을 등록해 제목·가수·음질을 읽었습니다. 최종 APK에서 실제 미디어 세션 PLAYING→PAUSED→PLAYING 및 시스템 알림의 재생/일시정지 버튼 동작을 확인했습니다. 이전 곡 버튼은 3초 이상 재생한 현재 곡을 0초로 되돌리는 기존 동작을 유지했습니다. 원본 태그 파서·편집기·저장 관련 596개 클래스와 오디오 네이티브 라이브러리의 동일성도 검사했습니다.

생성한 ALAC 음원의 네이티브 편집기 읽기·취소·저장도 통과했습니다. 취소 시 파일 전체 해시가 같고, 저장 후 디코딩한 PCM 해시가 원본과 같았습니다. 사용자 원본 음원에는 저장 검사를 하지 않았습니다.

## 플랫폼 차이·제한

최신 Android는 target 33 이상에서 MediaSession의 PlaybackState로 알림 버튼을 배치하므로 시스템 알림 모양은 28 대상 빌드와 달라질 수 있습니다. 에뮬레이터는 Google Android API 37이며 실제 Samsung Now Bar는 검증하지 않았습니다. iOS는 변경·재빌드하지 않았습니다. 이번 검사는 무음 에뮬레이터 상태 검사이며 실제 청취 검사가 아닙니다.

Android 16에서 target 36 앱에는 edge-to-edge와 predictive back 기본 정책도 적용됩니다. 모든 구형 네이티브 편집 화면, 모든 Android 버전, 클라우드·비공개 제공자 URI의 저장까지 검증한 것은 아닙니다. scoped storage는 전체 저장소 쓰기 권한을 제공하지 않으므로 기존 파일의 접근·쓰기 가능 범위가 target 28과 다를 수 있습니다. 시스템 문서 선택기로 음악 폴더 접근을 허용해야 합니다.

관련 Android 공식 문서: [Android 13 음악 권한·미디어 버튼](https://developer.android.com/about/versions/13/behavior-changes-13), [음악 재생 foreground 권한](https://developer.android.com/about/versions/14/changes/fgs-types-required), [Android 16 대상 앱 동작](https://developer.android.com/about/versions/16/behavior-changes-16).
