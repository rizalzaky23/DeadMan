package main

import (
	"bytes"
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"
)

func main() {
	postMortemMode := flag.Bool("post-mortem", false, "Run boot post-mortem analyzer once and exit")
	flag.Parse()

	cloudURL := strings.TrimRight(os.Getenv("SENTINEL_CLOUD_URL"), "/")
	token := os.Getenv("SENTINEL_AGENT_TOKEN")
	nodeID := os.Getenv("SENTINEL_NODE_ID")
	if nodeID == "" {
		nodeID, _ = os.Hostname()
	}
	bufferPath := os.Getenv("SENTINEL_BUFFER_PATH")
	if bufferPath == "" {
		bufferPath = "/var/lib/sentinel/offline_buffer.json"
	}

	intervalSec := 15
	if raw := os.Getenv("SENTINEL_INTERVAL_SEC"); raw != "" {
		if parsed, err := strconv.Atoi(raw); err == nil && parsed >= 5 {
			intervalSec = parsed
		}
	}

	if cloudURL == "" || token == "" {
		log.Fatal("SENTINEL_CLOUD_URL and SENTINEL_AGENT_TOKEN must be set")
	}

	client := &http.Client{Timeout: 5 * time.Second}

	if *postMortemMode {
		payload := RunPostMortem(nodeID)
		for attempt := 1; attempt <= 3; attempt++ {
			if err := postJSON(client, cloudURL+"/api/incident/post-mortem", token, payload); err != nil {
				log.Printf("post-mortem attempt %d failed: %v", attempt, err)
				time.Sleep(time.Duration(attempt*2) * time.Second)
				continue
			}
			log.Printf("post-mortem uploaded: cause=%s evidence=%d", payload.ConfirmedCause, len(payload.EvidenceLogs))
			return
		}
		os.Exit(1)
	}

	collector := &Collector{}
	// Prime CPU delta baseline before first heartbeat.
	collector.Collect(nodeID)
	time.Sleep(500 * time.Millisecond)

	sendBeat := func() {
		payload := collector.Collect(nodeID)
		buf, _ := ReadOutage(bufferPath)
		if buf != nil {
			started := buf.StartedAt
			payload.OfflineStartedAt = &started
		}
		if err := postJSON(client, cloudURL+"/api/heartbeat", token, payload); err != nil {
			log.Printf("heartbeat failed: %v", err)
			_ = RecordOutageStart(bufferPath, time.Now().UnixMilli())
			return
		}
		if buf != nil {
			_ = ClearOutage(bufferPath)
			log.Printf("reconciled local network drop started_at=%d", buf.StartedAt)
		}
	}

	sendBeat()

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	if strings.EqualFold(os.Getenv("SENTINEL_TERMINAL_ENABLED"), "true") {
		termUser := strings.TrimSpace(os.Getenv("SENTINEL_TERMINAL_USER"))
		if termUser == "" {
			termUser = "rizal"
		}
		go startTerminalPoller(ctx, client, cloudURL, token, nodeID, termUser)
	}

	ticker := time.NewTicker(time.Duration(intervalSec) * time.Second)
	defer ticker.Stop()

	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM)

	for {
		select {
		case <-ticker.C:
			sendBeat()
		case sig := <-sigCh:
			cancel()
			log.Printf("stopping sentinel-agent on signal %s", sig)
			return
		}
	}
}

func postJSON(client *http.Client, url, token string, body any) error {
	raw, err := json.Marshal(body)
	if err != nil {
		return err
	}
	req, err := http.NewRequest(http.MethodPost, url, bytes.NewReader(raw))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+token)

	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()

	if resp.StatusCode >= 300 {
		return fmt.Errorf("unexpected status %d", resp.StatusCode)
	}
	return nil
}
