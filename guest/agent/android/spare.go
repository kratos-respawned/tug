package android

import (
	"context"
	"fmt"
	"log"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"tug/gui"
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
	gui.RenameAndroid(spareName, name)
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
	provisioned := fresh && provision(instance)
	if !waitFor(instance, "/system/bin/getprop", "sys.boot_completed") {
		return
	}
	makesTemplate := provisioned && !hasTemplate()
	if makesTemplate {
		// SettingsProvider may put off writing the marks for 2 s, and finishing the boot writes more.
		time.Sleep(5 * time.Second)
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
	if makesTemplate && !hasTemplate() {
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

// provision marks a first boot as set up, which the setup wizard would do: until then Settings exits as it opens.
// It runs as soon as SettingsProvider answers, seconds before sys.boot_completed, so an app opened the moment the
// boot completes finds the instance set up.
func provision(instance Instance) bool {
	for _, setting := range [][]string{{"global", "device_provisioned"}, {"secure", "user_setup_complete"}} {
		put := fmt.Sprintf("/system/bin/settings put %s %s 1 && echo 1", setting[0], setting[1])
		if !waitFor(instance, "/system/bin/sh", "-c", put) {
			log.Printf("Android %s: %s not set", instance.Name, setting[1])
			return false
		}
	}
	return true
}

// waitFor runs a command in the instance until it prints 1.
func waitFor(instance Instance, command ...string) bool {
	for deadline := time.Now().Add(2 * time.Minute); time.Now().Before(deadline); time.Sleep(250 * time.Millisecond) {
		if _, running := runningPid(instance.Name); !running {
			return false
		}
		if output, err := runIn(instance, command...); err == nil && output == "1" {
			return true
		}
	}
	return false
}

func runIn(instance Instance, command ...string) (string, error) {
	ask, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	output, err := exec.CommandContext(ask, runc, append([]string{"--root", runcRoot, "exec", instance.containerID()}, command...)...).Output()
	return strings.TrimSpace(string(output)), err
}
