package main

import (
	"path/filepath"
	"testing"
)

func TestClassifyPostMortem(t *testing.T) {
	tests := []struct {
		name           string
		journal        string
		lastOut        string
		kernel         string
		batteryPresent bool
		retractCount   int
		wantCause      string
	}{
		{
			name:           "thermal shutdown takes highest priority",
			journal:        "system.journal corrupted",
			kernel:         "thermal_zone0: critical temperature reached (102 C), shutting down",
			batteryPresent: false,
			wantCause:      "THERMAL_SHUTDOWN",
		},
		{
			name:           "oom or kernel panic",
			kernel:         "Out of memory: Killed process 2324 (mysqld)",
			batteryPresent: false,
			wantCause:      "KERNEL_OR_OOM_CRASH",
		},
		{
			name:           "graceful shutdown from last -x",
			journal:        "Started Journal Service.",
			lastOut:        "shutdown system down 6.8.0-149-generi Wed Nov 25 13:00",
			batteryPresent: false,
			wantCause:      "CLEAN_SHUTDOWN",
		},
		{
			name:           "hard power loss on unclean journal and missing battery",
			journal:        "File /var/log/journal/system.journal corrupted or uncleanly shut down, renaming and replacing.",
			lastOut:        "reboot system boot 6.8.0-149-generi Wed Nov 25 13:39",
			batteryPresent: false,
			retractCount:   255,
			wantCause:      "HARD_POWER_LOSS",
		},
		{
			name:           "missing battery without clean shutdown falls back to hard power loss",
			journal:        "",
			lastOut:        "reboot system boot",
			batteryPresent: false,
			wantCause:      "HARD_POWER_LOSS",
		},
		{
			name:    "old shutdown behind two consecutive reboots is still hard power loss",
			journal: "Started Journal Service.",
			lastOut: "reboot   system boot  6.8.0 Wed Nov 26 08:00\n" +
				"reboot   system boot  6.8.0 Tue Nov 25 13:39\n" +
				"shutdown system down  6.8.0 Mon Nov 24 09:00",
			batteryPresent: false,
			wantCause:      "HARD_POWER_LOSS",
		},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			cause, evidence := ClassifyPostMortem(tc.journal, tc.lastOut, tc.kernel, tc.batteryPresent, tc.retractCount)
			if cause != tc.wantCause {
				t.Fatalf("got cause %q, want %q", cause, tc.wantCause)
			}
			if len(evidence) == 0 {
				t.Fatalf("expected non-empty evidence logs for %s", tc.name)
			}
		})
	}
}

func TestOutageBufferLifecycle(t *testing.T) {
	bufPath := filepath.Join(t.TempDir(), "offline_buffer.json")

	if err := RecordOutageStart(bufPath, 1795623000000); err != nil {
		t.Fatalf("RecordOutageStart failed: %v", err)
	}
	// Calling again should preserve the original timestamp.
	if err := RecordOutageStart(bufPath, 1795629999000); err != nil {
		t.Fatalf("second RecordOutageStart failed: %v", err)
	}

	got, err := ReadAndClearOutage(bufPath)
	if err != nil {
		t.Fatalf("ReadAndClearOutage failed: %v", err)
	}
	if got == nil || got.StartedAt != 1795623000000 {
		t.Fatalf("unexpected buffer: %+v", got)
	}

	// Second read should return nil because file was cleared.
	again, err := ReadAndClearOutage(bufPath)
	if err != nil || again != nil {
		t.Fatalf("expected nil after clear, got (%+v, %v)", again, err)
	}
}
