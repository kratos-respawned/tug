package android

import (
	"bufio"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"os/exec"
	"strings"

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
	case len(words) == 2 && words[0] == "freeze":
		return "ok", locked(freeze, words[1])
	case len(words) == 2 && words[0] == "thaw":
		return "ok", locked(thawNamed, words[1])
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
		file, err := os.CreateTemp(runcRoot, "exec-*.json")
		if err != nil {
			return nil, nil, err
		}
		defer file.Close()
		spec := struct {
			process
			Terminal bool `json:"terminal"`
		}{process{Args: args, Env: append([]string{"TERM=" + term}, shellEnv...), Cwd: "/",
			Capabilities: capabilities{androidCapabilities, androidCapabilities, androidCapabilities}}, asked.Terminal}
		if err := json.NewEncoder(file).Encode(spec); err != nil {
			return nil, nil, err
		}
		command := exec.Command(runc, "--root", runcRoot, "exec", "--process", file.Name(), instance.containerID())
		return command, func() { os.Remove(file.Name()) }, nil
	})
}
