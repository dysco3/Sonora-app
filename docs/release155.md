# 155버전 · 빌드 156

돌비 음질 상세에서 비트 깊이를 숨깁니다. Dolby Atmos 감지 항목·E-AC-3·AC-3에 적용합니다. 무손실의 비트 깊이는 기존대로 표시하며 AudioInfo에 저장된 비트 값은 삭제하지 않습니다.

채널은 마지막 항목에 표시하고 모든 음질 상세의 채널 단위를 ch로 바꿉니다.

- 기본 구성 확인: E-AC-3 · 48.0kHz · 5.1ch
- 구성 정보 없이 채널 수만 확인: E-AC-3 · 48.0kHz · 6ch
- 무손실: ALAC · 24bit · 96.0kHz · 2ch

AC-3/E-AC-3의 acmod와 LFE 비트, MP4의 dac3/dec3에서 기본 채널 구성을 읽습니다. 채널 수가 같은 2.0과 1.1도 LFE 정보로 구분하며, 단순히 총 채널 수에서 1을 빼 구성으로 추정하지 않습니다. 여러 독립/종속 서브스트림의 구성이 확인되지 않으면 숫자를 만들어 넣지 않습니다.

Dolby Atmos JOC의 복원 가능한 객체/채널 수나 complexity 값만으로 사진의 9.1.6 스피커 배치를 확정하지 않습니다. 이번 리더는 기본 채널 베드 구성을 읽으며 Atmos 객체의 높이 위치나 실제 출력 렌더러 배치를 새로 분석하지 않습니다. 예를 들어 Atmos 파일도 기본 베드가 5.1이면 5.1ch로 표시됩니다. 이 표시는 원본의 기본 구성 정보이며 실제 출력 채널을 보장하지 않습니다.

참고: [Dolby Digital Plus 비트스트림 구조](https://ott.dolby.com/OnDelKits/DDP/Dolby_Digital_Plus_Online_Delivery_Kit_v1.5/Documentation/Playback/SDM/help_files/topics/c_ddp_structure.html), [Dolby Digital Plus JOC 설명](https://professionalsupport.dolby.com/s/article/What-is-Dolby-Digital-Plus-JOC-Joint-Object-Coding).

기존 보관함의 돌비 항목도 상세를 열 때 작업 스레드에서 원본을 읽어 구성을 확인합니다. 원본 파일이나 보관함을 다시 쓰지 않습니다. Android 문서는 기존에 허용된 FD를 기존 읽기 전용 리더로 읽고 완료 시 닫습니다. 기존 kbps 줄·회색 13 크기·간격·감지 문구는 유지합니다.

전체 테스트·정적 분석·서명·16KiB 정렬·SDK·버전·ARM64·이전 버전과의 오디오 네이티브 라이브러리 비교 결과는 release155-verification.json 및 build-logs/release155-*에 기록합니다. 출력 엔진·권한·태그 저장·크로스페이드·반복모드 코드는 그대로입니다. 이번 메타데이터 표시 변경을 위해 실기기 청취 검사나 iOS 배포 IPA 생성은 수행하지 않았습니다.
