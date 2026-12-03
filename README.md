# Core Keeper GCP Spot 서버

Core Keeper 전용 서버를 GCP Spot VM에서 필요할 때만 켜고 끄는 Terraform 구성이다. 세이브 데이터는 GCS 버킷에 영속화하고, VM과 부트 디스크는 `make down` 또는 선점 시 삭제한다.

## 사전 준비

1. gcloud CLI를 설치하고 로그인한다.

   ```bash
   gcloud auth login
   gcloud auth application-default login
   ```

2. Terraform이 예산 리소스를 만들 결제 계정 ID를 확인한다.

   ```bash
   gcloud billing accounts list
   ```

3. 필요한 GCP API는 Terraform이 활성화한다(`compute`, `storage`, `iap`, `billingbudgets` 등). 실행 계정에 `serviceusage.services.enable` 권한이 없으면 먼저 수동으로 활성화한다.

   ```bash
   gcloud services enable compute.googleapis.com storage.googleapis.com iap.googleapis.com billingbudgets.googleapis.com
   ```

4. Terraform CLI(1.9 이상)를 설치하고, 예시 파일을 복사해 개인 값을 채운다.

   ```bash
   cp terraform.tfvars.example terraform.tfvars
   ```

   최소한 `project_id` 와 `billing_account` 를 채운다. 나머지 값은 예시의 기본값을 써도 된다. `terraform.tfvars` 는 Git에 커밋하지 않는다.

5. Terraform을 초기화한다.

   ```bash
   make init
   ```

6. 실행 계정 권한: 프로젝트 Owner가 아니면 최소한 `roles/serviceusage.serviceUsageAdmin`, `roles/compute.admin`, `roles/storage.admin`, `roles/iam.serviceAccountAdmin`, `roles/iam.serviceAccountUser`, `roles/iap.tunnelResourceAccessor`, `roles/compute.osAdminLogin`(`make down`·`logs` 의 sudo), 결제 계정의 `roles/billing.costsManager`(예산)가 필요하다. 예산 알림 메일은 결제 계정의 Billing Account Administrator·User 에게만 간다. 알림을 받으려면 운영자를 결제 계정 사용자로 추가한다.

## 사용법

가장 간단한 방법은 두 스크립트다.

```bash
./start.sh   # VM 생성·세이브 복원·서버 시작. 준비되면 Discord 로 Game ID 알림. 시작 8시간 뒤 자동 종료
./stop.sh    # 안전 종료·세이브 업로드·Discord 종료 알림 후 VM 삭제
```

존·머신 타입 우회는 make 변수로 넘긴다: `./start.sh ZONE=asia-northeast3-b`. 자동 종료 시간은 `terraform.tfvars` 의 `max_run_duration_seconds`(기본 28800 = 8시간)로 바꾼다.


| 명령 | 동작 |
| --- | --- |
| `make` 또는 `make help` | 사용 가능한 타깃을 출력한다. |
| `make init` | Terraform을 초기화하고 provider를 내려받는다. |
| `make plan` | `server_enabled=true` 기준 변경 계획을 확인한다(`PLAN_SERVER_ENABLED=false` 로 끈 상태 확인). |
| `make up` | `server_enabled=true` 로 Spot VM을 만들고 서버를 시작한다. |
| `make id` | GCS에 업로드된 Core Keeper Game ID를 출력한다. |
| `make logs` | IAP SSH로 접속해 `docker logs -f core-keeper` 를 실행한다. |
| `make ssh` | IAP SSH로 VM에 접속한다. |
| `make status` | Terraform output 전체를 출력한다. |
| `make down` | VM 안에서 안전 종료 스크립트를 먼저 실행한 뒤 `server_enabled=false` 로 VM과 디스크를 삭제한다. 안전 종료가 실패하면 경고를 출력하고, VM 삭제 시 GCE shutdown-script 가 한 번 더 업로드를 시도한다. |

`make up` 은 VM 생성이 끝나면 반환한다. 서버 초기화(Steam 다운로드, 세이브 복원)가 끝나고 `GameID.txt` 가 GCS에 올라오기까지 수 분이 걸릴 수 있으므로, `make id` 가 오류를 내면 잠시 후 다시 실행한다.

### Zone·머신 타입 우회

Spot 재고가 없거나 다른 사양이 필요하면 `ZONE` 과 `MACHINE_TYPE` 을 make 변수로 덮어쓴다. 값은 Terraform `-var` 로 전달된다.

```bash
make up ZONE=asia-northeast3-b
make up MACHINE_TYPE=e2-standard-2
make up ZONE=asia-northeast3-c MACHINE_TYPE=e2-standard-2
```

VM이 살아 있는 동안 `plan`, `up`, `down` 을 다시 실행할 때도 같은 `ZONE`/`MACHINE_TYPE` 을 넘긴다. 값을 바꾸면 VM 교체가 계획될 수 있다.

## 라이프사이클

1. `make up` → Spot VM 생성 → startup script 실행
   1. `docker.io`·`cron`·`jq`·`curl` 설치(이미 있으면 생략), docker 서비스 활성화. OS 는 Debian 13 이며 gcloud CLI 는 이미지에 기본 포함된다.
   2. `/data/core-keeper`(세이브)와 `/data/core-keeper-files`(서버 파일) 생성 후 `1000:1000` 소유권 부여
   3. 같은 이름의 기존 컨테이너(재부팅 시 자동 재기동된 것)를 먼저 정지·제거하고 로컬 `GameID.txt` 를 지운다. 이어서 `gs://<bucket>/save/` 에 객체가 있으면 `gcloud storage rsync -r` 로 복원. 복원에 실패하면 컨테이너와 백업 크론을 시작하지 않고 종료한다.
   4. 복원 성공 또는 첫 실행일 때만 마커 `/run/core-keeper/restored` 를 만든다. `/run` 은 tmpfs 라 재부팅하면 사라지므로, 이전 부팅의 마커로 부분 복원된 세이브가 업로드되지 않는다.
   5. 이전 회차의 `gs://<bucket>/GameID.txt` 를 삭제해 오래된 ID 노출을 막는다.
   6. `docker run` 으로 `escaping/core-keeper-dedicated` 를 시작한다. `SERVER_PORT` 는 넣지 않으므로 SDR 모드이며 인바운드 게임 포트가 필요 없다.
   7. `/usr/local/bin/core-keeper-backup.sh` 설치: 마커가 없으면 아무것도 하지 않고, `flock` 으로 중복 실행을 막은 뒤 `gcloud storage rsync -r /data/core-keeper gs://<bucket>/save` 를 수행한다. 삭제 플래그는 쓰지 않는다. 같은 주기로 `GameID.txt` 도 다시 올려 컨테이너 재시작으로 ID가 바뀌어도 `make id` 가 최신 값을 보여 준다.
   8. `/etc/cron.d/core-keeper-backup` 에 `backup_interval_minutes` 주기(기본 5분) root 크론 등록. 로그는 `/var/log/core-keeper-backup.log` 에 남는다.
   9. Discord webhook 을 Secret Manager 에서 한 번 읽어 `/run/core-keeper/discord-webhook`(0600, tmpfs)에 둔다. 플레이어 입퇴장 감시 서비스 `core-keeper-player-watch` 를 시작한다.
   10. `GameID.txt` 가 생성될 때까지 최대 30분 기다린 뒤 `gs://<bucket>/GameID.txt` 로 업로드하고 Discord 에 준비 알림을 보낸다. 시간이 지나면 경고만 남기고 넘어간다.
2. 운영 중: 크론이 세이브 디렉터리를 주기적으로 GCS에 증분 동기화한다. GCS 버킷은 오브젝트 버저닝과 30일 수명주기 규칙으로 이전 버전을 보관한다.
3. `make down` 또는 Spot 선점/`max_run_duration` 만료 → shutdown script 실행
   - 마커가 없으면 업로드하지 않고 종료한다. 복원 전 빈 세이브로 원격 데이터를 덮어쓰지 않기 위해서다.
   - `flock -w 5` 로 진행 중인 크론 백업과 직렬화한다. 5초 안에 잠금을 얻지 못해도 계속 진행한다.
   - `docker stop -t 15` 로 컨테이너를 정상 종료한다. 그래도 컨테이너가 실행 중이면 잘린 세이브를 올리지 않도록 업로드를 건너뛴다. 정지됐으면 `gcloud storage rsync -r /data/core-keeper gs://<bucket>/save` 로 최종 업로드한다.
   - 업로드 결과와 종료 사유를 Discord 로 1회 알린다(`make down` 과 VM 삭제로 두 번 실행돼도 알림은 한 번).
   - 여러 번 실행해도 안전하도록 작성했다.

## Discord 알림

webhook URL 은 Secret Manager 시크릿 `core-keeper-discord-webhook` 에 둔다. Git·Terraform state·VM 메타데이터에는 남지 않고, VM 서비스 계정은 이 시크릿 하나만 읽을 수 있다.

등록(최초 1회, URL 은 화면과 셸 기록에 남지 않음):

```zsh
gcloud services enable secretmanager.googleapis.com --project <project_id> && read -rs "URL?Discord webhook URL: " && echo && printf %s "$URL" | gcloud secrets create core-keeper-discord-webhook --project <project_id> --replication-policy=automatic --data-file=- ; unset URL
```

교체: 위 명령의 `gcloud secrets create ... --replication-policy=automatic` 부분을 `gcloud secrets versions add core-keeper-discord-webhook --project <project_id>` 로 바꾼다. 다음 `make up` 부터 적용된다. 알림을 끄려면 `discord_webhook_secret_id = ""` 로 둔다.

| 알림 | 시점 | 내용 |
| --- | --- | --- |
| 서버 준비 완료 | GameID 업로드 직후 | Game ID, 외부 IP, 시작 시각, 자동 종료 예정(KST), 최대 인원 |
| Game ID 변경 | 크론이 바뀐 GameID 를 발견 | 이전·새 Game ID |
| 플레이어 입장·퇴장 | 컨테이너 로그 | 이름, 현재 인원 |
| 서버 종료 | shutdown script | 사유(수동 종료 / Spot 선점 / 자동 종료(8시간 만료)), 가동 시간, 세이브 업로드 결과 |

플레이어 로그 형식(실측): 입장 `[userid:N] player NAME connected islocalplayer=False`, 퇴장 `Disconnected from userid:N with reason App_Min`.

## OS 이미지 선택

`debian-cloud/debian-13` 을 쓴다. 2026-12-03 기준 압축 이미지 크기는 Ubuntu 24.04 66.8GB, Ubuntu Minimal 24.04 56.1GB, Debian 13 36.6GB, COS 33.3GB 다. Debian 13 은 gcloud CLI 가 apt 패키지로 기본 포함돼 snap 경로 문제가 없고 GCP 지원은 2030-06 까지다. COS 는 더 가볍지만 gcloud CLI 와 cron 이 없어 백업을 다시 구현해야 하므로 제외했다.

## Spot 종료 예산 정정

GCP Spot은 선점 통지 후 별도 대기 없이(기본) 종료를 시작하며, shutdown script가 사용할 수 있는 시간은 **최대 30초**다. PRD의 "선점 30초 전에 종료 신호" 표현은 이 동작으로 정정한다(`docs/memory/external-specs.md` §5.3).

따라서 shutdown script의 예산은 `docker stop` 최대 15초 + 잠금 대기 최대 5초 + 최종 `rsync` 나머지 약 10초로 잡았다. 30초를 넘기면 GCP가 스크립트를 강제 종료할 수 있으므로, 데이터 손실 범위를 줄이는 주 수단은 5분 주기 크론 백업이다.

## 첫 apply에서 400 오류가 날 때

PRD의 `SPOT` + `preemptible = true` + `max_run_duration` 조합은 공식 문서에서 조합 단위로 확인되지 않았다(`docs/memory/external-specs.md` §2.4). 첫 `make up` 에서 `googleapi: Error 400` 이 나면 `main.tf` 의 `preemptible = true` 를 제거하고 `provisioning_model = "SPOT"` 만 남긴 뒤 다시 실행한다.

```hcl
scheduling {
  provisioning_model          = "SPOT"
  automatic_restart           = false
  on_host_maintenance         = "TERMINATE"
  instance_termination_action = "DELETE"
  max_run_duration {
    seconds = 28800
  }
}
```

## 검증 시나리오 (PRD 6장 Phase 3)

1. `make up` 으로 VM을 만들고, `make status` 로 `external_ip`/`server_running` 을 확인한다.
2. `make id` 로 Game ID를 얻어 게임에 접속하고 월드를 변경한다.
3. `make logs` 로 서버 로그를 확인한다.
4. `make down` 을 실행한다. VM 안의 안전 종료 스크립트가 먼저 돌고, 이어서 VM과 디스크가 삭제된다.
5. GCS에 세이브가 반영됐는지 확인한다.

   ```bash
   gcloud storage ls -l "gs://$(terraform output -raw bucket_name)/save/"
   ```

6. `make up` 으로 다시 켜고 접속해 월드 데이터가 복원됐는지 확인한다.

## 문제 확인

- startup script 로그: `make ssh` 후 `sudo journalctl -u google-startup-scripts.service`
- shutdown script 로그: `make ssh` 후 `sudo journalctl -u google-shutdown-scripts.service`
- 백업 로그: `make ssh` 후 `sudo tail -n 100 /var/log/core-keeper-backup.log`
- 게임 컨테이너 상태: `make ssh` 후 `sudo docker ps -a`
- `make id` 가 계속 오류를 내면 컨테이너가 Steam에서 게임을 내려받는 중일 수 있다. `make logs` 로 진행 상황을 확인한다.

## Terraform state

state 는 로컬 `terraform.tfstate` 에 저장된다(원격 backend 없음). 이 파일을 잃으면 버킷·서비스 계정·방화벽 이름이 고정이라 다음 `apply` 가 `already exists` 로 실패하므로 `terraform import` 로 다시 연결해야 한다. 여러 머신에서 운영하려면 별도 GCS backend 를 구성한다. state 에는 렌더된 startup script(`game_id` 포함)가 평문으로 들어간다.

## 참고

- 영구 리소스(GCS 버킷, 서비스 계정, 방화벽 규칙, 예산)는 `make down` 후에도 남는다. VM과 부트 디스크만 삭제된다.
- SSH는 IAP 대역(`35.235.240.0/20`)에서만 허용되며, 외부에 22번 포트를 열지 않는다.
- 세이브 객체 경로는 `gs://<bucket>/save/`, Game ID는 `gs://<bucket>/GameID.txt` 다.
- 고정 Game ID를 쓰려면 `terraform.tfvars` 의 `game_id` 에 15~28자 영숫자를 넣는다. 비우면 서버가 시작할 때 새로 만든다.
