package x86

import (
	"fmt"
	"os"
	"strings"
)

const (
	Label = "tug.x86"
	FEX   = "fex"
	QEMU  = "qemu"
	// FEX hands a program over to QEMU when the container has QEMU here (guest/fex/patches).
	QEMUInContainer = "/dev/tug-x86/qemu-x86_64"
	QEMUInVM        = "/usr/bin/qemu-x86_64"
	// What the VM's boot registered for x86 programs, and so the default.
	defaultFile = "/run/tug/translator"
	noFEX       = "QEMU, FEX did not start"
)

// For picks the translator of a container: its label, else the VM's default. Without a working FEX every
// container runs under QEMU.
func For(labels map[string]string) (string, error) {
	fallback := Default()
	switch value := labels[Label]; {
	case !FEXWorks():
		return QEMU, nil
	case value == "":
		return fallback, nil
	case value == FEX || value == QEMU:
		return value, nil
	default:
		return "", fmt.Errorf("label %s=%s: use %s or %s", Label, value, FEX, QEMU)
	}
}

func Default() string {
	if strings.HasPrefix(registered(), "QEMU") {
		return QEMU
	}
	return FEX
}

func FEXWorks() bool {
	return registered() != noFEX
}

func registered() string {
	data, _ := os.ReadFile(defaultFile)
	return strings.TrimSpace(string(data))
}
