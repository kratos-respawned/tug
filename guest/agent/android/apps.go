package android

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"log"
	"os/exec"
	"slices"
	"strings"
	"time"

	"golang.org/x/sys/unix"

	"tug/gui"
)

// The helper in Android (guest/android/apps), run with app_process the way scrcpy's server runs: no APK to install.
// ART needs the boot classpath, which only init's services have, so it is taken from zygote's environment.
var helper = []string{"/system/bin/sh", "-c", `for setting in $(tr '\0' '\n' < /proc/$(pidof zygote64)/environ | grep CLASSPATH=); do
	export "$setting"
done
exec app_process /system/bin dev.tug.apps.Apps "$@"`, "helper"}

const (
	helperClasspath = "CLASSPATH=/system/framework/tug-apps.jar"
	// packages.xml is written twice in a row on an install: settle before reading the apps again.
	packagesSettle = time.Second
)

type launcherActivity struct {
	Package  string `json:"package"`
	Activity string `json:"activity"`
	Name     string `json:"name"`
	Icon     string `json:"icon"`
}

// watchApps tells tugd an instance's launcher apps once it has booted, and again after every install or removal,
// which rewrites /data/system/packages.xml, until the instance stops.
func watchApps(name string) {
	state.Lock()
	found := instances[name]
	if found == nil || found.watchingApps {
		state.Unlock()
		return
	}
	found.watchingApps = true
	state.Unlock()
	go func() {
		instance, err := load(name)
		if err != nil || !waitFor(instance, "/system/bin/getprop", "sys.boot_completed") {
			return
		}
		inotify, err := unix.InotifyInit1(unix.IN_CLOEXEC)
		if err != nil {
			log.Print(err)
			return
		}
		changed := make(chan struct{}, 1)
		if _, err := unix.InotifyAddWatch(inotify, fmt.Sprintf("/proc/%d/root/data/system", found.pid), unix.IN_CLOSE_WRITE|unix.IN_MOVED_TO); err != nil {
			log.Printf("Android %s: packages not watched: %v", name, err)
		}
		go func() {
			events := make([]byte, 16<<10)
			for {
				n, err := unix.Read(inotify, events)
				if err != nil && err != unix.EINTR {
					return
				}
				if n > 0 && strings.Contains(string(events[:n]), "packages.xml") {
					select {
					case changed <- struct{}{}:
					default:
					}
				}
			}
		}()
		defer unix.Close(inotify)
		for {
			state.Lock()
			current, ok := nameOf(found)
			state.Unlock()
			if !ok {
				return
			}
			if instance, err := load(current); err == nil {
				publishApps(instance)
			}
			select {
			case <-found.exited:
				gui.SetAndroidApps(current, nil, nil)
				return
			case <-changed:
				time.Sleep(packagesSettle)
				select {
				case <-changed:
				default:
				}
			}
		}
	}()
}

func publishApps(instance Instance) {
	started := time.Now()
	activities, err := launcherActivities(instance)
	if err != nil {
		log.Printf("Android %s apps: %v", instance.Name, err)
		return
	}
	apps := []gui.App{}
	icons := map[string][]byte{}
	for _, activity := range activities {
		id := activity.Package + "/" + activity.Activity
		app := gui.App{Machine: instance.Name, ID: id, Name: activity.Name, Command: []string{}, WMClass: "waydroid." + activity.Package, Android: true}
		if icon, err := base64.StdEncoding.DecodeString(activity.Icon); err == nil && len(icon) > 0 {
			icons[id] = icon
			app.Icon = fmt.Sprintf("%x", sha256.Sum256(icon))[:16]
		}
		apps = append(apps, app)
	}
	gui.SetAndroidApps(instance.Name, apps, icons)
	log.Printf("Android %s: %d launcher apps in %v", instance.Name, len(apps), time.Since(started).Round(time.Millisecond))
	packages := []string{}
	for _, activity := range activities {
		if !slices.Contains(packages, activity.Package) {
			packages = append(packages, activity.Package)
		}
	}
	verifyCode(instance, packages)
}

// Android skips dexopt when it installs a debuggable app, as every debug build is, so the app checks its code at
// each cold start: 0.8 s of PagarBook's 1.1 s. verify keeps the app debuggable and skips an app compiled already.
func verifyCode(instance Instance, packages []string) {
	script := "for p in " + strings.Join(packages, " ") + "; do cmd package compile -m verify $p >/dev/null; done"
	command, done, err := execIn(instance, []string{"/system/bin/sh", "-c", script}, false)
	if err != nil {
		log.Printf("Android %s: %v", instance.Name, err)
		return
	}
	defer done()
	if output, err := command.CombinedOutput(); err != nil {
		log.Printf("Android %s: verify: %v %s", instance.Name, err, output)
	}
}

func launcherActivities(instance Instance) ([]launcherActivity, error) {
	command, done, err := execIn(instance, helper, false, helperClasspath)
	if err != nil {
		return nil, err
	}
	defer done()
	ask, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	command = exec.CommandContext(ask, command.Path, command.Args[1:]...)
	output, err := command.Output()
	if err != nil {
		return nil, err
	}
	activities := []launcherActivity{}
	return activities, json.Unmarshal(output, &activities)
}

// open answers with the session an app's windows draw in, booting the instance first if needed, and starts the
// app's activity once a host has claimed its app id, so tugd never sees its first window without a host.
func open(name, component string) (string, error) {
	instance, err := booted(name)
	if err != nil {
		return "", err
	}
	for deadline := time.Now().Add(10 * time.Second); time.Now().Before(deadline); time.Sleep(50 * time.Millisecond) {
		if session, ok := gui.AndroidSession(name); ok {
			go startWhenClaimed(instance, component)
			return encode(session)
		}
	}
	return "", fmt.Errorf("Android %s has no window session", name)
}

func startWhenClaimed(instance Instance, component string) {
	appID := "waydroid." + strings.Split(component, "/")[0]
	for deadline := time.Now().Add(5 * time.Second); time.Now().Before(deadline); time.Sleep(20 * time.Millisecond) {
		if session, ok := gui.AndroidSession(instance.Name); ok && slices.Contains(session.Claims, appID) {
			break
		}
	}
	command, done, err := execIn(instance, []string{"/system/bin/am", "start", "-n", component}, false)
	if err != nil {
		log.Printf("Android %s: %v", instance.Name, err)
		return
	}
	defer done()
	if output, err := command.CombinedOutput(); err != nil || strings.Contains(string(output), "Error") {
		log.Printf("Android %s: am start %s: %s", instance.Name, component, strings.TrimSpace(string(output)))
	}
}
