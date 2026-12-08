package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"net"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"golang.org/x/sys/unix"
)

const (
	guiLabel  = "tug.gui"
	guiSocket = "/run/tug/gui.sock"
	// Docker's /dev/shm unless --shm-size says otherwise. Chromium and Electron crash in it.
	dockerShmSize = 64 << 20
	guiShmSize    = 1 << 30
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

// growShm gives a GUI container the /dev/shm `tug app run --image` gives, when it has Docker's default size. A
// private /dev/shm is a tmpfs in the bundle; a shareable one is dockerd's tmpfs, bound in, which is grown in place.
func growShm(config map[string]any) error {
	mounts, _ := config["mounts"].([]any)
	for _, entry := range mounts {
		mount, _ := entry.(map[string]any)
		if mount["destination"] != "/dev/shm" {
			continue
		}
		switch mount["type"] {
		case "tmpfs":
			options, _ := mount["options"].([]any)
			for i, option := range options {
				if option == "size="+strconv.Itoa(dockerShmSize) {
					options[i] = "size=" + strconv.Itoa(guiShmSize)
				}
			}
		case "bind":
			source, _ := mount["source"].(string)
			var stat unix.Statfs_t
			if unix.Statfs(source, &stat) != nil || stat.Blocks*uint64(stat.Bsize) != dockerShmSize {
				continue
			}
			if err := unix.Mount("", source, "", unix.MS_REMOUNT, "size="+strconv.Itoa(guiShmSize)); err != nil {
				return fmt.Errorf("/dev/shm: %w", err)
			}
		}
	}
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
