# 복구 가능한 ALAC 패킷 오류 — 1.0.137+141

문제: ‘연의 편지’ 재생 중 `Error decoding audio.` 한 번이 발생하면 Android MediaKit bridge가 processingState=idle과 errorCode=1을 게시했다. just_audio는 활성 엔진의 idle 전환을 보고 mpv를 해제하므로, decoder가 다음 패킷을 처리할 수 있어도 곡 전체가 중단됐다.

137은 mpv lavc decoder의 정확한 패킷 오류 문구 `Error decoding audio.`에만 제한된 복구 관찰을 적용한다. 즉시 idle/error를 게시하지 않고 mpv가 다음 패킷을 처리하도록 둔다. 150ms 간격으로 실제 native 상태와 audio-pts를 읽는다. 기존 PCM 1초·OpenSL ES 500ms 버퍼에 남아 있던 소리만으로 복구를 잘못 판정하지 않도록, 오류 이후 1.5초 이상 관찰한 뒤 이어지는 output timestamp 진행을 확인한다. 3초 안에 회복하지 못하면 기존 실패 경로로 처리한다. 반복 오류가 관찰 제한 시간을 연장하지 않는다.

파일 열기/미지원 codec 등의 다른 오류는 즉시 기존 실패 경로로 처리한다. 아무 PCM도 디코딩하지 못한 채 EOF가 된 경우도 실패로 처리한다. 일시정지로 출력이 멈춘 경우 관찰을 중단하고 재생 시 다시 관찰한다. seek·다른 곡·새 대기열·엔진 해제는 기존 관찰을 취소하며 이전 관찰 결과가 새 재생 상태를 바꾸지 않는다. 실패한 loading future는 오류로 완료하므로 로딩 상태에 남지 않는다.

## 실제 Android 엔진 검증

Android ARM64 emulator, Flutter profile, 앱과 같은 mpv·MediaKit 및 기존 float/96kHz/stereo 정규화·audio-buffer=1.0·OpenSL ES 출력 설정 사용. 원본 ‘연의 편지.m4a’는 프로젝트 밖에서 emulator의 임시 app-private 시험 경로로만 공급했다. 원본 파일은 수정하지 않았고 APK/ZIP에도 포함하지 않았다.

217초로 탐색하여 약 222.35초의 잘못된 ALAC 패킷을 통과하는 시험을 두 번 실행했다. 두 번 모두 동일한 packet error가 실제 엔진에서 발생했지만 앱 error stream은 0건이고 ready/playing 상태와 현재 곡 인덱스를 유지했다. 복구 확인 시 native audio-pts는 각각 `222.945694 → 223.098974`, `222.949838 → 223.100158`로 진행했다. 이후에도 각각 `226.035919`, `226.024095`까지 진행하고 core-idle=no, pause=no인 것을 확인했다.

곡 끝에서 정상 ALAC 다음 곡으로 자동 전환하고 일시정지/재생이 작동하는지도 검사했다. 일반 텍스트를 담은 가짜 M4A는 `Failed to recognize file format.`으로 실패했다. 자체 생성 tone ALAC의 컨테이너·header는 유지하고 mdat의 모든 패킷을 잘못된 syntax로 바꾼 별도 대조 파일도 `Playback did not recover.`로 실패했다. 그 뒤 정상 파일을 다시 선택하면 새 오류 없이 재생됐다.

실제 휴대폰 청취 시험은 아니다. 잘못된 패킷의 원래 음성 데이터를 복원하거나 원본을 재인코딩하는 변경이 아니므로 해당 구간에는 짧은 끊김/누락이 남을 수 있다. 정상 원본을 다시 확보하면 파일 쪽 문제도 해결할 수 있다.

## 검증과 범위

- 전체 테스트 253개, 정적 분석 통과.
- 단일 패킷 뒤 출력 진행, 버퍼에 남은 PCM만 진행하다 멈춘 경우, loading 실패 완료, fatal 오류 유지, seek 취소, EOF에 PCM 없음, 수동 pause/resume, 늦은 probe가 실패 상태를 복구하지 못하는 조건 검사.
- Android ARM64 release와 iOS Simulator 빌드 통과. iOS는 기존 just_audio native backend를 유지한다.
- 136→137 업데이트와 서명/기존 설정/대기열/위치 유지 확인.
- 화면 배치, 셔플/반복 동작, 앱 실행 최적화, 기존 오디오 출력 설정과 native audio `.so` 파일 유지. 페이드·음량 조절·원본 음악 복사 저장 기능은 추가하지 않았다.
- 프로젝트 진단 테스트: `integration_test/android_packet_recovery_test.dart`.
- 상세 결과: `packet-recovery-verification.json`, `packet137-native-results.json`, `build-logs/packet137-*.log`.

진단 테스트는 `PACKET137_INPUT_READY`에 표시된 시험 폴더에 외부 입력 `letter.m4a`와 `input.ready`를 공급한 후 진행한다. 해당 원본 없이 이 외부 입력 시험은 통과할 수 없다. 전체 일반 테스트에는 외부 곡이 필요하지 않다.
