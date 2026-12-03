# 외부 공식 스펙 조사: Core Keeper 전용 서버 + GCP Spot Terraform

## 0. 목적과 적용 범위

`docs/core_keeper_gcp_prd.md`의 Terraform 구현(`versions.tf`, `main.tf`, `scripts/startup.sh.tftpl`, `scripts/shutdown.sh.tftpl`)에 필요한 **외부 제품 계약**만 기록한다. 프로젝트 코드·스크립트는 이 문서의 범위가 아니다.

- 확인 시각: **2026-12-03**
- 기준 버전: `escaping/core-keeper-dedicated:latest`(2026-02-27 푸시, `v2.8.1`과 동일 digest), `hashicorp/google` **8.12.0**(2026-11-17 릴리스)
- 로컬 Terraform: 1.17.3(프로젝트 전제). 이 문서는 Terraform core 최소 버전을 별도로 확인하지 않았다.
- 문서에 없는 동작은 "미확인"으로 표시했다. §7 참조.

---

## 1. Core Keeper 전용 서버 Docker 이미지

출처: <https://github.com/escapingnetwork/core-keeper-dedicated> (README), 확인 2026-12-03.

### 1.1 이미지와 아키텍처

| 항목 | 값 | 근거 |
| --- | --- | --- |
| 이미지 | `escaping/core-keeper-dedicated:latest` | README "How to run" |
| 태그 상태 | `latest`, `v2.8.1`, `v2.8`이 동일 digest `sha256:87fa7925…` | Docker Hub tags API <https://hub.docker.com/v2/repositories/escaping/core-keeper-dedicated/tags> |
| 최종 푸시 | 2026-02-27T16:49Z | 위 API |
| 플랫폼 | `linux/amd64`, `linux/arm64` 매니페스트 존재 | 위 API, amd64 digest `sha256:f9de8202…` |
| x86_64 | 지원. amd64는 `cm2network/steamcmd:root` 기반 네이티브 실행 | [Dockerfile](https://raw.githubusercontent.com/escapingnetwork/core-keeper-dedicated/main/Dockerfile) |
| ARM | Box64 에뮬레이션(`ARM64_DEVICE`), x86_64와 무관 | README, Dockerfile |

중요: 이미지는 코어 키퍼 본체를 포함하지 않는다. 컨테이너 시작 시 SteamCMD(또는 DepotDownloader)로 Steam app `1007`과 전용 서버 도구 `1963720`을 `validate` 설치한다([scripts/setup.sh](https://raw.githubusercontent.com/escapingnetwork/core-keeper-dedicated/main/scripts/setup.sh)). 따라서 **이미지 태그가 게임 빌드를 고정하지 않는다**. 재기동 시 게임 버전이 바뀔 수 있고, 시작에 Steam egress와 시간이 필요하다.

### 1.2 볼륨과 경로

| 용도 | 컨테이너 경로 | 마운트 권장 | 근거 |
| --- | --- | --- | --- |
| 서버 데이터(월드 세이브·설정) | `/home/steam/core-keeper-data` | 필수(재시작 간 유지) | README "Volumes", Dockerfile `STEAMAPPDATADIR` |
| 서버 파일(실행 파일·로그·GameID) | `/home/steam/core-keeper-dedicated` | 선택. 단 GameID·로그를 쓰려면 필요 | README "Volumes", Dockerfile `STEAMAPPDIR` |

- 세이브 위치는 실행 인자 `-datapath`로 결정되며 기본값이 `DATA_PATH`=`/home/steam/core-keeper-data`다([compile-parameters.sh](https://raw.githubusercontent.com/escapingnetwork/core-keeper-dedicated/main/scripts/compile-parameters.sh), Dockerfile `ENV DATA_PATH`).
- `GameID.txt`는 **실행 파일 옆**, 즉 `/home/steam/core-keeper-dedicated/GameID.txt`에 생성된다(README "A `GameID.txt` file will be created next to the executable").
- 서버 시작 시 기존 `GameID.txt`와 `GameInfo.txt`를 삭제한 뒤 새로 만든다([launch.sh](https://raw.githubusercontent.com/escapingnetwork/core-keeper-dedicated/main/scripts/launch.sh)). 이전에 업로드한 GCS 사본은 재기동 직후 **stale**일 수 있으므로 새 파일 생성 후 업로드해야 한다.
- 두 디렉터리 모두 쓰기 가능해야 하며, 아니면 컨테이너가 종료된다([entry.sh](https://raw.githubusercontent.com/escapingnetwork/core-keeper-dedicated/main/scripts/entry.sh) `-w` 검사).

### 1.3 주요 환경변수

출처: README "Configuration" 표, Dockerfile 기본값, 확인 2026-12-03.

| 변수 | 기본값 | 계약 |
| --- | --- | --- |
| `WORLD_INDEX` | `0` | 사용할 월드 인덱스 |
| `WORLD_NAME` | `"Core Keeper Server"` | 서버/월드 이름 |
| `MAX_PLAYERS` | `10` | 최대 접속 인원 |
| `GAME_ID` | `""` | 15~28자 영숫자. 비었거나 형식이 틀리면 시작 시 새 ID 생성 |
| `WORLD_MODE` | `0` | Normal(0), Hard(1), Creative(2), Casual(4) |
| `DATA_PATH` | `/home/steam/core-keeper-data` | `-datapath`로 전달 |
| `PUID` / `PGID` | `1000` / `1000` | 컨테이너 내 파일 소유 UID/GID |
| `SERVER_PORT` | 없음 | **설정하면 Direct Connect 모드로 전환**. 비우면 SDR |
| `PASSWORD` | 없음 | Direct Connect 비밀번호(최대 28자) |
| `SEASON` | 없음 | 설정 시 실제 날짜 시즌을 덮어쓴다. 비워 둘 것 |

`WORLD_SEED`, `ACTIVATE_CONTENT`, `ACTIVATE_ALL_CONTENT`, Discord 알림, 모드 관련 변수도 있으나 이 프로젝트는 사용하지 않는다.

### 1.4 네트워크 모드와 포트

출처: README "Network Mode", 확인 2026-12-03.

- 기본은 **SDR(Steam Datagram Relay)**. 서버가 Steam 릴레이로 통신하므로 **인바운드 포트 개방이 필요 없다**. 아웃바운드 Steam 연결만 허용되면 된다.
- `SERVER_PORT`를 설정하면 **Direct Connect**로 바뀌고, 해당 UDP 포트를 방화벽·라우터에서 열고 `-p $SERVER_PORT:$SERVER_PORT/udp`로 매핑해야 한다(compose 예제의 주석 처리된 ports 항목).
- 따라서 PRD의 "게임 포트 인바운드 불필요" 전제는 `SERVER_PORT`를 비우는 구성에서만 성립한다.
- 컨테이너 자체는 외부 IP가 필요한 egress를 위해 GCE ephemeral external IP(`access_config {}`)를 전제로 한다.

### 1.5 실행 사용자 UID/GID

출처: entry.sh, Dockerfile, 확인 2026-12-03.

- 컨테이너는 root로 시작해 `usermod -o -u $PUID`, `groupmod -o -g $PGID` 후 `chown -R steam:steam /home/steam`을 수행하고 `gosu steam`으로 서버를 실행한다.
- `PUID=0` 또는 `PGID=0`이면 **root 실행 금지**로 즉시 종료한다.
- 부팅 시 마운트 디렉터리 소유권이 `PUID:PGID`(기본 1000:1000)로 바뀐다. startup/shutdown 스크립트는 root로 실행되므로 파일 접근에는 문제가 없다. 별도 사용자로 백업·복원할 때만 UID 일치를 확인한다.

### 1.6 Graceful stop 동작

출처: README compose 예제, Dockerfile, launch.sh, PR #46/#47, 확인 2026-12-03.

- Entrypoint는 `tini --`이고 CMD는 `bash scripts/entry.sh`다(Dockerfile). tini가 PID 1로 시그널을 전달한다.
- `launch.sh`는 서버를 백그라운드로 띄우고 `trap kill_corekeeperserver EXIT`에서 서버 PID에 `kill`(SIGTERM) 후 `wait`하고, Xvfb도 종료·대기한다.
- PR #47("Propagate signals to launch.sh and fully await shutdown", 2024-09-04 merge)로 Docker 정지 시그널이 게임 실행 파일까지 전달되고 종료를 기다리도록 수정되었다. 같은 PR 설명에 "종료 시 진행 손실이 있었고 Xvfb 종료를 wait로 지연해 해결"이라고 기록되어 있다.
- upstream compose는 `stop_grace_period: 2m`을 지정한다. `docker run`에서는 동등하게 `--stop-timeout`을 준다(값 미지정 시 Docker 기본값).
- Spot은 정지 예산이 최대 30초이므로(§5.3) upstream의 2분을 그대로 쓸 수 없다. PRD의 `docker stop -t 15`는 30초 예산 안에서 최종 동기화 시간을 남기는 선택이며, 문서상 보장된 값이 아니라 튜닝값이다.

### 1.7 최소 실행 예 (문서 기반)

```yaml
services:
  core-keeper:
    image: escaping/core-keeper-dedicated:latest
    container_name: core-keeper-dedicated
    restart: unless-stopped
    stop_grace_period: 2m          # Spot에서는 30초 예산에 맞춰 축소 필요
    volumes:
      - /data/core-keeper-files:/home/steam/core-keeper-dedicated
      - /data/core-keeper:/home/steam/core-keeper-data
    environment:
      WORLD_INDEX: "0"
      WORLD_NAME: "Core Keeper Server"
      MAX_PLAYERS: "5"
    # SERVER_PORT를 넣지 않으면 SDR 모드 → 인바운드 포트 불필요
```

출처: README docker run/compose 예제, 확인 2026-12-03. `ports`는 Direct Connect일 때만 필요하다.

같은 볼륨을 docker run으로 쓸 때(README 예제 형식):

```bash
docker run -d --name core-keeper-dedicated \
  -e WORLD_NAME="Core Keeper Server" -e MAX_PLAYERS=5 \
  -v /data/core-keeper:/home/steam/core-keeper-data \
  -v /data/core-keeper-files:/home/steam/core-keeper-dedicated \
  escaping/core-keeper-dedicated:latest
```

정지 대기 시간은 `--stop-timeout`(compose의 `stop_grace_period`에 해당)으로 조정한다.

---

## 2. Terraform google provider와 `google_compute_instance.scheduling`

출처: provider 8.12.0 문서 [compute_instance](https://github.com/hashicorp/terraform-provider-google/blob/v8.12.0/website/docs/r/compute_instance.html.markdown), [릴리스 v8.12.0](https://github.com/hashicorp/terraform-provider-google/releases/tag/v8.12.0), 확인 2026-12-03.

### 2.1 최신 안정 버전

- GA provider `hashicorp/google` 최신 안정: **8.12.0** (2026-11-17 게시, prerelease 아님). GitHub `releases/latest` 응답 기준.
- 저장소 정책상 주 1회 minor 릴리스, 연 1회 major 릴리스. 버전 고정은 `~> 8.12` 형태를 권장하나 이는 문서 계약이 아닌 운영 권장이다.
- `google-beta`는 이 절의 6개 필드에 필요 없다(아래 표).

### 2.2 필드별 GA/Beta 지원

GA provider 8.12.0 문서에 Beta 표기가 없는 필드는 `google` provider로 사용할 수 있다.

| 필드 | 허용값·의미 | GA 여부 |
| --- | --- | --- |
| `provisioning_model` | `STANDARD`, `SPOT`, `FLEX_START`, `RESERVATION_BOUND` | GA |
| `preemptible` | `true`/`false`, 기본 `false`. `true`면 `automatic_restart=false` 필수 | GA |
| `automatic_restart` | 기본 `true`. Compute Engine이 종료시킨 경우 재시작 여부 | GA |
| `on_host_maintenance` | `MIGRATE` 또는 `TERMINATE` | GA |
| `instance_termination_action` | `STOP` 또는 `DELETE` | GA |
| `max_run_duration` | `seconds` 필수, `nanos` 선택 | GA |

- SPOT일 때 provider 문서는 `preemptible = true`, `automatic_restart = false`를 권장한다. Spot은 live migration과 host event 자동 재시작을 지원하지 않으므로 `on_host_maintenance = "TERMINATE"`가 필요하다(Spot 제한: "can't live migrate", "can't be set to automatically restart").
- Beta 전용으로 표기된 인접 필드: `graceful_shutdown`, `skip_guest_os_shutdown`, `maintenance_interval`. 이 프로젝트는 사용하지 않는다.
- `preemption_notice_duration`은 8.12.0 GA 문서에 Beta 표기가 없어 GA로 판단했으나, 이번 계약의 필수 항목은 아니다(§5.3 참고).

### 2.3 `max_run_duration` 제약

출처: [Limit the run time of a VM](https://cloud.google.com/compute/docs/instances/limit-vm-runtime), 확인 2026-12-03.

- 최소 **30초**, 최대 **120일**.
- 종료 동작은 `STOP` 또는 `DELETE`만 가능(자동 suspend 불가).
- 시간 도달 후 실제 종료 시작까지 **최대 30초 더 걸릴 수 있다**.
- **legacy preemptible VM에는 사용할 수 없다.** 대신 Spot VM과 함께 쓰라고 명시되어 있다.
- Local SSD가 있고 `STOP`이면 `on_instance_stop_action.discard_local_ssd = true`가 필요하다. 이 프로젝트는 Local SSD가 없어 해당 없음.
- `DELETE` 조합은 공식 예제와 REST 스키마에서 모두 지원된다. Spot에서 `instance_termination_action`을 생략하면 기본값은 `STOP`이다.
- `max_run_duration`으로 삭제되면 operation type은 `compute.instances.deferredDelete`다.

### 2.4 PRD 설정의 유효성

PRD의 조합은 문서상 허용된다.

```hcl
scheduling {
  provisioning_model          = "SPOT"
  preemptible                 = true
  automatic_restart           = false
  on_host_maintenance         = "TERMINATE"
  instance_termination_action = "DELETE"
  max_run_duration { seconds = 43200 } # 12시간, 30s~120d 범위
}
```

주의: `preemptible = true`는 문서상 "legacy preemptible"과 이름이 같지만, provider 문서는 `provisioning_model = "SPOT"`과 함께 `preemptible = true`를 쓰도록 안내한다. 다만 **SPOT + `preemptible=true` + `max_run_duration` 조합만 콕 집어 허용/거부를 명시한 공식 문서는 확인하지 못했다**(§7). 첫 `terraform apply`에서 400 오류가 나면 `preemptible`을 제거하고 `provisioning_model`만 남기는 대안을 검토한다.

부팅 디스크 `auto_delete` 기본값은 `true`다(provider 문서). PRD의 "VM 삭제 시 디스크 자동 삭제" 전제와 일치한다.

---

## 3. `google_billing_budget`

출처: provider 8.12.0 문서 [billing_budget](https://github.com/hashicorp/terraform-provider-google/blob/v8.12.0/website/docs/r/billing_budget.html.markdown), [Budgets and budget alerts](https://cloud.google.com/billing/docs/how-to/budgets), 확인 2026-12-03.

### 3.1 필수·선택 인자

| 인자 | 필수 | 계약 |
| --- | --- | --- |
| `billing_account` | **필수** | 예산을 설정할 빌링 계정 ID |
| `amount` | **필수** | `specified_amount` 또는 `last_period_amount` 중 하나 |
| `amount.specified_amount.currency_code` | 선택 | 빌링 계정 통화와 일치해야 함 |
| `amount.specified_amount.units` | 선택 | 통화의 정수 단위(USD면 1 unit = 1달러) |
| `amount.specified_amount.nanos` | 선택 | 10^-9 단위, -999,999,999~999,999,999 |
| `budget_filter` | 선택 | 생략 시 빌링 계정 전체 사용량 |
| `budget_filter.projects` | 선택 | **`projects/{project_number}`** 형식(프로젝트 ID 아님) |
| `threshold_rules` | 선택 | 이메일 알림을 받으려면 필요. `threshold_percent` 필수 |
| `threshold_rules.threshold_percent` | 필수(블록 사용 시) | 1.0 기준 백분율. 0.5 = 50% |
| `threshold_rules.spend_basis` | 선택 | `CURRENT_SPEND`(기본) 또는 `FORECASTED_SPEND` |

`budget_filter`와 `threshold_rules`는 스키마상 선택이지만, 프로젝트 범위 예산과 알림을 원하면 각각 지정해야 한다. PRD의 50/90/100%는 콘솔 기본값과 같은 값이며, `threshold_percent = 0.5 / 0.9 / 1.0`으로 쓴다.

### 3.2 알림 기본 동작

- 알림은 임계값을 **초과**했을 때 발송된다.
- 기본 수신자는 해당 빌링 계정의 **Billing Account Administrators와 Billing Account Users**다.
- `all_updates_rule.disable_default_iam_recipients = true`로 기본 수신자를 끌 수 있다.
- 단일 프로젝트 예산이면 `all_updates_rule.enable_project_level_recipients = true`로 해당 프로젝트 Owner에게도 보낼 수 있다.
- 알림 전용 예산은 **지출을 자동으로 차단하지 않는다**. 첫 알림은 생성 후 수 시간 걸릴 수 있고, 사용량 보고에도 지연이 있다.
- Cloud Monitoring 채널을 최대 5개까지 연결할 수 있다.

### 3.3 API 사용 시 `user_project_override` / `billing_project`

provider 문서의 경고(원문 요지):

> User ADC로 이 리소스를 쓰면 `billing_project`를 지정하고 provider에서 `user_project_override = true`를 설정해야 한다. 그렇지 않으면 Billing Budgets API가 **403**을 반환한다. 해당 `billing_project`에 `serviceusage.services.use` 권한이 필요하다.

- 즉 **로컬에서 `gcloud auth application-default login`(사용자 ADC)으로 실행하면 두 설정이 필수**다.
- provider reference: `user_project_override` 기본값 `false`. `true`면 대부분의 리소스가 리소스 프로젝트를 quota project로 보내고, 아니면 `billing_project`를 supply해야 한다. gcloud에서 온 자격증명은 Google 소유 프로젝트에 연결되므로 `true` 권장([provider_reference](https://github.com/hashicorp/terraform-provider-google/blob/v8.12.0/website/docs/guides/provider_reference.html.markdown)).
- 서비스 계정 키/VM 서비스 계정으로 실행할 때도 403이 나는지에 대한 공식 문장은 확인하지 못했다(§7). 운영에서는 `user_project_override = true` + `billing_project = var.project_id`를 두는 편이 안전하다.
- `billingbudgets.googleapis.com` API가 활성화되어 있어야 한다(PRD Phase 1과 일치).

---

## 4. `google_project_service`

출처: provider 8.12.0 문서 [google_project_service](https://github.com/hashicorp/terraform-provider-google/blob/v8.12.0/website/docs/r/google_project_service.html.markdown), [user guide](https://github.com/hashicorp/terraform-provider-google/blob/v8.12.0/website/docs/guides/google_project_service.html.markdown), 확인 2026-12-03.

- `disable_on_destroy` 계약: `true`면 destroy 시 서비스 비활성화, **`false` 또는 미설정이면 서비스는 활성 상태로 남는다**.
- provider 문서 권장: "It should generally only be `true` in configurations that manage the `google_project` resource itself."
- 이 프로젝트는 `google_project`를 관리하지 않으므로 `compute`, `storage`, `iap`, `billingbudgets` 모두 **`disable_on_destroy = false`(명시) 또는 미설정**이 권장값이다. `terraform destroy`가 다른 리소스의 API를 끄는 사고를 막는다.
- API 활성화는 eventual consistency다. 활성화 직후 같은 apply에서 해당 API 리소스를 만들면 `403 ... API has not been used ... or it is disabled`가 날 수 있다. `depends_on`으로 순서를 잡아도 완전히 보장되지 않으며, 필요하면 `time_sleep`을 둔다.
- `for_each = toset([...])`로 여러 서비스를 한 리소스 블록에서 활성화할 수 있고, provider가 요청을 배칭한다.

---

## 5. 부트 이미지와 GCE shutdown script

> 2026-12-03 실배포 후 `debian-cloud/debian-13` 으로 전환. Ubuntu 24.04 는 gcloud 가 snap(`/snap/bin`)이라 cron PATH 에서 `gcloud: command not found`(exit 127)가 났다. 압축 이미지 크기(`gcloud compute images describe-from-family`, archiveSizeBytes): Ubuntu 24.04 66.8GB, Ubuntu Minimal 56.1GB, Debian 13 36.6GB, COS 33.3GB. os-details 표: Debian 13 gcloud CLI 설치됨 Yes, EOS 2030-06-30. COS 는 gcloud CLI 설치됨 No. 아래 5.1 은 최초 조사 기록이다.

### 5.1 이미지 패밀리

출처: [Operating system details](https://cloud.google.com/compute/docs/images/os-details) Ubuntu 표, 확인 2026-12-03.

| 항목 | 값 |
| --- | --- |
| 프로젝트 | `ubuntu-os-cloud` |
| x86_64 패밀리 | **`ubuntu-2404-lts-amd64`** (정확) |
| Arm 패밀리 | `ubuntu-2404-lts-arm64` |
| 상태 | GA, EOS 2029-06(ESM 2034-04) |
| Guest environment | 설치됨 |
| **gcloud CLI** | **설치됨 (Yes)** |
| OS Login | 지원 |

- 이미지 참조는 `ubuntu-os-cloud/ubuntu-2404-lts-amd64`(패밀리)로 쓰면 최신 비-deprecated 이미지가 선택된다. provider `initialize_params.image`는 `{project}/{family}` 형식을 지원한다.
- gcloud CLI가 기본 포함되어 `gcloud storage rsync`를 부팅 직후 바로 쓸 수 있다(VM에 연결된 서비스 계정 자격증명 사용). 이미지에 포함된 CLI 버전 번호는 미확인(§7).
- Docker는 기본 포함이 아니므로 startup script에서 설치해야 한다(PRD와 일치).

### 5.2 shutdown script 실행 계약

출처: [Shutdown scripts](https://cloud.google.com/compute/docs/shutdownscript), 확인 2026-12-03.

- Linux에서는 **root**로 실행된다.
- 실행 시점: 사용자 stop/reboot/delete, Compute Engine의 programmed stop/delete, Spot preemption.
- best-effort다. 인스턴스가 `TERMINATED`가 될 때까지 끝나지 않으면 Compute Engine이 스크립트를 **강제 종료**하며, 데이터 손실 가능성이 있다고 명시되어 있다.
- 출력 확인: `sudo journalctl -u google-shutdown-scripts.service`.
- metadata 값 크기 제한은 256KB다. 초과하면 GCS의 스크립트를 참조해야 한다.
- graceful shutdown이 켜져 있으면 metadata의 shutdown script는 **graceful shutdown이 끝난 뒤** 실행된다. 선점 시점에 바로 백업하려면 watcher 패턴이 필요하다(문서에 예제 있음).
- `max_run_duration`에 의한 자동 삭제는 `compute.instances.deferredDelete`로 기록되는 programmed delete이므로 같은 실행 시점 범주에 든다.

### 5.3 Spot 선점 시 시간 예산

출처: [Spot VMs](https://cloud.google.com/compute/docs/instances/spot), 확인 2026-12-03.

정확한 순서는 다음과 같다.

1. Compute Engine이 metadata `preempted=TRUE`를 설정한다.
2. **preemption notice duration** 동안 대기한다. 기본값은 **0초**, 선택 가능한 값은 **120초**다.
3. ACPI G2 Soft Off 신호와 함께 shutdown period가 시작되고, 이때 shutdown script가 실행된다. **Spot의 shutdown period는 best effort로 최대 30초**다.
4. 30초 안에 멈추지 않으면 ACPI G3 Mechanical Off(강제 전원 차단)가 온다.
5. `instance_termination_action`에 따라 STOP 또는 DELETE.

따라서 PRD의 "선점 30초 전에 종료 신호"는 정확하지 않다. 실제로는 **통지 후 대기 없이(기본) 종료가 시작되고, shutdown script가 쓸 수 있는 시간이 최대 30초**다. 30초를 늘리려면 `preemption_notice_duration { seconds = 120 }`을 설정해 백업을 워크로드 쪽에서 먼저 수행해야 한다(이 필드는 GA provider 문서에 Beta 표기가 없다).

---

## 6. 이 프로젝트에 적용할 때

| 항목 | 적용값 | 근거 |
| --- | --- | --- |
| 세이브 볼륨 | 호스트 `/data/core-keeper` → `/home/steam/core-keeper-data` | §1.2 |
| 서버 파일 볼륨 | 호스트 `/data/core-keeper-files` → `/home/steam/core-keeper-dedicated` | §1.2 |
| GameID 경로 | `/data/core-keeper-files/GameID.txt` | §1.2 |
| GCS 복원/백업 | `gcloud storage rsync -r` 대상은 세이브 볼륨(`/data/core-keeper`) | §1.2, PRD FR-02/03 |
| GameID 업로드 | 컨테이너 시작 시 파일이 삭제되므로 **새로 생성된 뒤** 업로드 | §1.2 |
| 네트워크 | `SERVER_PORT`를 비워 SDR 유지, 게임 포트 인바운드 규칙 없음 | §1.4 |
| 이미지 | `escaping/core-keeper-dedicated:latest`(amd64) | §1.1 |
| UID/GID | 기본 1000:1000. startup/shutdown은 root로 실행 | §1.5 |
| 정지 | `docker stop -t 15` 후 최종 rsync. Spot 30초 예산 안에서 동작하도록 유지 | §1.6, §5.3 |
| provider | `hashicorp/google` 8.12.0 계열, `google-beta` 불필요 | §2.1 |
| Spot scheduling | `SPOT` + `preemptible=true` + `automatic_restart=false` + `TERMINATE` + `DELETE` + `max_run_duration 43200` | §2.4 |
| 예산 | `billing_account` + `amount.specified_amount` + `budget_filter.projects=["projects/<number>"]` + threshold 0.5/0.9/1.0 | §3.1 |
| 로컬 ADC | `user_project_override = true`, `billing_project = var.project_id` | §3.3 |
| API | `compute`, `storage`, `iap`, `billingbudgets`를 `disable_on_destroy=false`로 활성화 | §4 |
| 이미지 패밀리 | `debian-cloud/debian-13` (Ubuntu 에서 전환) | §5 |

주의사항:

- 컨테이너 시작마다 Steam에서 게임을 재검증하므로, GCS 복원 → 컨테이너 기동 → `GameID.txt` 생성까지 수 분이 걸릴 수 있다. startup script의 GameID 업로드는 **파일 등장 대기(타임아웃 포함)** 후 수행해야 한다.
- `MAX_PLAYERS` 기본값은 10이다. 5인 서버는 `MAX_PLAYERS=5`를 명시한다.
- 고정 Game ID가 필요하면 `GAME_ID`를 15~28자 영숫자로 설정한다. 비우면 시작 시 새 ID가 생성된다.
- 이미지가 게임 빌드를 고정하지 않으므로 재기동 시 게임 빌드가 달라질 수 있다. 세이브 백업은 컨테이너 정지 후 수행하는 편이 안전하다.
- `GameID.txt`는 서버 파일 볼륨에 있으므로 이 볼륨을 마운트하지 않으면 GCS 업로드 경로가 사라진다.
- Spot 30초 예산에는 컨테이너 정지 + `gcloud storage rsync`가 모두 들어가야 한다. 5분 주기 백업(FR-03)이 최악 손실 범위를 줄이는 주 수단이다.

---

## 7. 미확인·확인 실패 항목

| 항목 | 상태 | 비고 |
| --- | --- | --- |
| `SPOT` + `preemptible=true` + `max_run_duration` 조합의 API 검증 통과 여부 | **미확인** | 공식 문서는 legacy preemptible에 시간 제한 불가만 명시. 첫 apply에서 확인 필요 |
| Core Keeper 서버가 SIGTERM 수신 시 자체적으로 세이브를 완료하는지 | **미확인** | 이미지 스크립트는 SIGTERM 후 wait까지만 보장. 게임 내부 저장 동작은 비공개 |
| `-datapath` 내부의 정확한 세이브 파일 레이아웃 | **미확인** | README는 디렉터리 역할만 설명 |
| Ubuntu 24.04 GCE 이미지에 포함된 gcloud CLI 버전 | **미확인** | "설치됨"만 공식 표로 확인 |
| Terraform 1.17.3과 provider 8.12.0의 최소 core 버전 계약 | **미확인** | provider 문서에 최소 core 버전 명시 없음 |
| Docker 기본 stop 타임아웃 값 | **미확인** | upstream은 `stop_grace_period: 2m`만 제시 |
| shutdown script가 `max_run_duration` 자동 삭제에서 실제로 실행되는지 | **부분 확인** | programmed delete 범주에 포함된다는 문서만 확인. 해당 조합 전용 문장은 없음 |

---

## 8. 출처 목록

| # | URL | 확인 |
| --- | --- | --- |
| 1 | https://github.com/escapingnetwork/core-keeper-dedicated | 2026-12-03 |
| 2 | https://raw.githubusercontent.com/escapingnetwork/core-keeper-dedicated/main/Dockerfile | 2026-12-03 |
| 3 | https://raw.githubusercontent.com/escapingnetwork/core-keeper-dedicated/main/scripts/entry.sh | 2026-12-03 |
| 4 | https://raw.githubusercontent.com/escapingnetwork/core-keeper-dedicated/main/scripts/setup.sh | 2026-12-03 |
| 5 | https://raw.githubusercontent.com/escapingnetwork/core-keeper-dedicated/main/scripts/launch.sh | 2026-12-03 |
| 6 | https://raw.githubusercontent.com/escapingnetwork/core-keeper-dedicated/main/scripts/compile-parameters.sh | 2026-12-03 |
| 7 | https://raw.githubusercontent.com/escapingnetwork/core-keeper-dedicated/main/docker-compose-example/docker-compose.yml | 2026-12-03 |
| 8 | https://hub.docker.com/v2/repositories/escaping/core-keeper-dedicated/tags | 2026-12-03 |
| 9 | https://github.com/escapingnetwork/core-keeper-dedicated/pull/47 | 2026-12-03 |
| 10 | https://github.com/hashicorp/terraform-provider-google/blob/v8.12.0/website/docs/r/compute_instance.html.markdown | 2026-12-03 |
| 11 | https://github.com/hashicorp/terraform-provider-google/releases/tag/v8.12.0 | 2026-12-03 |
| 12 | https://github.com/hashicorp/terraform-provider-google/blob/v8.12.0/website/docs/r/billing_budget.html.markdown | 2026-12-03 |
| 13 | https://github.com/hashicorp/terraform-provider-google/blob/v8.12.0/website/docs/r/google_project_service.html.markdown | 2026-12-03 |
| 14 | https://github.com/hashicorp/terraform-provider-google/blob/v8.12.0/website/docs/guides/provider_reference.html.markdown | 2026-12-03 |
| 15 | https://github.com/hashicorp/terraform-provider-google/blob/v8.12.0/website/docs/guides/google_project_service.html.markdown | 2026-12-03 |
| 16 | https://cloud.google.com/compute/docs/instances/spot | 2026-12-03 |
| 17 | https://cloud.google.com/compute/docs/instances/limit-vm-runtime | 2026-12-03 |
| 18 | https://cloud.google.com/compute/docs/shutdownscript | 2026-12-03 |
| 19 | https://cloud.google.com/compute/docs/images/os-details | 2026-12-03 |
| 20 | https://cloud.google.com/billing/docs/how-to/budgets | 2026-12-03 |
