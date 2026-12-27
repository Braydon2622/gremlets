package win

import (
	"os"
	"strings"
	"sync"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"

	"gremlets/internal/aistats"
)

// How this PC is doing, for the phone's Computers screen. Everything here works without admin rights.

var (
	pGetSystemTimes       = kernel32.NewProc("GetSystemTimes")
	pGlobalMemoryStatusEx = kernel32.NewProc("GlobalMemoryStatusEx")
	pGetSystemPowerStatus = kernel32.NewProc("GetSystemPowerStatus")
	pGetTickCount64       = kernel32.NewProc("GetTickCount64")
	pGlobalLock           = kernel32.NewProc("GlobalLock")
	pGlobalUnlock         = kernel32.NewProc("GlobalUnlock")
	pOpenClipboard        = user32.NewProc("OpenClipboard")
	pCloseClipboard       = user32.NewProc("CloseClipboard")
	pGetClipboardData     = user32.NewProc("GetClipboardData")
)

type memoryStatusEx struct {
	Length               uint32
	MemoryLoad           uint32
	TotalPhys, AvailPhys uint64
	TotalPageFile        uint64
	AvailPageFile        uint64
	TotalVirtual         uint64
	AvailVirtual         uint64
	AvailExtendedVirtual uint64
}

type systemPowerStatus struct {
	ACLineStatus        byte
	BatteryFlag         byte
	BatteryLifePercent  byte
	SystemStatusFlag    byte
	BatteryLifeTime     uint32
	BatteryFullLifeTime uint32
}

func ft(f windows.Filetime) uint64 { return uint64(f.HighDateTime)<<32 | uint64(f.LowDateTime) }

// cpuMeter works out how busy the CPU was between two looks.
type cpuMeter struct {
	mu                 sync.Mutex
	idle, kernel, user uint64
	have               bool
}

func (m *cpuMeter) sample() (idle, kernel, user uint64) {
	var i, k, u windows.Filetime
	pGetSystemTimes.Call(uintptr(unsafe.Pointer(&i)), uintptr(unsafe.Pointer(&k)), uintptr(unsafe.Pointer(&u)))
	return ft(i), ft(k), ft(u)
}

// busy is the share of time not idle since the last call (the first call waits half a second to have a span).
func (m *cpuMeter) busy() float64 {
	m.mu.Lock()
	defer m.mu.Unlock()
	if !m.have {
		m.idle, m.kernel, m.user = m.sample()
		m.have = true
		time.Sleep(500 * time.Millisecond)
	}
	i, k, u := m.sample()
	di, dk, du := i-m.idle, k-m.kernel, u-m.user
	m.idle, m.kernel, m.user = i, k, u
	total := dk + du // kernel time includes idle time
	if total == 0 {
		return 0
	}
	b := 1 - float64(di)/float64(total)
	if b < 0 {
		b = 0
	}
	return b
}

var cpu cpuMeter

// machineModel is "Windows · <maker> <model>" from the BIOS info in the registry.
func machineModel() string {
	k, err := registry.OpenKey(registry.LOCAL_MACHINE, `HARDWARE\DESCRIPTION\System\BIOS`, registry.QUERY_VALUE)
	if err != nil {
		return "Windows PC"
	}
	defer k.Close()
	maker, _, _ := k.GetStringValue("SystemManufacturer")
	product, _, _ := k.GetStringValue("SystemProductName")
	name := strings.TrimSpace(strings.TrimSpace(maker) + " " + strings.TrimSpace(product))
	if name == "" || strings.Contains(strings.ToLower(name), "to be filled") {
		return "Windows PC"
	}
	return "Windows · " + name
}

// computerStat reads how the PC is doing. id is this PC's stable id (kept in the settings).
func computerStat(id string) aistats.Computer {
	name := os.Getenv("COMPUTERNAME")
	if h, err := os.Hostname(); err == nil && h != "" {
		name = h
	}
	c := aistats.Computer{ID: id, Name: name, Model: machineModel()}
	c.CPU = cpu.busy()
	switch { // no temperature without admin rights: judge heat from how hard it's working
	case c.CPU >= 0.9:
		c.Thermal = 2
	case c.CPU >= 0.7:
		c.Thermal = 1
	}
	ms := memoryStatusEx{}
	ms.Length = uint32(unsafe.Sizeof(ms))
	if r, _, _ := pGlobalMemoryStatusEx.Call(uintptr(unsafe.Pointer(&ms))); r != 0 {
		c.Memory = float64(ms.MemoryLoad) / 100
	}
	var ps systemPowerStatus
	if r, _, _ := pGetSystemPowerStatus.Call(uintptr(unsafe.Pointer(&ps))); r != 0 && ps.BatteryFlag != 128 && ps.BatteryFlag != 255 && ps.BatteryLifePercent <= 100 {
		pct := int(ps.BatteryLifePercent)
		charging := ps.ACLineStatus == 1
		c.BatteryPercent, c.Charging = &pct, &charging
	}
	if ms, _, _ := pGetTickCount64.Call(); ms != 0 {
		c.UptimeHours = float64(ms) / 3.6e6
	}
	return c
}

// clipboardText is the text on the clipboard ("" if there's none).
func clipboardText(owner uintptr) string {
	if r, _, _ := pOpenClipboard.Call(owner); r == 0 {
		return ""
	}
	defer pCloseClipboard.Call()
	h, _, _ := pGetClipboardData.Call(13) // CF_UNICODETEXT
	if h == 0 {
		return ""
	}
	p, _, _ := pGlobalLock.Call(h)
	if p == 0 {
		return ""
	}
	defer pGlobalUnlock.Call(h)
	return windows.UTF16PtrToString(*(**uint16)(unsafe.Pointer(&p))) // p is memory GlobalLock pinned, not Go memory
}
