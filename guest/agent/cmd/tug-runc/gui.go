package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"net"
	"path/filepath"
	"strings"
	"time"
)

const (
	guiLabel  = "tug.gui"
	guiSocket = "/run/tug/gui.sock"
)

// askAgent sends one line to the agent's GUI socket and returns its one-line answer.
func askAgent(request string) (string, error) {
	conn, err := net.DialTimeout("unix", guiSocket, time.Second)
	if err != nil {
		return "", err
	}
	defer conn.Close()
	conn.SetDeadline(time.Now().Add(10 * time.Second))
	if _, err := fmt.Fprintln(conn, request); err != nil {
		return "", err
	}
	answer, err := bufio.NewReader(conn).ReadString('\n')
	answer = strings.TrimSpace(answer)
	if err == nil && strings.HasPrefix(answer, "error: ") {
		err = fmt.Errorf("%s", strings.TrimPrefix(answer, "error: "))
	}
	return answer, err
}

// addSession gives a labelled container its own GUI session: its sockets mounted in, and the environment that
// points programs at them.
func addSession(config map[string]any, bundle string) error {
	process, _ := config["process"].(map[string]any)
	if process == nil {
		return fmt.Errorf("the container has no process")
	}
	args, _ := json.Marshal(process["args"])
	root, _ := config["root"].(map[string]any)
	rootPath, _ := root["path"].(string)
	if !filepath.IsAbs(rootPath) {
		rootPath = filepath.Join(bundle, rootPath)
	}
	linux, _ := config["linux"].(map[string]any)
	cgroup, _ := linux["cgroupsPath"].(string)
	answer, err := askAgent("container " + filepath.Base(bundle) + " " + rootPath + " " + cgroup + " " + string(args))
	if err != nil {
		return fmt.Errorf("label %s: %w", guiLabel, err)
	}
	var session struct {
		Mounts [][2]string
		Env    []string
	}
	if err := json.Unmarshal([]byte(answer), &session); err != nil {
		return err
	}
	mounts, _ := config["mounts"].([]any)
	for _, mount := range session.Mounts {
		mounts = append(mounts, map[string]any{
			"destination": mount[1],
			"type":        "bind",
			"source":      mount[0],
			"options":     []any{"rbind", "nosuid", "nodev"},
		})
	}
	config["mounts"] = mounts
	env, _ := process["env"].([]any)
	for _, entry := range session.Env {
		env = append(env, entry)
	}
	process["env"] = env
	return nil
}

func containerToDelete(args []string) (string, bool) {
	for i, arg := range args {
		if arg == "delete" && i+1 < len(args) {
			return args[len(args)-1], true
		}
	}
	return "", false
}
