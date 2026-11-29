CREATE INDEX IF NOT EXISTS idx_telemetry_recorded ON telemetry_points(recorded_at);
CREATE INDEX IF NOT EXISTS idx_terminal_created ON terminal_commands(created_at);
