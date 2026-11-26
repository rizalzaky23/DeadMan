package main

import (
	"context"
	"strings"
	"testing"
)

func TestTerminalRunnerExecAndCwdPersistence(t *testing.T) {
	r := NewTerminalRunner("")
	r.cwd = t.TempDir()

	out, code, cwd, status := r.Execute(context.Background(), "echo hello-sentinel")
	if status != "DONE" || code != 0 || out != "hello-sentinel" {
		t.Fatalf("unexpected result: status=%s code=%d out=%q cwd=%s", status, code, out, cwd)
	}

	// Change directory and verify cwd persists to next command.
	_, code2, cwd2, status2 := r.Execute(context.Background(), "mkdir -p sub && cd sub")
	if status2 != "DONE" || code2 != 0 || !strings.HasSuffix(cwd2, "/sub") {
		t.Fatalf("expected cwd to move to /sub, got status=%s code=%d cwd=%q", status2, code2, cwd2)
	}

	out3, code3, _, status3 := r.Execute(context.Background(), "pwd")
	if status3 != "DONE" || code3 != 0 || !strings.HasSuffix(out3, "/sub") {
		t.Fatalf("expected pwd in /sub, got status=%s code=%d out=%q", status3, code3, out3)
	}

	// Non-zero exit code should report FAILED.
	_, code4, _, status4 := r.Execute(context.Background(), "exit 7")
	if status4 != "FAILED" || code4 != 7 {
		t.Fatalf("expected FAILED exit 7, got status=%s code=%d", status4, code4)
	}
}

func TestLimitedBufferCapsOutput(t *testing.T) {
	b := &limitedBuffer{max: 16}
	_, _ = b.Write([]byte("0123456789abcdef"))
	_, _ = b.Write([]byte("overflow"))
	got := b.String()
	if !strings.HasPrefix(got, "0123456789abcdef") || !strings.Contains(got, "truncated") {
		t.Fatalf("expected truncated buffer, got %q", got)
	}
}

func TestStripANSIAndParseDocker(t *testing.T) {
	clean := stripANSI("\x1b[36mhello\x1b[39m\x1b(B\x1b[m world")
	if clean != "hello world" {
		t.Fatalf("expected clean string, got %q", clean)
	}

	containers := mapDockerAPIContainers([]dockerAPIContainer{
		{
			ID:     "abc1234567890000",
			Names:  []string{"/nginx-proxy"},
			Image:  "nginx:alpine",
			State:  "Running",
			Status: "Up 5 hours",
			Ports:  []dockerAPIPort{{PublicPort: 80, PrivatePort: 80, Type: "tcp"}},
		},
		{
			ID:     "def4567890120000",
			Names:  []string{"/postgres-db"},
			Image:  "postgres:16",
			State:  "Exited",
			Status: "Exited (0) 2 hours ago",
		},
	})
	if len(containers) != 2 {
		t.Fatalf("expected 2 containers, got %d", len(containers))
	}
	if containers[0].Name != "nginx-proxy" || containers[0].State != "running" || containers[0].Ports != "80->80/tcp" {
		t.Fatalf("unexpected container[0]: %+v", containers[0])
	}
	if containers[1].Name != "postgres-db" || containers[1].State != "exited" {
		t.Fatalf("unexpected container[1]: %+v", containers[1])
	}
}
