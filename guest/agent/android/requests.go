package android

import (
	"bufio"
	"encoding/json"
	"fmt"
	"io"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"

	"tug/gui"
	"tug/machines"
)

func Answer(words []string) (string, error) {
	switch {
	case len(words) == 1 && words[0] == "list":
		infos := []Info{}
		for _, instance := range all() {
			if instance.Name != spareName {
				infos = append(infos, instance.info())
			}
		}
		return encode(infos)
	case len(words) == 2 && words[0] == "start":
		if err := locked(start, words[1]); err != nil {
			return "", err
		}
		instance, err := load(words[1])
		if err != nil {
			return "", err
		}
		return encode(instance.info())
	case len(words) == 2 && words[0] == "stop":
		return "ok", locked(stop, words[1])
	case len(words) == 2 && words[0] == "delete":
		lifecycle.Lock()
		defer lifecycle.Unlock()
		closed, err := remove(words[1])
		if err != nil {
			return "", err
		}
		return encode(closed)
	case len(words) == 2 && words[0] == "freeze":
		return "ok", locked(freeze, words[1])
	case len(words) == 2 && words[0] == "thaw":
		return "ok", locked(thawNamed, words[1])
	case len(words) == 3 && words[0] == "open":
		return open(words[1], words[2])
	case len(words) == 3 && words[0] == "view":
		return view(words[1], words[2])
	case len(words) == 3 && words[0] == "install":
		return install(words[1], words[2])
	}
	return "", fmt.Errorf("unknown Android request %q", strings.Join(words, " "))
}

func locked(change func(string) error, name string) error {
	lifecycle.Lock()
	defer lifecycle.Unlock()
	return change(name)
}

func encode(value any) (string, error) {
	data, err := json.Marshal(value)
	return string(data), err
}

// What Waydroid's shell sets, since runc exec gives a program none of init's environment.
var shellEnv = []string{
	"PATH=/product/bin:/apex/com.android.runtime/bin:/apex/com.android.art/bin:/system_ext/bin:/system/bin:/system/xbin:/odm/bin:/vendor/bin:/vendor/xbin",
	"ANDROID_ROOT=/system", "ANDROID_DATA=/data", "ANDROID_STORAGE=/storage", "ANDROID_ART_ROOT=/apex/com.android.art",
	"ANDROID_I18N_ROOT=/apex/com.android.i18n", "ANDROID_TZDATA_ROOT=/apex/com.android.tzdata",
	"ANDROID_RUNTIME_ROOT=/apex/com.android.runtime",
}

// Shell runs a root shell or a command in a running instance, which is started or thawed first.
func Shell(request string, fromHost *bufio.Reader, host io.Writer) {
	machines.RelayShell(request, fromHost, host, func(asked machines.ShellRequest) (*exec.Cmd, func(), error) {
		if err := locked(start, asked.Name); err != nil {
			return nil, nil, err
		}
		instance, err := load(asked.Name)
		if err != nil {
			return nil, nil, err
		}
		args := asked.Command
		if len(args) == 0 {
			args = []string{"/system/bin/sh"}
		}
		term := asked.Term
		if term == "" {
			term = "xterm-256color"
		}
		return execIn(instance, args, asked.Terminal, "TERM="+term)
	})
}

// execIn runs a program in a running instance as root, with the environment Android's shell would have.
func execIn(instance Instance, args []string, terminal bool, env ...string) (*exec.Cmd, func(), error) {
	file, err := os.CreateTemp(runcRoot, "exec-*.json")
	if err != nil {
		return nil, nil, err
	}
	defer file.Close()
	spec := struct {
		process
		Terminal bool `json:"terminal"`
	}{process{Args: args, Env: append(env, shellEnv...), Cwd: "/",
		Capabilities: capabilities{androidCapabilities, androidCapabilities, androidCapabilities}}, terminal}
	if err := json.NewEncoder(file).Encode(spec); err != nil {
		os.Remove(file.Name())
		return nil, nil, err
	}
	command := exec.Command(runc, "--root", runcRoot, "exec", "--process", file.Name(), instance.containerID())
	return command, func() { os.Remove(file.Name()) }, nil
}

type pushRequest struct {
	Name    string `json:"name"`
	Package string `json:"package"`
	Message string `json:"message"`
}

var pushReply = regexp.MustCompile(`Broadcast completed: result=(-?\d+)(?:, data="(.*)")?`)

// Push hands an FCM HTTP v1 message body to the Play services stub, which sends the app the
// com.google.android.c2dm.intent.RECEIVE broadcast Firebase handles (guest/android/gms/push.sh does the same over adb).
func Push(request string) (string, error) {
	var asked pushRequest
	if err := json.Unmarshal([]byte(request), &asked); err != nil {
		return "", fmt.Errorf("unreadable push request: %w", err)
	}
	instance, err := load(asked.Name)
	if err != nil {
		return "", err
	}
	if err := locked(start, instance.Name); err != nil {
		return "", err
	}
	command, done, err := execIn(instance, []string{"/system/bin/am", "broadcast", "-n", "com.google.android.gms/dev.tug.gms.PushReceiver",
		"--es", "package", asked.Package, "--es", "message", asked.Message}, false)
	if err != nil {
		return "", err
	}
	defer done()
	output, err := command.CombinedOutput()
	return pushResult(string(output), err)
}

// pushResult reads the stub's answer: result 0 with "sent to <package>", or the reason nothing was sent.
func pushResult(output string, ran error) (string, error) {
	found := pushReply.FindStringSubmatch(output)
	switch {
	case found != nil && found[1] == "0":
		return found[2], nil
	case found != nil && found[2] != "":
		return "", fmt.Errorf("push not sent: %s", found[2])
	}
	return "", fmt.Errorf("push not sent: %s %v", strings.TrimSpace(output), ran)
}

// view opens a URL in the app Android picks for it, as a tapped link would.
func view(name, address string) (string, error) {
	instance, err := booted(name)
	if err != nil {
		return "", err
	}
	command, done, err := execIn(instance, []string{"/system/bin/am", "start", "-a", "android.intent.action.VIEW", "-d", address}, false)
	if err != nil {
		return "", err
	}
	defer done()
	output, err := command.CombinedOutput()
	switch {
	case strings.Contains(string(output), "unable to resolve Intent"):
		return "", fmt.Errorf("no app in Android %s opens %s", name, address)
	case err != nil || strings.Contains(string(output), "Error"):
		return "", fmt.Errorf("am start: %s %v", strings.TrimSpace(string(output)), err)
	}
	return "opened " + address, nil
}

// install installs an APK from the Mac's /Users into the Android instance whose apps draw in a window session,
// streaming it to Android's package manager as adb install does.
func install(sessionID, file string) (string, error) {
	location, err := url.Parse(file)
	if err != nil || location.Scheme != "file" || !strings.HasPrefix(location.Path, "/Users/") {
		return "", fmt.Errorf("not a file in /Users: %s", file)
	}
	name := ""
	for _, session := range gui.List() {
		if session.ID == sessionID {
			name = session.Android
		}
	}
	if name == "" {
		return "", fmt.Errorf("window session %s shows no Android", sessionID)
	}
	instance, err := booted(name)
	if err != nil {
		return "", err
	}
	apk, err := os.Open(location.Path)
	if err != nil {
		return "", err
	}
	defer apk.Close()
	info, err := apk.Stat()
	if err != nil {
		return "", err
	}
	command, done, err := execIn(instance, []string{"/system/bin/cmd", "package", "install", "-S", strconv.FormatInt(info.Size(), 10)}, false)
	if err != nil {
		return "", err
	}
	defer done()
	command.Stdin = apk
	output, err := command.CombinedOutput()
	if !strings.HasPrefix(strings.TrimSpace(string(output)), "Success") {
		return "", fmt.Errorf("%s not installed: %s %v", filepath.Base(location.Path), strings.TrimSpace(string(output)), err)
	}
	return "installed " + filepath.Base(location.Path), nil
}

// booted starts or thaws an instance and waits for Android to finish booting.
func booted(name string) (Instance, error) {
	if err := locked(start, name); err != nil {
		return Instance{}, err
	}
	instance, err := load(name)
	if err != nil {
		return Instance{}, err
	}
	if !waitFor(instance, "/system/bin/getprop", "sys.boot_completed") {
		return Instance{}, fmt.Errorf("Android %s did not finish booting", name)
	}
	return instance, nil
}
