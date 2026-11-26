package main

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

// PostMortemPayload matches POST /api/incident/post-mortem in PRD Section 8.
type PostMortemPayload struct {
	NodeID               string   `json:"node_id"`
	BootTime             int64    `json:"boot_time"`
	ConfirmedCause       string   `json:"confirmed_cause"`
	EvidenceLogs         []string `json:"evidence_logs"`
	PowerOffRetractCount int      `json:"power_off_retract_count"`
}

// OutageBuffer stores local outage start time when network drops while server stays up.
type OutageBuffer struct {
	StartedAt int64  `json:"started_at"`
	Reason    string `json:"reason"`
}

// ClassifyPostMortem applies PRD Section 5 decision matrix rules deterministically.
func ClassifyPostMortem(journalPrev, lastOut, kernelPrev string, batteryPresent bool, retractCount int) (string, []string) {
	jLower := strings.ToLower(journalPrev)
	kLower := strings.ToLower(kernelPrev)

	evidence := make([]string, 0, 6)

	hasThermal := strings.Contains(kLower, "critical temperature") || strings.Contains(jLower, "critical temperature") || strings.Contains(kLower, "thermal trip")
	if hasThermal {
		evidence = append(evidence, extractMatchingLines(kernelPrev+"\n"+journalPrev, []string{"critical temperature", "thermal"}, 2)...)
		if len(evidence) == 0 {
			evidence = append(evidence, "kernel: critical temperature reached")
		}
		return "THERMAL_SHUTDOWN", evidence
	}

	hasOOMorPanic := strings.Contains(kLower, "kernel panic") || strings.Contains(kLower, "out of memory") || strings.Contains(kLower, "killed process") || strings.Contains(jLower, "out of memory")
	if hasOOMorPanic {
		evidence = append(evidence, extractMatchingLines(kernelPrev+"\n"+journalPrev, []string{"kernel panic", "out of memory", "killed process"}, 2)...)
		if len(evidence) == 0 {
			evidence = append(evidence, "kernel: OOM or kernel panic detected")
		}
		return "KERNEL_OR_OOM_CRASH", evidence
	}

	hasUncleanJournal := strings.Contains(jLower, "uncleanly shut down") || strings.Contains(jLower, "corrupted")
	hasGracefulShutdown := previousEventWasShutdown(lastOut) && !hasUncleanJournal

	if hasGracefulShutdown {
		evidence = append(evidence, extractMatchingLines(lastOut, []string{"shutdown", "reboot"}, 2)...)
		if len(evidence) == 0 {
			evidence = append(evidence, "last -x: clean shutdown recorded")
		}
		return "CLEAN_SHUTDOWN", evidence
	}

	if hasUncleanJournal || !batteryPresent {
		evidence = append(evidence, extractMatchingLines(journalPrev, []string{"uncleanly shut down", "corrupted"}, 2)...)
		if !batteryPresent {
			evidence = append(evidence, "upower: battery-missing, AC-only power supply")
		}
		if retractCount > 0 {
			evidence = append(evidence, fmt.Sprintf("SMART Power-Off_Retract_Count: %d", retractCount))
		}
		if len(evidence) == 0 {
			evidence = append(evidence, "systemd-journald: no graceful shutdown found before reboot")
		}
		return "HARD_POWER_LOSS", evidence
	}

	return "CLEAN_SHUTDOWN", []string{"last -x: no unclean shutdown markers detected"}
}

func RunPostMortem(nodeID string) PostMortemPayload {
	journalPrev := runCmd("journalctl", "-b", "-1", "-n", "120", "--no-pager")
	if journalPrev == "" {
		journalPrev = runCmd("journalctl", "-u", "systemd-journald", "-b", "0", "-n", "20", "--no-pager")
	}
	// Check current boot journald message about previous unclean journal too.
	journalBoot := runCmd("journalctl", "-u", "systemd-journald", "-b", "0", "-n", "10", "--no-pager")
	combinedJournal := journalBoot + "\n" + journalPrev

	lastOut := runCmd("last", "-x", "-n", "2", "shutdown", "reboot")
	kernelPrev := runCmd("journalctl", "-k", "-b", "-1", "-n", "80", "--no-pager")
	_, batteryPresent := readPowerSupply()
	retractCount := readPowerOffRetractCount(diskDevice())

	cause, evidence := ClassifyPostMortem(combinedJournal, lastOut, kernelPrev, batteryPresent, retractCount)

	return PostMortemPayload{
		NodeID:               nodeID,
		BootTime:             time.Now().UnixMilli(),
		ConfirmedCause:       cause,
		EvidenceLogs:         evidence,
		PowerOffRetractCount: retractCount,
	}
}

// previousEventWasShutdown inspects only the event immediately before the current boot
// so older graceful shutdowns in wtmp history do not mask a recent hard power cut.
func previousEventWasShutdown(lastOut string) bool {
	var events []string
	for _, line := range strings.Split(lastOut, "\n") {
		trimmed := strings.ToLower(strings.TrimSpace(line))
		if trimmed == "" || strings.HasPrefix(trimmed, "wtmp begins") {
			continue
		}
		events = append(events, trimmed)
	}
	if len(events) == 0 {
		return false
	}
	if strings.HasPrefix(events[0], "reboot") {
		return len(events) >= 2 && strings.HasPrefix(events[1], "shutdown")
	}
	return strings.HasPrefix(events[0], "shutdown")
}

func readPowerOffRetractCount(device string) int {
	out := runCmd("smartctl", "-A", device)
	for _, line := range strings.Split(out, "\n") {
		if strings.Contains(line, "Power-Off_Retract_Count") {
			fields := strings.Fields(line)
			if len(fields) >= 10 {
				v, _ := strconv.Atoi(fields[9])
				return v
			}
		}
	}
	return 0
}

func runCmd(name string, args ...string) string {
	if _, err := exec.LookPath(name); err != nil {
		return ""
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, name, args...).CombinedOutput()
	if err != nil && len(out) == 0 {
		return ""
	}
	return string(out)
}

func extractMatchingLines(text string, keywords []string, maxLines int) []string {
	var results []string
	for _, line := range strings.Split(text, "\n") {
		trimmed := strings.TrimSpace(line)
		if trimmed == "" {
			continue
		}
		lower := strings.ToLower(trimmed)
		for _, kw := range keywords {
			if strings.Contains(lower, kw) {
				if len(trimmed) > 180 {
					trimmed = trimmed[:180]
				}
				results = append(results, trimmed)
				break
			}
		}
		if len(results) >= maxLines {
			break
		}
	}
	return results
}

func RecordOutageStart(bufferPath string, startedAtMs int64) error {
	if _, err := os.Stat(bufferPath); err == nil {
		// Keep earliest outage timestamp until network recovers.
		return nil
	}
	if err := os.MkdirAll(filepath.Dir(bufferPath), 0o755); err != nil {
		return err
	}
	data, err := json.Marshal(OutageBuffer{
		StartedAt: startedAtMs,
		Reason:    "HEARTBEAT_UNREACHABLE",
	})
	if err != nil {
		return err
	}
	return os.WriteFile(bufferPath, data, 0o600)
}

func ReadOutage(bufferPath string) (*OutageBuffer, error) {
	raw, err := os.ReadFile(bufferPath)
	if err != nil {
		if os.IsNotExist(err) {
			return nil, nil
		}
		return nil, err
	}
	var buf OutageBuffer
	if err := json.Unmarshal(raw, &buf); err != nil {
		_ = os.Remove(bufferPath)
		return nil, err
	}
	return &buf, nil
}

func ClearOutage(bufferPath string) error {
	if err := os.Remove(bufferPath); err != nil && !os.IsNotExist(err) {
		return err
	}
	return nil
}

func ReadAndClearOutage(bufferPath string) (*OutageBuffer, error) {
	buf, err := ReadOutage(bufferPath)
	if err != nil || buf == nil {
		return buf, err
	}
	_ = ClearOutage(bufferPath)
	return buf, nil
}
