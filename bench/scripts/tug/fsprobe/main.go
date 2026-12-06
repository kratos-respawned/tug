// fsprobe runs in a container on a bind mount.
//
//	fsprobe latency <dir> <files> <threads>   time of each step of create, write, close, stat, unlink
//	fsprobe visible <dir> <files> <host:port> tell a listener on the Mac before and after each create
//	fsprobe burst <dir> <files> <host:port>   create all files, then tell the listener once
//	fsprobe held <dir> <files> <host:port>    write without closing, tell the listener, then append and wait
//	fsprobe trip <dir> <count>                time of the cheapest request that reaches the Mac
package main

import (
	"fmt"
	"net"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strconv"
	"sync"
	"syscall"
	"time"
)

var steps = []string{"stat missing", "create", "write 1k", "fstat", "close", "stat", "open read", "read", "close read", "unlink"}

func main() {
	mode, dir := os.Args[1], os.Args[2]
	files, _ := strconv.Atoi(os.Args[3])
	os.MkdirAll(dir, 0o755)
	switch mode {
	case "latency":
		threads, _ := strconv.Atoi(os.Args[4])
		latency(dir, files, threads)
	case "visible":
		visible(dir, files, os.Args[4])
	case "burst":
		burst(dir, files, os.Args[4])
	case "held":
		held(dir, files, os.Args[4])
	case "trip":
		trip(dir, files)
	}
}

func latency(dir string, files, threads int) {
	took := make([][][]time.Duration, threads)
	var all sync.WaitGroup
	start := time.Now()
	for t := 0; t < threads; t++ {
		all.Add(1)
		go func(t int) {
			defer all.Done()
			runtime.LockOSThread()
			took[t] = make([][]time.Duration, len(steps))
			data := make([]byte, 1024)
			var st syscall.Stat_t
			sub := filepath.Join(dir, strconv.Itoa(t))
			os.MkdirAll(sub, 0o755)
			for i := 0; i < files/threads; i++ {
				name := filepath.Join(sub, strconv.Itoa(i))
				step := 0
				mark := time.Now()
				lap := func() {
					now := time.Now()
					took[t][step] = append(took[t][step], now.Sub(mark))
					step++
					mark = now
				}
				syscall.Stat(name, &st)
				lap()
				fd, err := syscall.Open(name, syscall.O_CREAT|syscall.O_WRONLY|syscall.O_TRUNC, 0o644)
				if err != nil {
					panic(err)
				}
				lap()
				syscall.Write(fd, data)
				lap()
				syscall.Fstat(fd, &st)
				lap()
				syscall.Close(fd)
				lap()
				syscall.Stat(name, &st)
				lap()
				fd, _ = syscall.Open(name, syscall.O_RDONLY, 0)
				lap()
				syscall.Read(fd, data)
				lap()
				syscall.Close(fd)
				lap()
				syscall.Unlink(name)
				lap()
			}
		}(t)
	}
	all.Wait()
	fmt.Printf("%d files, %d threads, %.3f s\n", files, threads, time.Since(start).Seconds())
	for s, name := range steps {
		var merged []time.Duration
		for t := range took {
			merged = append(merged, took[t][s]...)
		}
		sort.Slice(merged, func(a, b int) bool { return merged[a] < merged[b] })
		var sum time.Duration
		for _, d := range merged {
			sum += d
		}
		fmt.Printf("  %-12s mean %7.1f us  median %7.1f  p99 %7.1f\n", name,
			float64(sum.Nanoseconds())/float64(len(merged))/1e3,
			float64(merged[len(merged)/2].Nanoseconds())/1e3, float64(merged[len(merged)*99/100].Nanoseconds())/1e3)
	}
}

func visible(dir string, files int, listener string) {
	conn, err := net.Dial("tcp", listener)
	if err != nil {
		panic(err)
	}
	conn.(*net.TCPConn).SetNoDelay(true)
	answer := make([]byte, 1)
	data := make([]byte, 4096)
	for i := 0; i < files; i++ {
		name := filepath.Join(dir, "v"+strconv.Itoa(i))
		fmt.Fprintf(conn, "before %s\n", filepath.Base(name))
		conn.Read(answer)
		fd, _ := syscall.Open(name, syscall.O_CREAT|syscall.O_WRONLY|syscall.O_TRUNC, 0o644)
		syscall.Write(fd, data)
		syscall.Close(fd)
		fmt.Fprintf(conn, "closed %s\n", filepath.Base(name))
		conn.Read(answer)
	}
}

func burst(dir string, files int, listener string) {
	conn, err := net.Dial("tcp", listener)
	if err != nil {
		panic(err)
	}
	conn.(*net.TCPConn).SetNoDelay(true)
	data := make([]byte, 4096)
	start := time.Now()
	for i := 0; i < files; i++ {
		fd, _ := syscall.Open(filepath.Join(dir, "b"+strconv.Itoa(i)), syscall.O_CREAT|syscall.O_WRONLY|syscall.O_TRUNC, 0o644)
		syscall.Write(fd, data)
		syscall.Close(fd)
	}
	fmt.Fprintf(conn, "done %d\n", files)
	fmt.Printf("%d files in %.3f s\n", files, time.Since(start).Seconds())
	conn.Read(make([]byte, 1))
}

func trip(dir string, count int) {
	var fs syscall.Statfs_t
	start := time.Now()
	for i := 0; i < count; i++ {
		syscall.Statfs(dir, &fs)
	}
	fmt.Printf("statfs %.2f us each\n", float64(time.Since(start).Nanoseconds())/float64(count)/1e3)
}

func held(dir string, files int, listener string) {
	conn, err := net.Dial("tcp", listener)
	if err != nil {
		panic(err)
	}
	conn.(*net.TCPConn).SetNoDelay(true)
	answer := make([]byte, 1)
	data := make([]byte, 4096)
	for i := 0; i < files; i++ {
		name := filepath.Join(dir, "h"+strconv.Itoa(i))
		fd, _ := syscall.Open(name, syscall.O_CREAT|syscall.O_WRONLY|syscall.O_TRUNC, 0o644)
		syscall.Write(fd, data)
		fmt.Fprintf(conn, "written %s\n", filepath.Base(name))
		conn.Read(answer)
		syscall.Write(fd, data[:100])
		var st syscall.Stat_t
		syscall.Fstat(fd, &st)
		fmt.Fprintf(conn, "appended %s %d.%09d\n", filepath.Base(name), st.Mtim.Sec, st.Mtim.Nsec)
		conn.Read(answer)
		syscall.Close(fd)
	}
}
