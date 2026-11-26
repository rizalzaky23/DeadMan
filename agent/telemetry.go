package main

import (
	"context"
	"encoding/json"
	"fmt"
	"math"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"
)

// DockerContainer represents a single Docker container's state on the host.
type DockerContainer struct {
	ID     string `json:"id"`
	Name   string `json:"name"`
	Image  string `json:"image"`
	State  string `json:"state"`
	Status string `json:"status"`
	Ports  string `json:"ports"`
}

// TelemetryPayload matches POST /api/heartbeat in PRD Section 8.
type TelemetryPayload struct {
	NodeID           string            `json:"node_id"`
	Hostname         string            `json:"hostname"`
	Timestamp        int64             `json:"timestamp"`
	UptimeSec        int64             `json:"uptime_sec"`
	CPUPercent       float64           `json:"cpu_percent"`
	LoadAvg1m        float64           `json:"load_avg_1m"`
	RAMPercent       float64           `json:"ram_percent"`
	DiskRootPercent  float64           `json:"disk_root_percent"`
	EfivarsPercent   float64           `json:"efivars_percent"`
	TempCPUC         float64           `json:"temp_cpu_c"`
	TempSSDC         float64           `json:"temp_ssd_c"`
	TempGPUC         float64           `json:"temp_gpu_c"`
	ACOnline         bool              `json:"ac_online"`
	BatteryPresent   bool              `json:"battery_present"`
	OfflineStartedAt *int64            `json:"offline_started_at,omitempty"`
	Containers       []DockerContainer `json:"containers,omitempty"`
}

type cpuSample struct {
	total uint64
	idle  uint64
}

type Collector struct {
	prevCPU *cpuSample
}

func (c *Collector) Collect(nodeID string) TelemetryPayload {
	hostname, _ := os.Hostname()
	if nodeID == "" {
		nodeID = hostname
	}

	cpuPct := c.readCPUPercent()
	tempCPU, tempGPU, tempSSD := readTemperatures()
	acOnline, batteryPresent := readPowerSupply()

	return TelemetryPayload{
		NodeID:          nodeID,
		Hostname:        hostname,
		Timestamp:       time.Now().UnixMilli(),
		UptimeSec:       readUptimeSec(),
		CPUPercent:      round1(cpuPct),
		LoadAvg1m:       round2(readLoadAvg1m()),
		RAMPercent:      round1(readRAMPercent()),
		DiskRootPercent: round1(readMountPercent("/")),
		EfivarsPercent:  round1(readMountPercent("/sys/firmware/efi/efivars")),
		TempCPUC:        round1(tempCPU),
		TempSSDC:        round1(tempSSD),
		TempGPUC:        round1(tempGPU),
		ACOnline:        acOnline,
		BatteryPresent:  batteryPresent,
		Containers:      readDockerContainers(),
	}
}

type dockerAPIPort struct {
	PrivatePort int    `json:"PrivatePort"`
	PublicPort  int    `json:"PublicPort"`
	Type        string `json:"Type"`
}

type dockerAPIContainer struct {
	ID     string          `json:"Id"`
	Names  []string        `json:"Names"`
	Image  string          `json:"Image"`
	State  string          `json:"State"`
	Status string          `json:"Status"`
	Ports  []dockerAPIPort `json:"Ports"`
}

// readDockerContainers queries /var/run/docker.sock directly via stdlib net/http
// to avoid spawning the heavy docker CLI binary every 15s inside the systemd cgroup.
func readDockerContainers() []DockerContainer {
	const sockPath = "/var/run/docker.sock"
	if _, err := os.Stat(sockPath); err != nil {
		return nil
	}
	transport := &http.Transport{
		DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
			var d net.Dialer
			return d.DialContext(ctx, "unix", sockPath)
		},
	}
	defer transport.CloseIdleConnections()

	client := &http.Client{Transport: transport, Timeout: 2 * time.Second}
	resp, err := client.Get("http://unix/containers/json?all=1")
	if err != nil {
		return nil
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil
	}

	var raw []dockerAPIContainer
	if err := json.NewDecoder(resp.Body).Decode(&raw); err != nil {
		return nil
	}
	return mapDockerAPIContainers(raw)
}

func mapDockerAPIContainers(raw []dockerAPIContainer) []DockerContainer {
	list := make([]DockerContainer, 0, len(raw))
	for _, c := range raw {
		name := c.ID
		if len(c.Names) > 0 {
			name = strings.TrimPrefix(c.Names[0], "/")
		}
		shortID := c.ID
		if len(shortID) > 12 {
			shortID = shortID[:12]
		}
		var portParts []string
		for _, p := range c.Ports {
			if p.PublicPort > 0 {
				portParts = append(portParts, fmt.Sprintf("%d->%d/%s", p.PublicPort, p.PrivatePort, p.Type))
			}
		}
		list = append(list, DockerContainer{
			ID:     shortID,
			Name:   name,
			Image:  c.Image,
			State:  strings.ToLower(c.State),
			Status: c.Status,
			Ports:  strings.Join(portParts, ", "),
		})
	}
	return list
}

func readUptimeSec() int64 {
	raw, err := os.ReadFile("/proc/uptime")
	if err != nil {
		return 0
	}
	fields := strings.Fields(string(raw))
	if len(fields) == 0 {
		return 0
	}
	v, _ := strconv.ParseFloat(fields[0], 64)
	return int64(v)
}

func readLoadAvg1m() float64 {
	raw, err := os.ReadFile("/proc/loadavg")
	if err != nil {
		return 0
	}
	fields := strings.Fields(string(raw))
	if len(fields) == 0 {
		return 0
	}
	v, _ := strconv.ParseFloat(fields[0], 64)
	return v
}

func (c *Collector) readCPUPercent() float64 {
	sample, ok := readCPUSample()
	if !ok {
		return 0
	}
	if c.prevCPU == nil {
		c.prevCPU = &sample
		return 0
	}
	deltaTotal := sample.total - c.prevCPU.total
	deltaIdle := sample.idle - c.prevCPU.idle
	c.prevCPU = &sample
	if deltaTotal == 0 {
		return 0
	}
	used := float64(deltaTotal - deltaIdle)
	return (used / float64(deltaTotal)) * 100.0
}

func readCPUSample() (cpuSample, bool) {
	raw, err := os.ReadFile("/proc/stat")
	if err != nil {
		return cpuSample{}, false
	}
	for _, line := range strings.Split(string(raw), "\n") {
		if !strings.HasPrefix(line, "cpu ") {
			continue
		}
		fields := strings.Fields(line)
		if len(fields) < 5 {
			return cpuSample{}, false
		}
		var total, idle uint64
		for i, f := range fields[1:] {
			val, _ := strconv.ParseUint(f, 10, 64)
			total += val
			if i == 3 || i == 4 { // idle + iowait
				idle += val
			}
		}
		return cpuSample{total: total, idle: idle}, true
	}
	return cpuSample{}, false
}

func readRAMPercent() float64 {
	raw, err := os.ReadFile("/proc/meminfo")
	if err != nil {
		return 0
	}
	var totalKB, availKB uint64
	for _, line := range strings.Split(string(raw), "\n") {
		if strings.HasPrefix(line, "MemTotal:") {
			totalKB = parseMeminfoKB(line)
		} else if strings.HasPrefix(line, "MemAvailable:") {
			availKB = parseMeminfoKB(line)
		}
	}
	if totalKB == 0 || availKB >= totalKB {
		return 0
	}
	return (float64(totalKB-availKB) / float64(totalKB)) * 100.0
}

func parseMeminfoKB(line string) uint64 {
	fields := strings.Fields(line)
	if len(fields) < 2 {
		return 0
	}
	v, _ := strconv.ParseUint(fields[1], 10, 64)
	return v
}

func readMountPercent(path string) float64 {
	var st syscall.Statfs_t
	if err := syscall.Statfs(path, &st); err != nil || st.Blocks == 0 {
		return 0
	}
	used := st.Blocks - st.Bfree
	return (float64(used) / float64(st.Blocks)) * 100.0
}

func readTemperatures() (cpuC, gpuC, ssdC float64) {
	hwmons, _ := filepath.Glob("/sys/class/hwmon/hwmon*")
	for _, dir := range hwmons {
		nameBytes, err := os.ReadFile(filepath.Join(dir, "name"))
		if err != nil {
			continue
		}
		name := strings.TrimSpace(string(nameBytes))
		switch name {
		case "coretemp":
			if v := readMilliTemp(filepath.Join(dir, "temp1_input")); v > 0 {
				cpuC = v
			}
		case "dell_smm":
			if cpuC == 0 {
				cpuC = readMilliTemp(filepath.Join(dir, "temp1_input"))
			}
			if v := readMilliTemp(filepath.Join(dir, "temp3_input")); v > 0 {
				gpuC = v
			}
		case "radeon", "amdgpu":
			if v := readMilliTemp(filepath.Join(dir, "temp1_input")); v > 0 {
				gpuC = v
			}
		case "drivetemp":
			if v := readMilliTemp(filepath.Join(dir, "temp1_input")); v > 0 {
				ssdC = v
			}
		}
	}
	if cpuC == 0 {
		zones, _ := filepath.Glob("/sys/class/thermal/thermal_zone*/temp")
		for _, z := range zones {
			if v := readMilliTemp(z); v > cpuC {
				cpuC = v
			}
		}
	}
	if ssdC == 0 {
		// shortcut: smartctl spawns a subprocess only as fallback when kernel drivetemp is absent.
		ssdC = readSSDTempSmartctl(diskDevice())
	}
	return cpuC, gpuC, ssdC
}

func diskDevice() string {
	if dev := strings.TrimSpace(os.Getenv("SENTINEL_DISK_DEVICE")); dev != "" {
		return dev
	}
	return "/dev/sda"
}

func readMilliTemp(path string) float64 {
	raw, err := os.ReadFile(path)
	if err != nil {
		return 0
	}
	v, err := strconv.ParseFloat(strings.TrimSpace(string(raw)), 64)
	if err != nil {
		return 0
	}
	if v > 1000 {
		return v / 1000.0
	}
	return v
}

func readSSDTempSmartctl(device string) float64 {
	if _, err := exec.LookPath("smartctl"); err != nil {
		return 0
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, "smartctl", "-A", device).Output()
	if err != nil {
		return 0
	}
	for _, line := range strings.Split(string(out), "\n") {
		if strings.Contains(line, "Temperature_Celsius") {
			fields := strings.Fields(line)
			if len(fields) >= 10 {
				if v, err := strconv.ParseFloat(fields[9], 64); err == nil {
					return v
				}
			}
		}
	}
	return 0
}

func readPowerSupply() (acOnline bool, batteryPresent bool) {
	entries, err := os.ReadDir("/sys/class/power_supply")
	if err != nil {
		return false, false
	}
	for _, entry := range entries {
		dir := filepath.Join("/sys/class/power_supply", entry.Name())
		typeRaw, _ := os.ReadFile(filepath.Join(dir, "type"))
		supplyType := strings.TrimSpace(string(typeRaw))
		if supplyType == "Mains" || strings.HasPrefix(entry.Name(), "AC") {
			onlineRaw, _ := os.ReadFile(filepath.Join(dir, "online"))
			if strings.TrimSpace(string(onlineRaw)) == "1" {
				acOnline = true
			}
		}
		if supplyType == "Battery" || strings.HasPrefix(entry.Name(), "BAT") {
			batteryPresent = true
		}
	}
	return acOnline, batteryPresent
}

func round1(v float64) float64 {
	return math.Round(v*10) / 10
}

func round2(v float64) float64 {
	return math.Round(v*100) / 100
}
