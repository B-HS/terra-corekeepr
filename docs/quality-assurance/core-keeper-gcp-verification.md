# Core Keeper GCP 검증 현황과 테스트 부채

## 로컬 검증 (2026-12-03, Terraform 1.17.3, google 8.12.0)

- [x] `terraform fmt -check -recursive` exit 0
- [x] `terraform validate` Success
- [x] `terraform test` (`tests/plan.tftest.hcl`, mock provider) 7 passed: VM off/on, SPOT·DELETE·43200s·auto_delete·n2d, IAP 대역, 예산 프로젝트 필터, ARM·world_name 따옴표·game_id 길이·container_image 선행 `-`·소수 예산 거부
- [x] templatefile 렌더(한글·공백·`#` 월드명) 후 startup/shutdown/backup `shellcheck` 0, `bash -n` ok
- [x] `make -n up|plan|down ZONE=… MACHINE_TYPE=…` 인자 전달

## 실제 GCP에서 확인할 항목 (첫 `make up` 시)

| 항목 | 재현 조건 | 생략 이유 | 남은 위험 | 실행 시점 |
| --- | --- | --- | --- | --- |
| SPOT + `preemptible=true` + `max_run_duration` API 수용 | `make up` | 자격증명 없음 | 400 오류 시 README 대안 적용 | 첫 apply |
| `roles/storage.objectAdmin` 만으로 `gcloud storage ls/rsync/cp/rm` 동작 | VM startup 로그 | 실행 환경 없음 | `storage.buckets.get` 필요 시 403 → 버킷 범위 `roles/storage.legacyBucketReader` 추가 | 첫 부팅 |
| `max_run_duration` 삭제 시 shutdown-script 실행 | `max_run_duration_seconds=300` 테스트 | 실행 환경 없음 | 미실행이면 최종 업로드 없음, 손실 최대 백업 주기 | 운영 전 1회 |
| Spot 30초 예산 내 `docker stop -t 15` + rsync 완료 | `gcloud compute instances simulate-maintenance-event` 또는 실제 선점 | 실행 환경 없음 | 초과 시 최종 업로드 중단 | 운영 전 1회 |
| 첫 실행 판정 문구 `matched no objects` | 빈 버킷 첫 부팅 | gcloud 없음 | 문구 변경 시 첫 부팅 fail-closed | 첫 부팅 |
| 호스트 유지보수로 TERMINATED 상태가 남는 경우 | 유지보수 이벤트 | 재현 어려움 | `make up` 이 변경 없음으로 끝남 → `make down && make up` | 발생 시 |

## 남긴 저위험 항목 (review-01)

- shutdown 에서 5초 안에 백업 락을 못 얻으면 크론 rsync 와 겹칠 수 있다(F15).
- 크론 백업은 실행 중인 서버의 세이브를 그대로 rsync 한다(F16). 버저닝으로 이전 버전 복구 가능.
- 버저닝 비현재 버전이 30일 누적되어 저장 비용이 늘 수 있다(F18). 실측 후 `noncurrent_version_retention_days` 조정.
- GameID GCS 삭제 실패와 "없음"을 같은 로그로 처리한다(F14).
