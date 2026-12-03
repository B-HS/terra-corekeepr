# Core Keeper GCP Spot 서버

Core Keeper 전용 서버를 GCP Spot VM(서울, Debian 13)에서 필요할 때만 켜는 Terraform 구성이다. 세이브는 GCS 버킷에 남고, VM은 끄거나 8시간이 지나면 삭제된다. 상태는 Discord 로 알린다.

```bash
./start.sh   # 켜기: 세이브 복원 → 서버 시작 → Discord 로 Game ID 알림
./stop.sh    # 끄기: 안전 종료 → 세이브 업로드 → Discord 종료 알림 → VM 삭제
```

`stop.sh` 를 잊어도 시작 8시간 뒤 GCP 가 VM 을 삭제하며, 그 직전에 세이브 업로드와 종료 알림이 실행된다.

## 처음 설정

1. gcloud CLI 와 Terraform(1.9+)을 설치하고 로그인한다.

   ```bash
   gcloud auth login
   gcloud auth application-default login
   ```

2. 설정 파일을 만들고 `project_id`, `billing_account` 를 채운다. 결제 계정이 KRW 면 `budget_currency_code = "KRW"` 와 원 단위 `budget_amount` 를 쓴다.

   ```bash
   cp terraform.tfvars.example terraform.tfvars
   gcloud billing accounts list
   ```

3. Discord webhook URL 을 Secret Manager 에 등록한다. 입력값은 화면과 셸 기록에 남지 않는다.

   ```zsh
   gcloud services enable secretmanager.googleapis.com --project <project_id> && read -rs "URL?Discord webhook URL: " && echo && printf %s "$URL" | gcloud secrets create core-keeper-discord-webhook --project <project_id> --replication-policy=automatic --data-file=- ; unset URL
   ```

   URL 을 바꿀 때는 `gcloud secrets create ... --replication-policy=automatic` 부분을 `gcloud secrets versions add core-keeper-discord-webhook --project <project_id>` 로 바꿔 실행한다. 알림을 끄려면 `discord_webhook_secret_id = ""`.

4. 초기화한다.

   ```bash
   make init
   ```

`terraform.tfvars` 와 `terraform.tfstate` 는 Git 에 올라가지 않는다. 특히 `terraform.tfstate` 는 지우거나 잃어버리지 말고 따로 백업한다.

## 명령

| 명령 | 동작 |
| --- | --- |
| `./start.sh` / `make up` | VM 생성, 서버 시작 |
| `./stop.sh` / `make down` | 안전 종료 후 VM 삭제 |
| `make id` | 현재 Game ID 출력 |
| `make logs` | 서버 로그 실시간 보기(IAP SSH) |
| `make ssh` | VM 접속(IAP SSH) |
| `make plan` | 변경 미리보기 |
| `make status` | Terraform output 출력 |

Spot 재고가 없으면 존이나 머신 타입을 바꿔 켠다: `./start.sh ZONE=asia-northeast3-b`, `./start.sh MACHINE_TYPE=e2-standard-2`. 끌 때도 같은 값을 넘긴다.

## Discord 알림

| 알림 | 내용 |
| --- | --- |
| 서버 준비 완료 | Game ID, 외부 IP, 시작 시각, 자동 종료 예정(KST), 최대 인원 |
| 플레이어 입장·퇴장 | 이름, 현재 인원 |
| Game ID 변경 | 서버 재시작으로 ID 가 바뀐 경우 이전·새 ID |
| 서버 종료 | 사유(수동 종료 / Spot 선점 / 자동 종료), 가동 시간, 세이브 업로드 결과 |

## 동작 방식

- **시작:** Docker 설치 → `gs://<bucket>/save/` 에서 세이브 복원 → `escaping/core-keeper-dedicated` 컨테이너 실행 → Game ID 업로드와 준비 알림. 복원에 실패하면 서버를 띄우지 않아 기존 세이브를 덮어쓰지 않는다.
- **운영 중:** 5분마다 세이브를 GCS 로 증분 백업한다. 버킷은 버전 관리가 켜져 있어 30일 안의 이전 세이브로 되돌릴 수 있다.
- **종료:** 컨테이너 정지(최대 15초) → 최종 업로드 → 종료 알림. Spot 선점 시 GCP 가 주는 종료 시간은 최대 30초이며, 실측 종료 처리 시간은 약 6초다.
- **보안:** 게임은 Steam 릴레이로 접속해 열린 포트가 없다. SSH 는 IAP 대역(`35.235.240.0/20`)만 허용한다. VM 은 세이브 버킷과 webhook 시크릿만 접근할 수 있다.
- **비용:** VM 과 디스크는 꺼지면 삭제되고, 버킷·서비스 계정·방화벽·예산 알림만 남는다. 예산 알림은 메일만 보내며 지출을 막지 않는다.

## 문제 확인

`make ssh` 로 접속한 뒤:

| 확인 대상 | 명령 |
| --- | --- |
| 시작 스크립트 | `sudo journalctl -u google-startup-scripts` |
| 종료 스크립트 | `sudo journalctl -u google-shutdown-scripts` |
| 백업 | `sudo tail -n 50 /var/log/core-keeper-backup.log` |
| 입퇴장 감시 | `sudo journalctl -u core-keeper-player-watch` |
| 컨테이너 | `sudo docker ps -a` |

서버는 켤 때마다 Steam 에서 게임을 받으므로 준비 알림까지 2~3분 걸린다. 그보다 오래 걸리면 `make logs` 로 진행 상황을 본다.

## 참고 문서

- 요구사항: `docs/core_keeper_gcp_prd.md`
- 외부 스펙·OS 선정 근거: `docs/memory/external-specs.md`
- 검증 현황: `docs/quality-assurance/core-keeper-gcp-verification.md`
