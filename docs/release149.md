# 149버전 · 빌드 150

하단 버튼의 원형 배경을 없애기 직전 저장본으로 `lib/ui/app.dart`와 `lib/ui/lyrics_button.dart`를 복구했습니다. 이후 적용한 검정색 선택 아이콘 변경도 함께 되돌렸습니다. 버튼 위치·동작, 플레이리스트 메뉴, 태그·재생 코드는 변경하지 않았습니다.

SDK 36/minSdk 24, 설치 ID와 서명 키를 유지합니다. Android ARM64 APK만 빌드합니다. 검사 결과는 `release149-verification.json`, 로그는 `build-logs/release149-*`에 기록합니다. iOS는 이번에 재빌드하지 않습니다.
