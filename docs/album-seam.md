# 앨범 헤더 스크롤 경계 그림자 제거

1.0.86에서 헤더를 접으면 AppBar Material elevation이 0에서 3으로 바뀌는 것을 두 화면 크기의 회귀 검사로 재현했습니다. 스크롤 중 헤더 끝에 그림자가 추가되고, 다시 펼칠 때 그림자 변화 애니메이션이 남을 수 있습니다.

1.0.87+91은 SliverAppBar elevation과 scrolledUnderElevation을 모두 0으로 고정하고 shadowColor를 투명으로 설정합니다. forceMaterialTransparency로 헤더 Material을 투명 타입으로 지정하여 접힘·펼침 도중에도 물리적인 그림자 경계를 그리지 않습니다. 배경/위치/스크롤 동기화/전체 커버/재생시간/음원은 그대로이며 곡 목록 구분선과 재생 기능은 유지합니다.

전체 Flutter 검사 및 정적 분석, 두 커버의 iOS Simulator 스크롤·접힘·펼침과 Material 타입/그림자 검사, Android ARM64 release 및 iOS Simulator 빌드를 확인합니다. 사용자 커버는 임시 UI 검사에만 쓰며 배포하지 않습니다. 실기기 FPS·청취·iOS 기기 서명은 수행하지 않습니다.
