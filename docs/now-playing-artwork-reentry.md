# 빠른 Now Playing 재진입 시 커버 분리 수정

## 재현과 원인

1.0.74의 보관함 즉시 터치 수정 후, 스프링이 닫는 페이지를 정리하기 전에 새 Now Playing을 열 수 있습니다. 커버가 있는 닫는 페이지와 새 페이지는 모두 `now-playing-queue-cover` Hero를 가지고 있었고, HeroController는 두 커버를 같은 전환 대상으로 취급했습니다. `queue-cover-flight` 이미지를 Navigator overlay에 따로 올리므로 커버가 페이지의 이동·마스크와 분리되어 나타났습니다. 이전 즉시 터치 회귀 검사는 art가 없는 곡을 써서 이 경로를 확인하지 못했습니다.

실제 PNG 커버를 붙인 신규 위젯 검사에서 커버 화면 및 대기열 닫기 후 300ms에 재진입했습니다. 수정 전 두 경우 모두 새 화면 진입 중 `queue-cover-flight` 1개가 나타나 기대(0개)에 실패했습니다. 기록은 `build-logs/tests-art-reentry-before.log`입니다.

## 수정 위치

`_NowPlayingPresentation`에서 닫기가 확정될 때 `closing=true`를 setState로 반영하고, page subtree 안의 HeroMode를 비활성화합니다. Flutter의 Hero 탐색은 route.subtreeContext 내부에서 시작하므로 transitionsBuilder 바깥쪽에 HeroMode를 두는 것만으로는 이 문제를 차단할 수 없습니다. 일반적인 커버·대기열·가사 이동과 취소된 당김에서는 Hero를 유지합니다. 새 페이지의 커버를 숨기거나 로딩을 지연시키는 방식은 사용하지 않습니다.

## 검사 범위

`test/now_playing_artwork_reentry_test.dart`는 실제 PNG 커버를 가진 SonoraApp의 미니플레이어를 통해 빠르게 재진입합니다. 커버와 대기열에서 닫기 각각을 검사하고, 새 화면 26프레임 동안 커버가 화면 상단의 8% 위치를 유지하며 별도 Hero flight가 없는지 확인합니다. 평소 대기열 진입에는 Hero flight가 유지되는지도 확인합니다. 곡·대기열 보존과 기존 route 정리 역시 검사합니다.

재실행: `flutter test test/now_playing_artwork_reentry_test.dart`.

실기기 음악 청취·성능 검사는 수행하지 않았습니다. 기본 재생 구조와 라이브러리를 변경하지 않았습니다. 네이티브 라이브러리 동일성 및 빌드/전체 검사 결과는 README와 `build-logs/*-art-reentry.log`에 기록합니다.

## iOS 화면 확인

iOS 시뮬레이터 debug UI에서 커버 닫기 2회, 대기열 닫기 1회로 빠른 재진입을 검사했습니다. 세 경우 모두 기존 닫는 route가 활성인 순간 다시 열었고, 관측한 모든 새 페이지 프레임에서 별도 Hero overlay는 0개였으며 커버 상대 상단은 화면 높이의 8%(76.48pt)를 유지했습니다. 전체 프레임 관측은 `now-playing-artwork-reentry-verification.json`, 실행 기록은 `build-logs/qa-ios-art-reentry.log`입니다. 이 결과는 실기기 FPS·음악 청취 검사가 아닙니다.
