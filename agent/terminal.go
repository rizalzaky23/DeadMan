package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"os/user"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

const (
	terminalExecTimeout   = 15 * time.Second
	terminalMaxOutputByte = 32 * 1024
	terminalIdlePoll      = 5 * time.Second
	terminalBurstPoll     = 1500 * time.Millisecond
	terminalBurstWindow   = 45 * time.Second
)

type terminalPollResponse struct {
	Command *struct {
		ID      string `json:"id"`
		Command string `json:"command"`
	} `json:"command"`
}

type terminalResultPayload struct {
	ID       string `json:"id"`
	NodeID   string `json:"node_id"`
	Output   string `json:"output"`
	ExitCode int    `json:"exit_code"`
	Cwd      string `json:"cwd"`
	Status   string `json:"status"`
}

type limitedBuffer struct {
	mu        sync.Mutex
	buf       bytes.Buffer
	max       int
	truncated bool
}

func (l *limitedBuffer) Write(p []byte) (int, error) {
	l.mu.Lock()
	defer l.mu.Unlock()
	origLen := len(p)
	remain := l.max - l.buf.Len()
	if remain > 0 {
		if len(p) > remain {
			l.buf.Write(p[:remain])
			l.truncated = true
		} else {
			l.buf.Write(p)
		}
	} else {
		l.truncated = true
	}
	return origLen, nil
}

func (l *limitedBuffer) String() string {
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.truncated {
		return l.buf.String() + "\n...[output truncated at 32KB]"
	}
	return l.buf.String()
}

type TerminalRunner struct {
	runUser string
	homeDir string
	cwd     string
}

func NewTerminalRunner(runUser string) *TerminalRunner {
	home := "/home/" + runUser
	if runUser == "" {
		if h, err := os.UserHomeDir(); err == nil && h != "" {
			home = h
		} else {
			home = "/"
		}
	} else if u, err := user.Lookup(runUser); err == nil && u.HomeDir != "" {
		home = u.HomeDir
	}
	if _, err := os.Stat(home); err != nil {
		home = "/"
	}
	return &TerminalRunner{
		runUser: runUser,
		homeDir: home,
		cwd:     home,
	}
}

func (r *TerminalRunner) Execute(ctx context.Context, rawCmd string) (output string, exitCode int, cwd string, status string) {
	execCtx, cancel := context.WithTimeout(ctx, terminalExecTimeout)
	defer cancel()

	nonceBytes := make([]byte, 6)
	_, _ = rand.Read(nonceBytes)
	marker := "__SN_CWD_" + hex.EncodeToString(nonceBytes) + "__:"

	// Run command in current working directory, then emit updated $PWD on final marker line.
	script := fmt.Sprintf("%s\n__sn_ec=$?\nprintf '\\n%s%%s\\n' \"$PWD\"\nexit $__sn_ec", rawCmd, marker)
	cmd := exec.Command("/bin/bash", "-c", script)
	cmd.Dir = r.cwd
	cmd.Env = []string{
		"PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
		"HOME=" + r.homeDir,
		"TERM=dumb",
		"NO_COLOR=1",
	}
	if r.runUser != "" {
		cmd.Env = append(cmd.Env, "USER="+r.runUser, "LOGNAME="+r.runUser)
	}

	sysAttr := &syscall.SysProcAttr{Setpgid: true}
	if os.Geteuid() == 0 && r.runUser != "" && r.runUser != "root" {
		if u, err := user.Lookup(r.runUser); err == nil {
			uid, errU := strconv.ParseUint(u.Uid, 10, 32)
			gid, errG := strconv.ParseUint(u.Gid, 10, 32)
			if errU == nil && errG == nil {
				var gids []uint32
				if rawGids, err := u.GroupIds(); err == nil {
					for _, gs := range rawGids {
						if parsed, err := strconv.ParseUint(gs, 10, 32); err == nil {
							gids = append(gids, uint32(parsed))
						}
					}
				}
				sysAttr.Credential = &syscall.Credential{
					Uid:    uint32(uid),
					Gid:    uint32(gid),
					Groups: gids,
				}
			}
		}
	}
	cmd.SysProcAttr = sysAttr

	buf := &limitedBuffer{max: terminalMaxOutputByte}
	cmd.Stdout = buf
	cmd.Stderr = buf

	if err := cmd.Start(); err != nil {
		return fmt.Sprintf("exec error: %v", err), 127, r.cwd, "FAILED"
	}

	done := make(chan error, 1)
	go func() { done <- cmd.Wait() }()

	var waitErr error
	timedOut := false
	select {
	case waitErr = <-done:
	case <-execCtx.Done():
		timedOut = true
		if cmd.Process != nil {
			_ = syscall.Kill(-cmd.Process.Pid, syscall.SIGKILL)
		}
		waitErr = <-done
	}

	rawOut := buf.String()
	cleanedOut, newCwd := extractCwdMarker(rawOut, marker, r.cwd)
	cleanedOut = stripANSI(cleanedOut)
	if newCwd != "" {
		if st, err := os.Stat(newCwd); err == nil && st.IsDir() {
			r.cwd = newCwd
		}
	}

	if timedOut {
		if cleanedOut != "" {
			cleanedOut += "\n"
		}
		return cleanedOut + "[command timed out after 15s]", 124, r.cwd, "TIMEOUT"
	}

	if waitErr != nil {
		var exitErr *exec.ExitError
		if errors.As(waitErr, &exitErr) {
			return cleanedOut, exitErr.ExitCode(), r.cwd, "FAILED"
		}
		return cleanedOut, 1, r.cwd, "FAILED"
	}

	return cleanedOut, 0, r.cwd, "DONE"
}

var ansiEscapeRe = regexp.MustCompile(`\x1b\[[0-9;?]*[a-zA-Z]|\x1b\([A-Z0-9]|\x1b\][^\x07\x1b]*(\x07|\x1b\\)`)

func stripANSI(s string) string {
	return ansiEscapeRe.ReplaceAllString(s, "")
}

func extractCwdMarker(raw, marker, fallbackCwd string) (string, string) {
	idx := strings.LastIndex(raw, marker)
	if idx < 0 {
		return strings.TrimRight(raw, "\r\n"), fallbackCwd
	}
	before := strings.TrimRight(raw[:idx], "\r\n")
	after := strings.TrimSpace(raw[idx+len(marker):])
	if nl := strings.IndexAny(after, "\r\n"); nl >= 0 {
		after = strings.TrimSpace(after[:nl])
	}
	if after == "" {
		after = fallbackCwd
	}
	return before, after
}

func startTerminalPoller(ctx context.Context, client *http.Client, cloudURL, token, nodeID, runUser string) {
	runner := NewTerminalRunner(runUser)
	pollURL := cloudURL + "/api/terminal/poll?node_id=" + url.QueryEscape(nodeID)
	resultURL := cloudURL + "/api/terminal/result"

	var burstUntil time.Time
	log.Printf("terminal relay enabled for node=%s user=%s cwd=%s", nodeID, runUser, runner.cwd)

	for {
		delay := terminalIdlePoll
		if time.Now().Before(burstUntil) {
			delay = terminalBurstPoll
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(delay):
		}

		cmdItem, err := pollTerminalCommand(client, pollURL, token)
		if err != nil || cmdItem == nil {
			continue
		}

		burstUntil = time.Now().Add(terminalBurstWindow)
		out, exitCode, cwd, status := runner.Execute(ctx, cmdItem.Command)
		log.Printf("terminal exec id=%s user=%s exit=%d status=%s cmd=%q", cmdItem.ID, runUser, exitCode, status, cmdItem.Command)

		_ = postJSON(client, resultURL, token, terminalResultPayload{
			ID:       cmdItem.ID,
			NodeID:   nodeID,
			Output:   out,
			ExitCode: exitCode,
			Cwd:      cwd,
			Status:   status,
		})
	}
}

func pollTerminalCommand(client *http.Client, pollURL, token string) (*struct {
	ID      string `json:"id"`
	Command string `json:"command"`
}, error) {
	req, err := http.NewRequest(http.MethodGet, pollURL, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Authorization", "Bearer "+token)

	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("poll status %d", resp.StatusCode)
	}

	var parsed terminalPollResponse
	if err := json.NewDecoder(resp.Body).Decode(&parsed); err != nil {
		return nil, err
	}
	return parsed.Command, nil
}
