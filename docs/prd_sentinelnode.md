# Product Requirements Document (PRD)
**Nama Produk:** SentinelNode — Out-of-Band Server Monitor & Post-Mortem Diagnostic  
**Versi Dokumen:** 2.0 (Final Specification)  
**Tanggal:** 25 November 2026  
**Target Platform:** Android (Flutter), Ubuntu Server 24.04 LTS (Go/Python Daemon), Cloudflare Workers + D1 (Cloud Watchdog)  

---

## 1. Ringkasan Eksekutif & Latar Belakang Masalah

### 1.1 Pernyataan Masalah (*Problem Statement*)
Server *self-hosted* yang dijalankan pada perangkat keras laptop bekas (Dell Inspiron 14-3467 tanpa baterai terpasang) sangat rentan mengalami pemadaman mendadak (*hard power-off*) akibat fluktuasi listrik PLN, konektor adaptor DC yang longgar, atau gangguan jaringan lokal. Sistem pemantauan konvensional yang di-hosting di dalam server lokal (*in-band monitoring*) memiliki kelemahan fatal: **ketika server mati, layanan pemantau ikut mati**, sehingga administrator tidak mendapatkan peringatan instan, tidak bisa mengakses riwayat metrik terakhir, dan tidak mengetahui penyebab pasti server padam tanpa melakukan SSH manual untuk membedah log sistem.

### 1.2 Solusi & Proposisi Nilai (*Value Proposition*)
**SentinelNode** memisahkan pengumpulan data lokal dengan pemantauan status menggunakan arsitektur **Out-of-Band Watchdog + Automated Post-Mortem**:
1. **Always-Available Mobile Client:** Aplikasi Android berjalan dengan arsitektur *Offline-First* (SQLite local cache), memastikan pengguna tetap dapat membuka aplikasi, melihat telemetri terakhir, durasi mati berjalan, dan dugaan penyebab mati saat server padam total maupun saat ponsel berada di luar jangkauan internet.
2. **Real-Time Dead-Man's Switch:** Layanan Cloud Watchdog mendeteksi hilangnya *heartbeat* dalam $\le 60$ detik dan langsung mengirimkan *Push Notification* prioritas tinggi beserta hipotesis penyebab mati.
3. **Automated Root-Cause Post-Mortem:** Begitu server menyala kembali, *agent* lokal otomatis membedah log kernel, *journald*, dan sensor perangkat keras untuk mengonfirmasi penyebab mati secara akurat (*Hard Power Loss*, *Clean Shutdown*, *Thermal Trip*, *OOM/Kernel Panic*, atau sekadar *Network Drop*).

---

## 2. Target Pengguna & Persona

| Atribut | Detail Persona |
| :--- | :--- |
| **Peran** | Homelab & Self-Hosted Server Administrator |
| **Lingkungan Teknis** | Mengelola server Ubuntu headless di jaringan rumahan (IndiHome / Cloudflare Tunnel) yang menjalankan Docker, database, dan bot otomatisasi. |
| **Kebutuhan Utama** | Mengetahui dalam hitungan detik jika server mati, membedakan antara listrik padam vs Wi-Fi/internet putus, dan mendapatkan bukti log penyebab mati tanpa perlu membuka laptop untuk SSH. |
| **Frustrasi (*Pain Points*)** | Server sering mati mendadak di malam hari; aplikasi monitoring web ikut tidak bisa diakses saat server down; harus mengetik perintah `journalctl` dan `smartctl` berulang kali setiap kali server menyala kembali. |

---

## 3. Arsitektur Sistem & Alur Data

Sistem terdiri dari tiga komponen terisolasi yang berkomunikasi melalui HTTPS:

```text
┌───────────────────────────┐       HTTPS POST (15s)       ┌─────────────────────────────┐
│   UBUNTU SERVER AGENT     │ ───────────────────────────► │   CLOUD WATCHDOG & RELAY    │
│  (Dell Inspiron 14-3467)  │                              │  (Cloudflare Workers + D1)  │
│                           │       POST /post-mortem      │                             │
│ • Heartbeat Daemon        │ ───────────────────────────► │ • Dead-Man's Switch (Cron)  │
│ • Boot Post-Mortem Parser │                              │ • Incident State Engine     │
└───────────────────────────┘                              └──────────────┬──────────────┘
                                                                          │
                                                    FCM Push Alert &      │ GET /status
                                                    REST API Sync         │ GET /incidents
                                                                          ▼
                                                           ┌─────────────────────────────┐
                                                           │    ANDROID CLIENT APP       │
                                                           │ (Flutter + Drift SQLite)    │
                                                           │                             │
                                                           │ • Offline-First Local Cache │
                                                           │ • Dark Bento Glass UI       │
                                                           └─────────────────────────────┘
```

---

## 4. Spesifikasi Kebutuhan Fungsional (*Functional Requirements*)

### 4.1 Komponen 1: Ubuntu Server Agent (`sentinel-agent`)
| ID | Fitur | Spesifikasi Teknis & Kriteria Penerimaan (*Acceptance Criteria*) | Prioritas |
| :--- | :--- | :--- | :--- |
| **FR-AGT-01** | **Telemetry Heartbeat Sender** | Berjalan sebagai *systemd service* (`Restart=always`). Mengirim HTTP `POST /api/heartbeat` setiap **15 detik** dengan timeout 5 detik. Payload JSON wajib memuat: `timestamp`, `uptime_sec`, `cpu_percent`, `load_avg_1m`, `ram_percent`, `disk_root_percent`, `efivars_percent`, `temp_cpu_c`, `temp_ssd_c`, `temp_gpu_c`, `ac_online` (boolean dari `/sys/class/power_supply/AC*/online`), dan `battery_present` (boolean). | P0 |
| **FR-AGT-02** | **Automated Boot Post-Mortem** | Berjalan satu kali setiap sistem selesai booting (`After=network-online.target`). Memeriksa log boot sebelumnya dan mengirim `POST /api/incident/post-mortem` dengan bukti log terstruktur: <br>• Cek `journalctl -b -1` untuk pesan `uncleanly shut down` atau `corrupted`.<br>• Cek `last -x -n 5 shutdown reboot` untuk memastikan ada/tidaknya *graceful shutdown*.<br>• Cek `dmesg -T` / journal sebelumnya untuk kata kunci `Kernel panic`, `Out of memory: Killed process`, atau `critical temperature reached`.<br>• Cek `smartctl -A` untuk nilai `Power-Off_Retract_Count`. | P0 |
| **FR-AGT-03** | **Local Outage Buffer** | Jika koneksi internet rumah putus namun server tetap menyala, agent menyimpan titik waktu putus koneksi secara lokal di `/var/lib/sentinel/offline_buffer.json` dan mengirimkannya saat internet pulih agar cloud dapat mengklasifikasikan insiden sebagai `NETWORK_DROP`. | P1 |

### 4.2 Komponen 2: Cloud Watchdog & API (`sentinel-cloud`)
| ID | Fitur | Spesifikasi Teknis & Kriteria Penerimaan (*Acceptance Criteria*) | Prioritas |
| :--- | :--- | :--- | :--- |
| **FR-CLD-01** | **Heartbeat Ingestion & State** | Endpoint `POST /api/heartbeat` memvalidasi Bearer Token, menyimpan telemetri terbaru ke tabel `node_status`, menambahkan titik riwayat ke tabel `telemetry_history` (retensi 7 hari), dan jika status sebelumnya `OFFLINE` tanpa reset *uptime*, otomatis menutup insiden aktif dengan klasifikasi `NETWORK_DROP`. | P0 |
| **FR-CLD-02** | **Dead-Man's Switch Watchdog** | *Scheduled Worker / Cron* berjalan setiap **1 menit** (atau *Durable Object Alarm* 60 detik). Jika `current_time - last_heartbeat > 60 detik` dan status saat ini `ONLINE`:<br>1. Ubah status node menjadi `OFFLINE`.<br>2. Buat record baru di tabel `incidents` dengan `started_at = last_heartbeat`.<br>3. Jalankan *Pre-Mortem Hypothesis Engine* berdasarkan telemetri terakhir.<br>4. Kirim notifikasi FCM ke perangkat terdaftar dalam $\le 5$ detik. | P0 |
| **FR-CLD-03** | **Post-Mortem Reconciliation** | Endpoint `POST /api/incident/post-mortem` mencocokkan laporan dari server yang baru menyala dengan insiden `OFFLINE` terakhir, mengisi kolom `ended_at`, `duration_sec`, `confirmed_cause`, dan `evidence_logs`, lalu mengirim notifikasi pemulihan (*Recovery Alert*) ke Android. | P0 |
| **FR-CLD-04** | **Client Sync Endpoints** | Menyediakan `GET /api/dashboard` (status terkini, telemetri terakhir, grafik 1 jam, stabilitas 7 hari, dan insiden aktif) serta `GET /api/incidents?page=1` untuk sinkronisasi riwayat ke Android. | P0 |

### 4.3 Komponen 3: Aplikasi Android (`SentinelNode App`)
| ID | Fitur | Spesifikasi Teknis & Kriteria Penerimaan (*Acceptance Criteria*) | Prioritas |
| :--- | :--- | :--- | :--- |
| **FR-APP-01** | **Offline-First Local Persistence** | Menggunakan **Drift (SQLite)** untuk menyimpan seluruh hasil respons `/api/dashboard` dan `/api/incidents`. Saat aplikasi dibuka tanpa internet atau saat server mati total, UI **wajib** langsung merender seluruh data terakhir dari SQLite tanpa layar error kosong. | P0 |
| **FR-APP-02** | **Live Downtime & Offline Banner** | Ketika status node di cache/API adalah `OFFLINE`, aplikasi menampilkan indikator visual merah menyala, menghitung durasi mati secara *real-time* (`now - last_heartbeat`), dan menampilkan kartu **Suspected Cause** di posisi teratas. | P0 |
| **FR-APP-03** | **Root-Cause Diagnostic Sheet** | Mengetuk kartu Watchdog atau item pada *Incident Logs* membuka *Bottom Sheet* berisi perbandingan: **Hipotesis Awal Watchdog** (saat mati) vs **Bukti Log Post-Mortem** (setelah menyala), lengkap dengan potongan teks mentah dari `journalctl` / `smartctl`. | P0 |
| **FR-APP-04** | **High-Priority Alarm Notification** | Menerima *data payload* FCM meskipun aplikasi dalam keadaan tertutup (*terminated*), membunyikan saluran notifikasi prioritas tinggi (*Server Outage Channel*), dan langsung memperbarui database SQLite lokal di latar belakang. | P0 |
| **FR-APP-05** | **Manual Watchdog Ping & Force Sync** | Tombol interaktif untuk memaksa sinkronisasi ulang dari Cloud API dan menampilkan latensi *heartbeat* terakhir. | P1 |

---

## 5. Matriks Keputusan Diagnosa Penyebab Mati (*Diagnostic Engine Rules*)

Sistem menggunakan dua tahap klasifikasi agar pengguna mendapatkan informasi baik saat server masih mati maupun setelah menyala:

| Kondisi / Indikator Teknis | Klasifikasi Tahap 1 *(Saat Server Masih Mati)* | Klasifikasi Tahap 2 *(Setelah Server Menyala)* | Penjelasan ke Pengguna |
| :--- | :--- | :--- | :--- |
| `temp_cpu_c >= 88°C` sebelum putus + log `critical temperature` | `SUSPECTED_THERMAL` | `THERMAL_SHUTDOWN` | Server mati karena proteksi panas berlebih (kipas macet/beban berat). |
| `ram_percent >= 95%` sebelum putus + log `Out of memory` / `Kernel panic` | `SUSPECTED_OS_CRASH` | `KERNEL_OR_OOM_CRASH` | Sistem operasi hang atau mengalami *kernel panic* akibat kehabisan memori. |
| `last -x` mencatat `shutdown` atau `reboot` yang bersih | `SUSPECTED_POWER_LOSS` | `CLEAN_SHUTDOWN` | Server dimatikan atau di-reboot secara normal melalui perintah sistem. |
| `journald` mencatat `uncleanly shut down`, `battery_present == false`, tanpa error kernel/suhu | `SUSPECTED_POWER_LOSS` | `HARD_POWER_LOSS` | Daya listrik terputus seketika (listrik PLN padam, adaptor drop, atau DC jack longgar). |
| `uptime_sec` baru > `downtime_duration` (server tidak pernah restart) | `SUSPECTED_POWER_LOSS` | `NETWORK_OR_TUNNEL_DROP` | Server tetap menyala normal; hanya koneksi internet/Wi-Fi ke cloud yang sempat terputus. |

---

## 6. Spesifikasi Desain UI/UX (Dark Bento Grid Glassmorphism)

Mengadaptasi referensi visual **Dark Bento Grid Glassmorphism**:
1. **Sistem Warna & Pencahayaan Ambient:**
   * **Kanvas Utama:** `#080B14` (*Deep Midnight*) dengan dua gradien cahaya radial lembut di latar belakang: biru elektrik (`#1D4ED8`, opasitas 20%) di kiri atas dan oranye hangat (`#EA580C`, opasitas 18%) di kanan bawah.
   * **Dynamic Outage State:** Saat status server `OFFLINE`, cahaya ambient kanan bawah bertransisi menjadi merah menyala (`#DC2626`, opasitas 32%) sebagai sinyal bahaya instan.
   * **Bento Cards:** Latar `#111625` (opasitas 78%), *corner radius* `20dp`, border `1dp` `rgba(255,255,255,0.08)`, dan *blur backdrop* halus.
2. **Struktur Navigasi & Layout Android:**
   * Menggunakan **Floating Frosted Glass Bottom Bar** (4 tab: *Dashboard*, *Incidents*, *Hardware/Logs*, *Settings*) sebagai adaptasi ergonomis layar ponsel dari *sidebar* referensi.
   * **Susunan Grid Halaman Dashboard:**
     * **Baris 1 (Rasio 6:4):** *Kartu Identitas Node & Sparkline Heartbeat* (kiri) + *Kartu Suhu & Status Daya AC/Baterai* (kanan).
     * **Baris 2 (Rasio 1:1):** *Circular Gauge Server Health / Uptime %* (kiri) + *Circular Watchdog Timer / Live Downtime Counter* (kanan).
     * **Baris 3 (Rasio 1:1):** *Post-Mortem Health Checklist* (`Systemd Journal`, `SMART SSD`, `AC Adapter`, `Tunnel`) (kiri) + *CPU Load Glowing Wave* (kanan).
     * **Baris 4 (Full Width / 2 Kolom):** *7-Day Stability Pill Bar Chart* dengan *floating tooltip* dan *Resource Utilization Bars* (`RAM`, `SSD /`, `EFI Vars` dengan peringatan kuning jika $> 90\%$).

---

## 7. Skema Database (Cloudflare D1 & Android Drift SQLite)

```sql
-- Tabel Status Node Terkini (Single Row per Server)
CREATE TABLE node_status (
    node_id TEXT PRIMARY KEY,
    hostname TEXT NOT NULL,
    status TEXT NOT NULL, -- 'ONLINE' | 'OFFLINE'
    last_heartbeat_at INTEGER NOT NULL, -- Unix timestamp (ms)
    uptime_sec INTEGER NOT NULL,
    cpu_percent REAL NOT NULL,
    load_avg_1m REAL NOT NULL,
    ram_percent REAL NOT NULL,
    disk_root_percent REAL NOT NULL,
    efivars_percent REAL NOT NULL,
    temp_cpu_c REAL NOT NULL,
    temp_ssd_c REAL NOT NULL,
    temp_gpu_c REAL NOT NULL,
    ac_online INTEGER NOT NULL, -- 1 or 0
    battery_present INTEGER NOT NULL, -- 1 or 0
    active_incident_id TEXT
);

-- Tabel Riwayat Insiden & Diagnosa Penyebab Mati
CREATE TABLE incidents (
    id TEXT PRIMARY KEY,
    node_id TEXT NOT NULL,
    started_at INTEGER NOT NULL,
    ended_at INTEGER, -- NULL jika server masih mati
    duration_sec INTEGER,
    suspected_cause TEXT NOT NULL, -- Diagnosa awal saat heartbeat hilang
    confirmed_cause TEXT, -- Diagnosa pasti setelah post-mortem boot
    last_temp_c REAL,
    last_ram_percent REAL,
    last_ac_online INTEGER,
    evidence_logs TEXT, -- JSON array potongan log journald/dmesg/SMART
    is_resolved INTEGER DEFAULT 0
);

-- Tabel Telemetri Ringkas untuk Grafik Sparkline & 7-Day Stability
CREATE TABLE telemetry_points (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    node_id TEXT NOT NULL,
    recorded_at INTEGER NOT NULL,
    cpu_percent REAL NOT NULL,
    temp_cpu_c REAL NOT NULL,
    latency_ms INTEGER NOT NULL
);
```

---

## 8. Spesifikasi Kontrak API (*REST Endpoints*)

1. `POST /api/heartbeat` *(Auth: Server Agent Token)*
   * **Request:** `{ "node_id": "dell-inspiron-01", "uptime_sec": 14200, "cpu_percent": 4.2, "load_avg_1m": 0.18, "ram_percent": 24.1, "disk_root_percent": 14.0, "efivars_percent": 96.0, "temp_cpu_c": 39.0, "temp_ssd_c": 40.0, "temp_gpu_c": 45.0, "ac_online": true, "battery_present": false }`
   * **Response `200 OK`:** `{ "status": "ack", "server_time": 1795623240000 }`
2. `POST /api/incident/post-mortem` *(Auth: Server Agent Token)*
   * **Request:** `{ "node_id": "dell-inspiron-01", "boot_time": 1795623300000, "confirmed_cause": "HARD_POWER_LOSS", "evidence_logs": ["systemd-journald: system.journal corrupted or uncleanly shut down", "upower: battery-missing, AC online", "SMART Power-Off_Retract_Count: 256"] }`
   * **Response `200 OK`:** `{ "incident_id": "inc_98a71b", "updated": true }`
3. `GET /api/dashboard?node_id=dell-inspiron-01` *(Auth: Mobile Client Token)*
   * **Response `200 OK`:** Mengembalikan objek gabungan `node_status`, `active_incident` (jika sedang mati), `recent_incidents` (5 terakhir), `sparkline_points` (60 titik terakhir), dan `daily_stability` (7 hari).

---

## 9. Kebutuhan Non-Fungsional (*Non-Functional Requirements*)

| Kategori | Target & Batasan Teknis |
| :--- | :--- |
| **Efisiensi Resource Server** | Binary agent (Go) harus mengonsumsi RAM **$< 20\text{ MB}$** dan rata-rata CPU **$< 0.5\%$** agar tidak mengganggu container Docker maupun database lokal. |
| **Latensi Deteksi Mati** | Waktu maksimal sejak daya server terputus hingga *push notification* diterima perangkat Android adalah **$\le 75\text{ detik}$**. |
| **Ketahanan Offline Android** | Waktu muat awal (*cold start*) aplikasi Android dari SQLite lokal maksimal **$< 500\text{ ms}$** tanpa ketergantungan jaringan. |
| **Keamanan & Privasi** | Tidak ada port inbound (SSH/HTTP) yang dibuka di router rumah. Seluruh komunikasi bersifat *outbound-only* via HTTPS TLS 1.3 dengan *Bearer API Key* terpisah antara Server Agent dan Mobile App. |
| **Biaya Operasional** | 100% berjalan di atas *free tier* (Cloudflare Workers 100k req/hari, Cloudflare D1 5GB, Firebase Cloud Messaging gratis). |

---

## 10. Metrik Keberhasilan & Rencana Pengujian (*QA & Acceptance*)

1. **Simulasi Cabut Daya (*Hard Power-Off Test*):** Mencabut adaptor listrik server tanpa baterai $\rightarrow$ Memverifikasi notifikasi masuk ke Android dalam $< 75\text{ detik}$ dengan label `SUSPECTED_POWER_LOSS`, lalu mencolokkan kembali adaptor dan memverifikasi status berubah otomatis menjadi `HARD_POWER_LOSS` lengkap dengan kutipan log `journald`.
2. **Simulasi Putus Wi-Fi (*Network Isolation Test*):** Mematikan antarmuka Wi-Fi server selama 2 menit lalu menyalakannya kembali tanpa *reboot* $\rightarrow$ Memverifikasi insiden otomatis terkoreksi menjadi `NETWORK_OR_TUNNEL_DROP`.
3. **Simulasi Mode Pesawat Android (*Airplane Mode Test*):** Memutus seluruh koneksi internet ponsel saat server dalam kondisi mati $\rightarrow$ Membuka aplikasi dan memastikan seluruh metrik terakhir, *live downtime counter*, dan bukti log tetap tampil utuh.
