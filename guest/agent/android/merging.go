package android

import (
	"os"
	"time"
)

const ksm = "/sys/kernel/mm/ksm/"

// At its default pace, 100 pages every 20 ms, ksmd takes minutes to fold a new instance into the others. It
// scans fast for a minute after an instance boots or thaws, then goes back to the slow pace.
const (
	slowMergePages = "100"
	fastMergePages = "1000"
	fastMergeTime  = time.Minute
)

var backToSlowMerging *time.Timer

// mergeFast starts ksmd, which scans only the memory BecomeInit marked. The caller holds the lifecycle lock.
func mergeFast() error {
	if err := os.WriteFile(ksm+"run", []byte("1"), 0); err != nil {
		return err
	}
	if err := os.WriteFile(ksm+"pages_to_scan", []byte(fastMergePages), 0); err != nil {
		return err
	}
	if backToSlowMerging != nil {
		backToSlowMerging.Stop()
	}
	backToSlowMerging = time.AfterFunc(fastMergeTime, func() { os.WriteFile(ksm+"pages_to_scan", []byte(slowMergePages), 0) })
	return nil
}
