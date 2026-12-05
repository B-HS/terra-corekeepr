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

## 실환경 검증 + Debian 13·Discord 알림 (2026-12-03)

workflow: A, subagent `ollama-cloud/deepseek-v4.1-flash:1017#max`, 조율 opus. 프로젝트 `core-keeper-3714ef`.

- [x] 첫 배포: iam API 누락 403 → 수정. SPOT+preemptible+max_run_duration 수용 확인. objectAdmin 으로 gcloud storage 동작 확인
- [x] 크론 백업 exit 127(snap gcloud PATH) → 수정, 재배포 후 backup completed 확인
- [x] 안전 종료 6초, worlds/0.world.gzip 업로드. 재기동 복원 md5 일치(a42b5747…)
- [x] 실접속(사용자 HS) → make down → GCS 월드 44KB→547KB, 버전 2개. 커밋 09e057e
- [x] 플레이어 로그 형식 확보: `[userid:N] player NAME connected islocalplayer=`, `Disconnected from userid:N with reason R`
- [ ] Debian 13 + Discord 알림 구현 — impl-debian-discord-01 / sub-pen / ses_dc4023daeffeooiEMcIhHI3ilc / main.tf, variables.tf, outputs.tf, terraform.tfvars.example, scripts/*, tests/plan.tftest.hcl, README.md, docs/memory/external-specs.md, Makefile / running
- [ ] 메인 검증·리뷰
- [ ] 재배포 실환경 검증(복원·알림 3종·백업)
- [ ] 커밋·push
- [x] Debian 13 + Discord 알림 구현(sub-pen PARTIAL → 메인 마무리: 테스트 단언 수정, 문서) — 219595b
- [x] 실 VM 검증: Debian 13 복원 md5 일치, 준비·입퇴장·종료 알림 수신(사용자 확인)
- [x] 버그: 종료 후 입퇴장 알림 재전송 → docs/bug/2026-12-03-player-watch-replay.md
- [x] 자동 종료 12시간 → 8시간(max_run_duration 28800, 실 VM 확인), start.sh/stop.sh 추가 — 892e70f
- [ ] review-pen 독립 리뷰(미실시)

## 다음 작업 (2026-12-04 예정)

- [ ] 사용자가 운영하던 기존 Core Keeper 서버 파일(월드 세이브)을 `gs://core-keeper-3714ef-core-keeper-saves/save/` 에 업로드하고 `./start.sh` 로 복원 확인
  - 업로드 전 현재 세이브 백업(버저닝 확인), 월드 인덱스(`worlds/<N>.world.gzip`)와 `world_index` 일치 확인
- 후보: state GCS backend, 8시간 자동 종료 실측, 이미지 태그 고정, 종료 10분 전 알림, review-pen 리뷰

## 기동 전 점검 (2026-12-05)

- [x] gcloud 사용자·ADC 토큰 유효, 프로젝트 ACTIVE·결제 연결, 필요 API 활성, 버킷(버저닝)·웹훅 시크릿(서버 SA accessor) 정상, `terraform validate` ok, `plan` 은 VM 1개 생성만, n2d CPU 쿼터 0/16
- [ ] 확인 필요: default 네트워크의 `default-allow-ssh`(0.0.0.0/0 tcp:22)·`default-allow-rdp` 가 외부 IP 를 가진 VM 에도 적용됨 — README 의 "SSH 는 IAP 대역만" 과 다름

## 기존 월드(4번) 이관 (2026-12-05)

- [x] 원본 `~/Downloads/worlds/4.world.gzip`(+`.pugbackup`), 헤더가 서버 생성 세이브와 동일 형식 확인
- [x] 기존 `save/` 를 `gs://core-keeper-3714ef-core-keeper-saves/archive/2026-12-05-before-world4/save/` 로 복사(11개 일치)
- [x] `save/worlds/4.world.gzip` 업로드, MD5 9b1dca7b… 원본 일치. 테스트 월드 `0.world.gzip` 은 남김(로드 안 됨)
- [x] `terraform.tfvars` `world_index = 4` (Git 제외 파일)
- [ ] `./start.sh` 후 4번 월드 로드 확인
- [x] 리전 검토(2026-12-05): 도쿄·오사카 Spot 단가 비교 후 사용자 결정으로 서울(asia-northeast3) 유지
