# 2026-12-03 GCP Spot VM Core Keeper 서버 Terraform 구현

- 근거: `docs/core_keeper_gcp_prd.md`, 외부 스펙 `docs/memory/external-specs.md`
- 진행: workflow A, subagent `ollama-cloud/deepseek-v4.1-flash#max`, 조율 pen(opus)
- 결과 파일: `versions.tf`, `variables.tf`, `main.tf`, `outputs.tf`, `terraform.tfvars.example`, `.gitignore`, `.terraform.lock.hcl`, `scripts/startup.sh.tftpl`, `scripts/shutdown.sh.tftpl`, `Makefile`, `README.md`, `tests/plan.tftest.hcl`

## PRD 대비 결정

- 파일은 PRD의 `core-keeper-gcp/` 대신 저장소 루트에 둔다.
- PRD의 "선점 30초 전 통지"는 "통지 후 shutdown script 최대 30초"로 정정(README).
- 세이브 볼륨 `/data/core-keeper`, GameID 는 서버 파일 볼륨 `/data/core-keeper-files/GameID.txt`.
- 복원 성공 마커를 tmpfs(`/run/core-keeper/restored`)에 두어 복원 실패·재부팅 시 빈/부분 세이브가 GCS를 덮어쓰지 않게 했다.
- 재부팅 시 자동 재기동된 컨테이너를 복원 전에 정지, 로컬 GameID 삭제, 크론이 GameID 도 갱신.
- shutdown 은 컨테이너가 여전히 실행 중이면 업로드를 건너뛴다.
- `make down` 의 VM 내 안전 종료 실패는 경고 출력 후 계속(드리프트로 VM이 이미 없을 때도 상태 정리 가능해야 함).
- 예산 `all_updates_rule.enable_project_level_recipients` 는 provider 8.12 에서 알림 채널/PubSub 없이 쓸 수 없어 제외하고 README 에 수신자 조건을 기록.
- `world_name`·`container_image`·`budget_amount` 에 입력 검증 추가.

## 검증

`docs/quality-assurance/core-keeper-gcp-verification.md` 참조. 실제 GCP apply 는 미실행.
