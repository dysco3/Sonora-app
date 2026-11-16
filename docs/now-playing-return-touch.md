# Now Playing 닫기 직후 터치와 로딩 막대

## 확인한 원인

사용자 제스처의 스프링은 `_NowPlayingPresentation`의 별도 AnimationController로 움직입니다. 기존 구현은 스프링이 화면 높이까지 이동하고 위치·속도 허용 오차 안으로 완전히 정착한 뒤에야 NowPlayingRoute를 pop했습니다. 그동안 route의 animation 상태는 completed였고 Flutter ModalRoute의 전체 화면 ModalBarrier는 포인터를 차단했습니다. 화면 상단의 보관함이 이미 드러나도 보관함으로 터치가 전달되지 않았습니다.

수정 전 위젯 검사에서 커버/대기열 각각 닫기 확정 후 160ms 시점에 페이지 상단이 600pt 아래로 내려갔고 기존 route가 여전히 활성인 상태였습니다. 보관함 버튼 위치(90,110)를 터치해도 4개 경우 모두 콜백 횟수가 0이었습니다. 이는 UI 경로 재현이며 특정 실기기의 지연 시간을 측정한 결과가 아닙니다. 원본 기록은 `build-logs/tests-return-touch-before.log`입니다.

## 수정

- 닫기 확정 시 route의 `isDismissing`을 설정하고 해당 ModalBarrier만 IgnorePointer로 통과시킵니다. 이동 중인 페이지 자체는 기존 위치대로 터치를 받으므로 가려진 보관함을 누르는 동작은 통과하지 않습니다.
- 취소 가능한 당김에서는 차단막을 유지합니다. 기존 스프링의 속도·곡선·정착 방식은 변경하지 않았습니다.
- 대기열/가사 닫기는 부모 Now Playing과 상세 화면의 차단막을 함께 해제합니다.
- 닫는 중 미니플레이어를 다시 열면 closing route를 재사용하지 않습니다. 애니메이션 종료 시 더 이상 최상위가 아닌 기존 route는 그 route만 remove하며, 새로 열린 화면을 pop하지 않습니다.
- Now Playing의 loading/buffering 분기에 있던 LinearProgressIndicator를 제거했습니다. 실제 재생 상태와 버퍼 정책은 변경하지 않았으며 error 분기는 유지합니다.

## 검사

`test/now_playing_return_touch_test.dart`는 커버/대기열/가사에서 당김 취소, 닫기 도중 보관함 터치, 새로운 화면 열기, 새로운 플레이어 열기 및 실제 SonoraApp 미니플레이어 재진입을 확인합니다. 선택 곡과 대기열 보존도 검사합니다. 기존 진입·닫기·검색 포커스·알림 탐색 검사도 전체 테스트에 포함됩니다.

새 검사 재실행: `flutter test test/now_playing_return_touch_test.dart`.

실기기 터치나 음악 청취 검사는 수행하지 않았습니다. 빌드 및 검사 결과는 README와 `build-logs/*-return-touch.log`에 기록합니다.
