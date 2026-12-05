package main

import (
	"bufio"
	"bytes"
	"encoding/binary"
	"io"
	"log"
	"os"
	"time"

	"golang.org/x/sys/unix"

	"tug/hostchange"
)

// Recursive watchers such as inotifywait -r add a watch on a new folder after its event; on a local disk
// the program that made it gives them that time before it writes inside. A batch waits at most ten times.
const (
	watchSetupTime      = 10 * time.Millisecond
	watchSetupsPerBatch = 10
)

// A batch is a frame of entries, each a flags byte and a Mac path ending in NUL; a rename is a moved-from entry right before its moved-to entry.
func applyMacChanges(input *bufio.Reader) {
	share, err := os.Open(hostchange.Share)
	if err != nil {
		log.Print(err)
		io.Copy(io.Discard, input)
		return
	}
	defer share.Close()
	var header [4]byte
	var batch []byte
	for {
		if _, err := io.ReadFull(input, header[:]); err != nil {
			return
		}
		length := int(binary.BigEndian.Uint32(header[:]))
		if cap(batch) < length {
			batch = make([]byte, length)
		}
		batch = batch[:length]
		if _, err := io.ReadFull(input, batch); err != nil {
			return
		}
		applyBatch(int(share.Fd()), batch)
	}
}

// Every path is snapshotted before any event goes out, so a watcher that reacts to the first events
// cannot look up a later path and hide its change.
func applyBatch(share int, batch []byte) {
	type entry struct {
		path   string
		flags  uint32
		cached hostchange.Cached
	}
	var entries []entry
	for len(batch) > 1 {
		end := bytes.IndexByte(batch[1:], 0)
		if end < 0 {
			break
		}
		path := string(batch[1 : 1+end])
		entries = append(entries, entry{path, uint32(batch[0]), hostchange.Snapshot(share, path)})
		batch = batch[2+end:]
	}
	var cookie uint32
	waits := 0
	for _, entry := range entries {
		if entry.flags&hostchange.MovedTo == 0 {
			cookie = 0
		}
		var newWatchedFolder bool
		var err error
		cookie, newWatchedFolder, err = hostchange.Report(share, entry.path, entry.flags, entry.cached, cookie)
		if err != nil && err != unix.ENOENT {
			log.Printf("change of %s: %v", entry.path, err)
		}
		if newWatchedFolder && waits < watchSetupsPerBatch {
			waits++
			time.Sleep(watchSetupTime)
		}
	}
}
