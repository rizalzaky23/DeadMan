-- SentinelNode D1 Schema (PRD Section 7)

CREATE TABLE IF NOT EXISTS node_status (
    node_id TEXT PRIMARY KEY,
    hostname TEXT NOT NULL,
    status TEXT NOT NULL, -- 'ONLINE' | 'OFFLINE'
    last_heartbeat_at INTEGER NOT NULL,
    uptime_sec INTEGER NOT NULL,
    cpu_percent REAL NOT NULL,
    load_avg_1m REAL NOT NULL,
    ram_percent REAL NOT NULL,
    disk_root_percent REAL NOT NULL,
    efivars_percent REAL NOT NULL,
    temp_cpu_c REAL NOT NULL,
    temp_ssd_c REAL NOT NULL,
    temp_gpu_c REAL NOT NULL,
    ac_online INTEGER NOT NULL,
    battery_present INTEGER NOT NULL,
    active_incident_id TEXT,
    power_off_retract_count INTEGER DEFAULT 0
);

CREATE TABLE IF NOT EXISTS incidents (
    id TEXT PRIMARY KEY,
    node_id TEXT NOT NULL,
    started_at INTEGER NOT NULL,
    ended_at INTEGER,
    duration_sec INTEGER,
    suspected_cause TEXT NOT NULL,
    confirmed_cause TEXT,
    last_temp_c REAL,
    last_ram_percent REAL,
    last_ac_online INTEGER,
    evidence_logs TEXT,
    is_resolved INTEGER DEFAULT 0
);

CREATE INDEX IF NOT EXISTS idx_incidents_node_started
    ON incidents(node_id, started_at DESC);

CREATE TABLE IF NOT EXISTS telemetry_points (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    node_id TEXT NOT NULL,
    recorded_at INTEGER NOT NULL,
    cpu_percent REAL NOT NULL,
    temp_cpu_c REAL NOT NULL,
    latency_ms INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_telemetry_node_recorded
    ON telemetry_points(node_id, recorded_at DESC);

CREATE TABLE IF NOT EXISTS device_tokens (
    token TEXT PRIMARY KEY,
    updated_at INTEGER NOT NULL
);
