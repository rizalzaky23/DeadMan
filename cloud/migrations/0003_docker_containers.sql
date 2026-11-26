-- Store latest Docker container states on node_status for offline-first mobile sync
ALTER TABLE node_status ADD COLUMN containers_json TEXT DEFAULT '[]';
