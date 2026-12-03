# PROCESS

## GCP Spot VM Core Keeper 서버 Terraform 구현 (2026-12-03)

근거: `docs/core_keeper_gcp_prd.md`
workflow: A (다중 에이전트), subagent 모델: `ollama-cloud/deepseek-v4.1-flash#max` (최신 별칭, 사용자 지정), orchestrator: pen(opus)
배치: PRD 5장의 구조를 저장소 루트에 둔다 (`core-keeper-gcp/` 하위 폴더 대신 루트 = 이 저장소).

- [x] 1. 외부 근거 조사 (doc-pen) — core-keeper-dedicated 이미지 환경변수·경로, google provider 스펙
- [x] 2. Terraform 구성 (sub-pen) — versions.tf, variables.tf, main.tf, outputs.tf, terraform.tfvars.example, .gitignore
- [x] 3. 라이프사이클 스크립트·Makefile (sub-pen) — scripts/startup.sh.tftpl, scripts/shutdown.sh.tftpl, Makefile
- [x] 4. 독립 검증 (verify-pen) — terraform fmt/validate (docker), shellcheck
- [x] 5. 독립 리뷰 (review-pen)
- [x] 6. docs 기록, Git 상태 보고

### 위임 기록

| taskId | agent | sessionID | 소유 파일 | 상태 |
| --- | --- | --- | --- | --- |
| doc-specs-01 | doc-pen | ses_dc44d5a7fffeYfpAPWzO760dvh | docs/memory/external-specs.md | cancelled (모델 변경: v4-pro → v4.1-flash) |
| doc-specs-02, doc-specs-03 | doc-pen | - | - | 준비만 됨(계약 오류로 폐기, 미실행) |
| doc-specs-04 | doc-pen | ses_dc44acb65ffeM3mV1RNnRXc2oe | docs/memory/external-specs.md | DONE (메인 확인: provider 8.12.0 registry 일치, Dockerfile 경로 일치) |
| impl-terraform-01 | sub-pen | ses_dc445cd80ffeKtbTAgk0CjrGlA | versions.tf, variables.tf, main.tf, outputs.tf, terraform.tfvars.example, .gitignore | INVALID(형식) → 메인 수용: 범위 밖 파일은 계약 check 인 `terraform init` 이 만든 .terraform.lock.hcl 뿐. 내용 직접 확인 |
| impl-scripts-01 | sub-pen | ses_dc4456dc4ffe5GGXiez0e0bZ1m | scripts/startup.sh.tftpl, scripts/shutdown.sh.tftpl, Makefile, README.md | DONE (메인 확인) |
| verify-01 | verify-pen | - | - | 준비만 됨(TF 바이너리 실행 권한 없음 경고) → 메인이 직접 검증 |
| review-01 | review-pen | ses_dc43999c5ffenoV6QmewMxQLny | (읽기 전용) | DONE → high 1·medium 일부 메인 반영, 나머지 QA 부채 |

### 메인 검증 결과 (2026-12-03)

- `terraform fmt -check -recursive`, `terraform validate`: exit 0
- 임시 사본 + `mock_provider "google"` `terraform test`: 5 passed (off/on/ARM 거부/world_name 따옴표 거부/game_id 길이 거부)
- templatefile 렌더(world_name 한글·공백·#) → startup/shutdown/backup `shellcheck` exit 0, `bash -n` ok
- `make -n up`, `make -n down ZONE=… MACHINE_TYPE=…`: `-var` 전달 확인
- 메인 수정: variables.tf 에 world_name(셸 메타문자 거부), container_image(이미지 참조 형식) validation 추가

### 리뷰 반영 (메인)

- F1/F2 마커 tmpfs 이동, F3 로컬 GameID 삭제, F4 크론 GameID 갱신, F5 복원 전 컨테이너 정지, F6 실행 중이면 업로드 중단, F7 경고 출력, F11 plan 에 server_enabled, F20/F21 검증 추가, F8·F9·F12b README 문서화
- F9 의 all_updates_rule 은 provider 가 채널/PubSub 를 요구해 되돌림
- 재검증: fmt/validate ok, `terraform test` 7 passed, shellcheck 0
- 기록: docs/history/2026-12-03-core-keeper-gcp-terraform.md, docs/quality-assurance/core-keeper-gcp-verification.md

- Git: remote `origin` = https://github.com/B-HS/terra-corekeepr.git, `main` push 완료(26ee55e)
