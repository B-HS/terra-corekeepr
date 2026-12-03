# 서버 종료 후 플레이어 입퇴장 알림 재전송

- 증상: Discord 에 "서버 종료" 알림 뒤로 이미 지난 입장·퇴장 알림이 반복해서 도착.
- 원인: `docker stop` 으로 `docker logs -f` 스트림이 끝나면 systemd(Restart=always)가 감시 스크립트를 재시작하고, 멈춘 컨테이너에 `docker logs -f --since <StartedAt>` 를 실행해 전체 로그를 다시 읽었다. VM 삭제 전까지 5초마다 반복.
- 해결: 컨테이너가 실행 중이 아니면 읽지 않고 대기. 세션(StartedAt)과 접속자 목록을 `/run/core-keeper/player-watch.*` 에 저장해, 같은 세션에서 재시작하면 현재 시각부터 읽고 인원 수를 이어 간다.
- 검증: 가짜 docker 로 새 세션·재시작·정지 3경우 확인. 실 VM 에서 감시 재시작 후 종료 스크립트 실행 시 "not running; waiting" 만 기록되고 알림 없음.
- 커밋: 892e70f
