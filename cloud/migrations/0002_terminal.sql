-- Terminal Outbound Command Relay (node-scoped, outbound-only)
CREATE TABLE IF NOT EXISTS terminal_commands (
    id TEXT PRIMARY KEY,
    node_id TEXT NOT NULL,
    command TEXT NOT NULL,
    status TEXT NOT NULL, -- 'PENDING' | 'RUNNING' | 'DONE' | 'FAILED' | 'TIMEOUT'
    output TEXT,
    exit_code INTEGER,
    cwd TEXT,
    created_at INTEGER NOT NULL,
    completed_at INTEGER
);

CREATE INDEX IF NOT EXISTS idx_terminal_node_status
    ON terminal_commands(node_id, status, created_at ASC);
