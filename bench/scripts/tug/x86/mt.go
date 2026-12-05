// Multithreaded checks for an x86 translator. Each round runs many goroutines on all CPUs and checks
// results that a wrong memory order or a lost atomic would break. Prints one line per round, exits 1 on a fault.
package main

import (
	"crypto/sha256"
	"fmt"
	"os"
	"runtime"
	"sync"
	"sync/atomic"
	"time"
)

const workers = 64

func counters() error {
	var atomicCount int64
	var lockedCount int64
	var lock sync.Mutex
	var wait sync.WaitGroup
	for w := 0; w < workers; w++ {
		wait.Add(1)
		go func() {
			defer wait.Done()
			for i := 0; i < 50_000; i++ {
				atomic.AddInt64(&atomicCount, 1)
				lock.Lock()
				lockedCount++
				lock.Unlock()
			}
		}()
	}
	wait.Wait()
	if atomicCount != workers*50_000 || lockedCount != workers*50_000 {
		return fmt.Errorf("counters %d and %d, want %d", atomicCount, lockedCount, workers*50_000)
	}
	return nil
}

// Message passing that x86 code gets right only with x86 ordering: on amd64 atomic.Load is a plain
// load, so the reader sees the payload only because loads are not reordered with older loads.
func messages() error {
	type slot struct {
		payload [8]int64
		ready   int64
	}
	var faults int64
	var wait sync.WaitGroup
	for pair := 0; pair < runtime.NumCPU()/2; pair++ {
		wait.Add(2)
		slots := make([]slot, 100_000)
		go func() {
			defer wait.Done()
			for i := range slots {
				for j := range slots[i].payload {
					slots[i].payload[j] = int64(i*8 + j)
				}
				atomic.StoreInt64(&slots[i].ready, 1)
			}
		}()
		go func() {
			defer wait.Done()
			for i := range slots {
				// Without asynchronous preemption a loop with no calls would hold off the garbage collector.
				for spins := 1; atomic.LoadInt64(&slots[i].ready) == 0; spins++ {
					if spins%(1<<20) == 0 {
						runtime.Gosched()
					}
				}
				for j := range slots[i].payload {
					if slots[i].payload[j] != int64(i*8+j) {
						atomic.AddInt64(&faults, 1)
					}
				}
			}
		}()
	}
	wait.Wait()
	if faults != 0 {
		return fmt.Errorf("%d payload words read before they were written", faults)
	}
	return nil
}

func channels() error {
	work := make(chan []byte, 256)
	sums := make(chan [32]byte, 256)
	var wait sync.WaitGroup
	for w := 0; w < workers; w++ {
		wait.Add(1)
		go func() {
			defer wait.Done()
			for block := range work {
				sums <- sha256.Sum256(block)
			}
		}()
	}
	block := make([]byte, 64<<10)
	for i := range block {
		block[i] = byte(i * 7)
	}
	want := sha256.Sum256(block)
	go func() {
		for i := 0; i < 4000; i++ {
			work <- block
		}
		close(work)
		wait.Wait()
		close(sums)
	}()
	count := 0
	for sum := range sums {
		if sum != want {
			return fmt.Errorf("sha256 of the same block differed")
		}
		count++
	}
	if count != 4000 {
		return fmt.Errorf("%d sums, want 4000", count)
	}
	return nil
}

func main() {
	seconds := 0
	if len(os.Args) > 1 {
		fmt.Sscan(os.Args[1], &seconds)
	}
	start := time.Now()
	for round := 1; ; round++ {
		roundStart := time.Now()
		for name, check := range map[string]func() error{"counters": counters, "messages": messages, "channels": channels} {
			if err := check(); err != nil {
				fmt.Printf("round %d FAIL %s: %v\n", round, name, err)
				os.Exit(1)
			}
		}
		fmt.Printf("round %d ok in %.2f s (%s, %d CPUs)\n", round, time.Since(roundStart).Seconds(), runtime.GOARCH, runtime.NumCPU())
		if time.Since(start) >= time.Duration(seconds)*time.Second {
			return
		}
	}
}
