# PRD: GCP Spot VM 기반 Core Keeper 전용 서버 자동화 (Terraform)

## 1. 개요 및 목적

최대 5인의 플레이어가 바닐라(노모드) 환경에서 지연 없이 Core Keeper 멀티플레이를 즐길 수 있도록, **필요할 때만 즉시 생성하고 종료 시 리소스를 완전히 회수하는 온디맨드(On-Demand)형 GCP Spot VM 인프라**를 Terraform으로 구축한다.

* **핵심 목표:** 성능 저하 없는 x86_64 환경 제공, 세이브 데이터 유실 방지(GCS 영속화), 유휴 비용 최소화(월 2,000~3,500원 수준).
* **운영 방식:** Terraform 변수 스위치(`server_enabled`)를 통한 수동 On/Off 및 `Makefile` 단축 명령어 래핑.

---

## 2. 요구사항 정의

### 2.1 기능 요구사항 (Functional Requirements)

| ID | 항목 | 상세 내용 |
| :--- | :--- | :--- |
| **FR-01** | **수동 On/Off 제어** | `server_enabled` 변수(`true`/`false`) 변경만으로 컴퓨팅 리소스(Compute Engine VM, 부트 디스크)만 생성·삭제하고, 영구 리소스(GCS 버킷, Service Account, 방화벽 규칙)는 유지한다. |
| **FR-02** | **부팅 시 자동 복원** | VM 부팅 시 `metadata_startup_script`가 GCS 버킷에서 최신 세이브 데이터를 내려받은 뒤(`gcloud storage rsync`), Docker 기반 Core Keeper 전용 서버를 자동 기동한다. |
| **FR-03** | **주기적 백업** | 서버 가동 중 **5분 간격**으로 세이브 디렉터리를 GCS에 증분 동기화하여 스팟 선점(Preemption) 시 데이터 손실을 최소화한다. |
| **FR-04** | **안전 종료 및 업로드** | GCP 네이티브 `shutdown-script` 메타데이터를 활용해 종료 신호 수신 시 컨테이너를 Graceful Shutdown한 뒤 GCS에 최종 업로드한다. |
| **FR-05** | **인프라 레벨 자동 종료** | 사용자가 종료를 잊었을 때를 대비해 GCP `scheduling.max_run_duration`(기본 12시간)을 설정하여, 제한 시간 도달 시 인프라 레벨에서 VM과 디스크를 자동 삭제한다. |
| **FR-06** | **접속 정보 간편 조회** | 서버 기동 후 생성되는 Core Keeper `GameID.txt`를 GCS에 자동 업로드하여, 로컬 터미널에서 SSH 접속 없이도 즉시 Game ID를 확인할 수 있게 한다. |

### 2.2 비기능 요구사항 (Non-Functional Requirements)

* **아키텍처:** 공식 지원 및 안정성을 위해 반드시 **x86_64(amd64)** 머신 타입을 사용한다 (ARM/Tau T2A 제외).
* **성능:** 5인 동시 탐험 및 후반부 대형 맵에서도 틱 드랍이 없도록 기본 머신은 **`n2d-standard-2` (2 vCPU, 8GB RAM, AMD EPYC)**를 사용한다. (변수화를 통해 가성비형 `e2-standard-2` 등으로 전환 가능)
* **리전 및 존:** `asia-northeast3` (서울) 고정, 기본 존 `asia-northeast3-a` (스팟 재고 부족 시 변수로 `b`/`c` 존 즉시 전환 가능).
* **보안:**
  * 전용 Service Account를 생성하고, 해당 GCS 버킷에 대해서만 최소 권한(`roles/storage.objectAdmin`)을 부여한다.
  * 외부에 SSH(22) 포트를 개방하지 않고, **Google IAP(Identity-Aware Proxy)** 대역(`35.235.240.0/20`)만 허용하여 `gcloud compute ssh --tunnel-through-iap`로 안전하게 접근한다.
* **비용 통제:**
  * 고정 외부 IP(Static IP)를 예약하지 않고 임시 외부 IP(Ephemeral IP)를 사용한다. (Core Keeper는 Game ID 기반 접속 지원)
  * 부트 디스크는 `auto_delete = true`로 설정해 VM 삭제 시 유휴 스토리지 과금을 원천 차단한다.
  * Cloud Billing Budget(`google_billing_budget`)을 통해 월 예상 비용 초과(기본 $10) 시 알림을 발송한다.

---

## 3. 시스템 아키텍처 및 GCP 리소스 설계

### 3.1 영구 리소스 (Always On)
* **Cloud Storage Bucket (`google_storage_bucket`):**
  * Location: `asia-northeast3`, Storage Class: `STANDARD`
  * Uniform bucket-level access 활성화
  * Object Versioning 활성화 + Lifecycle Rule (30일 경과된 이전 버전 자동 삭제)
* **Service Account (`google_service_account`):**
  * VM에 연결할 전용 서비스 계정.
  * `google_storage_bucket_iam_member`로 전용 버킷에 `roles/storage.objectAdmin` 권한 부여.
* **VPC Firewall Rule (`google_compute_firewall`):**
  * IAP SSH 접속 허용: `source_ranges = ["35.235.240.0/20"]`, `tcp:22`, `target_tags = ["core-keeper"]`.
  * (Core Keeper는 Game ID 릴레이 방식을 사용하므로 별도의 인바운드 게임 포트 개방 불필요)
* **Billing Budget (`google_billing_budget`):**
  * 프로젝트 단위 월 $10 예산 설정 및 임계값(50%, 90%, 100%) 도달 시 알림 발송.

### 3.2 휘발성 리소스 (`count = var.server_enabled ? 1 : 0`)
* **Compute Engine Spot VM (`google_compute_instance`):**
  * Machine Type: `n2d-standard-2` (2 vCPU, 8GB RAM)
  * Image: `ubuntu-os-cloud/ubuntu-2404-lts-amd64`
  * Boot Disk: `pd-balanced` 20GB (`auto_delete = true`)
  * Scheduling:
    * `provisioning_model = "SPOT"`
    * `preemptible = true`
    * `automatic_restart = false`
    * `on_host_maintenance = "TERMINATE"`
    * `instance_termination_action = "DELETE"`
    * `max_run_duration { seconds = 43200 }` (12시간)
  * Network Interface: 기본 VPC + Ephemeral External IP (`access_config {}`)
  * Metadata: `startup-script` 및 `shutdown-script` 주입

---

## 4. 라이프사이클 워크플로우

1. **서버 시작 (`make up` → `terraform apply -var="server_enabled=true" -auto-approve`)**
   * 서울 리전에 Spot VM 프로비저닝 및 부팅.
   * `startup-script` 실행:
     1. Docker 설치 및 `/data/core-keeper` 디렉터리 생성.
     2. `gcloud storage rsync -r gs://<bucket>/save /data/core-keeper`로 최신 세이브 복원.
     3. `escaping/core-keeper-dedicated` (x86_64) 컨테이너 기동.
     4. `GameID.txt` 생성을 감지하여 `gs://<bucket>/GameID.txt`에 업로드.
     5. 5분 주기 Cron Job 등록 (`gcloud storage rsync -r /data/core-keeper gs://<bucket>/save`).
2. **운영 중**
   * `make id`: `gcloud storage cat gs://<bucket>/GameID.txt`로 접속 코드 즉시 출력.
   * `make logs`: IAP SSH를 통해 `docker logs -f core-keeper` 실시간 확인.
   * Cron Job이 5분마다 변경된 세이브 파일만 GCS로 증분 백업.
3. **서버 종료 (`make down` 또는 Spot 선점 / 12시간 만료)**
   * **수동 종료 (`make down`):** IAP SSH로 먼저 안전 종료 스크립트(컨테이너 정상 종료 + 최종 GCS 동기화)를 실행한 뒤, `terraform apply -var="server_enabled=false" -auto-approve`로 VM과 디스크를 삭제.
   * **자동/스팟 종료:** GCP가 VM 종료 전 `shutdown-script`를 자동 호출 → `docker stop -t 15 core-keeper` → `gcloud storage rsync` 빠르게 수행 후 VM 삭제.

---

## 5. 디렉터리 구조 (안)

```text
core-keeper-gcp/
├── versions.tf           # Terraform 및 google/google-beta Provider 버전 명시
├── main.tf               # 영구 리소스(GCS, SA, Firewall, Budget) 및 휘발성 Spot VM 정의
├── variables.tf          # project_id, region, zone, server_enabled, machine_type 등
├── outputs.tf            # VM 이름, 외부 IP, IAP SSH 접속 명령어, GCS 버킷명
├── scripts/
│   ├── startup.sh.tftpl  # 부팅 초기화, GCS 복원, Docker 기동, GameID 업로드, 크론 등록
│   └── shutdown.sh.tftpl # 종료 시 컨테이너 정지 및 GCS 최종 업로드
├── terraform.tfvars      # 프로젝트 ID, 빌링 계정 ID 등 개인 설정 (Git 제외)
└── Makefile              # make up / make down / make id / make logs / make ssh
```

---

## 6. 구현 단계 (Milestones)

1. **Phase 1: GCP 프로젝트 준비 및 기반 인프라 구성**
   * 필수 API 활성화 (`compute.googleapis.com`, `storage.googleapis.com`, `iap.googleapis.com`, `billingbudgets.googleapis.com`).
   * Terraform으로 GCS 버킷(버저닝/수명주기), Service Account, IAP 방화벽 규칙, 예산 알림 배포.
2. **Phase 2: Spot VM 및 라이프사이클 스크립트 구현**
   * `server_enabled` 조건부 `google_compute_instance` 작성 (`SPOT`, `max_run_duration` 적용).
   * `startup.sh.tftpl` 및 `shutdown.sh.tftpl` 작성 및 연동.
3. **Phase 3: 운영 래핑 및 검증 테스트**
   * `Makefile` 단축 명령어 구성.
   * 검증 시나리오: ① `make up` → ② `make id`로 게임 접속 및 월드 변경 → ③ `make down` → ④ GCS 버킷에 세이브 반영 확인 → ⑤ 재기동 후 월드 데이터 정상 복원 확인.

---

## 7. 리스크 및 대응 방안

* **GCP Spot VM 선점(Preemption) 시간 제약 (30초):**
  * GCP는 AWS(2분)와 달리 선점 30초 전에 종료 신호를 보낸다.
  * **대응:** ① 평소 백업 주기를 **5분**으로 짧게 유지해 최악의 경우에도 롤백 범위를 최소화한다. ② `shutdown.sh`에서 `docker stop -t 15`로 타임아웃을 짧게 잡아 남은 15초 내에 `gcloud storage rsync`가 완료되도록 튜닝한다.
* **특정 존(Zone)의 Spot 재고 부족:**
  * `asia-northeast3-a`에 `n2d-standard-2` 스팟 재고가 일시적으로 없을 수 있다.
  * **대응:** `zone`과 `machine_type`을 변수화해 `terraform apply -var="zone=asia-northeast3-b"` 또는 `e2-standard-2`로 즉시 우회 생성할 수 있게 한다.
* **Terraform State 동기화:**
  * `max_run_duration`이나 스팟 선점으로 VM이 GCP 측에서 먼저 삭제된 경우, 로컬 `terraform.tfstate`와 불일치가 발생할 수 있다.
  * **대응:** `make up` 실행 시 Terraform이 자동으로 드리프트(Drift)를 감지해 새 VM을 생성하며, `make down` 실행 시에도 이미 삭제된 상태라면 안전하게 상태만 정리된다.