package android

import (
	"context"
	"log"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

// A spare is a booted, frozen instance that a new name takes over, so a new Android is a thaw away. Its name is
// none a user can give, so it never shows in a list.
const spareName = ".spare"

// Set by the first start in this VM's life: until someone wants Android, a spare would only cost them memory.
var wantSpare bool

// handOutSpare gives the running spare a user's name; its slot, and so its address and adb port, come with it.
func handOutSpare(name string) (bool, error) {
	spare, err := read(spareName)
	if _, running := runningPid(spareName); err != nil || !running {
		return false, nil
	}
	if err := os.Rename(spare.directory(), filepath.Join(home, "instances", name)); err != nil {
		return false, err
	}
	state.Lock()
	instances[name] = instances[spareName]
	delete(instances, spareName)
	state.Unlock()
	spare.Name, spare.Running = name, true
	if err := spare.save(); err != nil {
		return true, err
	}
	wantSpare = true
	go func() {
		lifecycle.Lock()
		defer lifecycle.Unlock()
		keepSpare()
	}()
	if err := mergeFast(); err != nil {
		return true, err
	}
	return true, thaw(spare)
}

// keepSpare boots the next spare, from the template, unless one runs or nobody has asked for Android yet.
// The caller holds the lifecycle lock.
func keepSpare() {
	if _, running := runningPid(spareName); running || !wantSpare {
		return
	}
	spare, err := read(spareName)
	if err != nil {
		spare, err = create(spareName)
	}
	if err == nil {
		err = boot(spare)
	}
	if err != nil {
		log.Printf("Android spare: %v", err)
	}
}

// afterBoot runs once a cold boot is done: the image's first /data becomes the template, a spare is frozen
// until it is handed out, and an instance the user started gets a spare booted behind it.
func afterBoot(instance Instance, found *running, fresh bool) {
	if !waitForBoot(instance) {
		return
	}
	lifecycle.Lock()
	defer lifecycle.Unlock()
	state.Lock()
	name, current := nameOf(found)
	state.Unlock()
	if !current || name != instance.Name {
		return
	}
	spare := name == spareName
	if fresh && !hasTemplate() {
		if err := keepTemplate(instance, spare); err != nil {
			log.Printf("Android template from %s: %v", name, err)
		}
	}
	if !spare {
		keepSpare()
	} else if err := freezeAndCompress(instance); err != nil {
		log.Printf("Android spare: %v", err)
	}
}

func keepTemplate(instance Instance, staysFrozen bool) error {
	if err := os.WriteFile(filepath.Join(instance.cgroupFiles(), "cgroup.freeze"), []byte("1"), 0); err != nil {
		return err
	}
	err := makeTemplate(instance)
	if !staysFrozen {
		thaw(instance)
	}
	return err
}

func waitForBoot(instance Instance) bool {
	for deadline := time.Now().Add(2 * time.Minute); time.Now().Before(deadline); time.Sleep(250 * time.Millisecond) {
		if _, running := runningPid(instance.Name); !running {
			return false
		}
		ask, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		output, err := exec.CommandContext(ask, runc, "--root", runcRoot, "exec", instance.containerID(),
			"/system/bin/getprop", "sys.boot_completed").Output()
		cancel()
		if err == nil && strings.TrimSpace(string(output)) == "1" {
			return true
		}
	}
	return false
}
