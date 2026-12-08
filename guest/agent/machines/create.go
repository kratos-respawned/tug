package machines

import (
	"archive/tar"
	"bufio"
	"bytes"
	"context"
	"crypto/rand"
	"embed"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"io/fs"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"syscall"
	"time"

	"tug/clock"
	"tug/gui"
)

//go:embed images/*.Dockerfile
var dockerfiles embed.FS

var validUser = regexp.MustCompile(`^[a-z_][a-z0-9_-]{0,31}$`)

var terminalColors = regexp.MustCompile("\x1b\\[[0-9;]*m")

var docker = &http.Client{Transport: &http.Transport{
	DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
		return (&net.Dialer{}).DialContext(ctx, "unix", "/var/run/docker.sock")
	},
}}

func create(name, image, arch, owner, clockSetting string) error {
	if !validName.MatchString(name) {
		return fmt.Errorf("%q is not a machine name: use lowercase letters, digits and dashes", name)
	}
	if arch != "arm64" && arch != "amd64" {
		return fmt.Errorf("%q is not an architecture: use arm64 or amd64", arch)
	}
	if !validUser.MatchString(owner) {
		return fmt.Errorf("%q cannot be a Linux user name", owner)
	}
	if clockSetting != "" {
		if _, err := clock.Offset(clockSetting, time.Now()); err != nil {
			return err
		}
	}
	family, err := familyOf(image)
	if err != nil {
		return err
	}
	if family == "arch" && arch == "arm64" {
		return fmt.Errorf("the official archlinux image is amd64 only: add --arch amd64")
	}
	dockerfile, err := dockerfiles.ReadFile("images/" + family + ".Dockerfile")
	if err != nil {
		return err
	}
	// Searchable, so that a machine's root, an unprivileged id in the VM, can reach its root filesystem.
	if err := os.MkdirAll(home, 0o711); err != nil {
		return err
	}
	if err := os.Mkdir(directory(name), 0o711); os.IsExist(err) {
		return fmt.Errorf("a machine named %s exists", name)
	} else if err != nil {
		return err
	}
	machine := Machine{Name: name, Image: image, Arch: arch, User: owner, Clock: clockSetting}
	if err := buildRootfs(machine, dockerfile); err != nil {
		os.RemoveAll(directory(name))
		return err
	}
	if err := machine.save(); err != nil {
		return err
	}
	gui.MachinesChanged()
	return nil
}

func buildRootfs(machine Machine, dockerfile []byte) error {
	tag := "tug-machine-" + machine.Name
	platform := "linux/" + machine.Arch
	defer dockerCall("DELETE", "/images/"+tag+"?force=1", nil, nil)
	if err := build(dockerfile, tag, platform, map[string]string{"IMAGE": machine.Image, "USER": machine.User}); err != nil {
		return err
	}
	var created struct{ Id string }
	request, _ := json.Marshal(map[string]any{"Image": tag, "Cmd": []string{"true"}})
	if err := dockerCall("POST", "/containers/create?platform="+url.QueryEscape(platform), bytes.NewReader(request), &created); err != nil {
		return err
	}
	defer dockerCall("DELETE", "/containers/"+created.Id+"?force=1", nil, nil)
	exported, err := docker.Get("http://docker/containers/" + created.Id + "/export")
	if err != nil {
		return err
	}
	defer exported.Body.Close()
	rootfs := filepath.Join(directory(machine.Name), "rootfs")
	if err := os.Mkdir(rootfs, 0o755); err != nil {
		return err
	}
	// GNU tar, because busybox tar drops extended attributes, and file capabilities live in them.
	unpack := exec.Command("/bin/tar", "--extract", "--preserve-permissions", "--numeric-owner",
		"--xattrs", "--xattrs-include=*", "--directory", rootfs)
	unpack.Stdin = exported.Body
	if output, err := unpack.CombinedOutput(); err != nil {
		return fmt.Errorf("unpacking %s: %v %s", machine.Image, err, output)
	}
	id := make([]byte, 16)
	rand.Read(id)
	if err := os.WriteFile(filepath.Join(rootfs, "etc/machine-id"), []byte(hex.EncodeToString(id)+"\n"), 0o444); err != nil {
		return err
	}
	if machine.Arch == "amd64" {
		if err := allowTranslatedCode(rootfs); err != nil {
			return err
		}
	}
	return shiftOwners(rootfs)
}

func shiftOwners(rootfs string) error {
	return filepath.WalkDir(rootfs, func(path string, entry fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		info, err := entry.Info()
		if err != nil {
			return err
		}
		owner := info.Sys().(*syscall.Stat_t)
		if err := os.Lchown(path, int(owner.Uid)+firstID, int(owner.Gid)+firstID); err != nil {
			return err
		}
		// chown clears the setuid and setgid bits, which sudo needs.
		if info.Mode()&(fs.ModeSetuid|fs.ModeSetgid) != 0 && info.Mode()&fs.ModeSymlink == 0 {
			return os.Chmod(path, info.Mode())
		}
		return nil
	})
}

// systemd's MemoryDenyWriteExecute also forbids the x86 translator's generated code, so those services crash.
func allowTranslatedCode(rootfs string) error {
	dropIns := filepath.Join(rootfs, "etc/systemd/system/service.d")
	if err := os.MkdirAll(dropIns, 0o755); err != nil {
		return err
	}
	return os.WriteFile(filepath.Join(dropIns, "tug-x86.conf"), []byte("[Service]\nMemoryDenyWriteExecute=no\n"), 0o644)
}

func build(dockerfile []byte, tag, platform string, arguments map[string]string) error {
	var buildContext bytes.Buffer
	archive := tar.NewWriter(&buildContext)
	archive.WriteHeader(&tar.Header{Name: "Dockerfile", Mode: 0o644, Size: int64(len(dockerfile))})
	archive.Write(dockerfile)
	archive.Close()
	encoded, _ := json.Marshal(arguments)
	query := url.Values{"t": {tag}, "platform": {platform}, "buildargs": {string(encoded)}, "rm": {"1"}, "forcerm": {"1"}}
	response, err := docker.Post("http://docker/build?"+query.Encode(), "application/x-tar", &buildContext)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	last := ""
	lines := bufio.NewScanner(response.Body)
	lines.Buffer(make([]byte, 64<<10), 1<<20)
	for lines.Scan() {
		var message struct{ Stream, Error string }
		if json.Unmarshal(lines.Bytes(), &message) != nil {
			continue
		}
		if message.Error != "" {
			reason := strings.TrimSpace(message.Error)
			if _, code, found := strings.Cut(reason, "returned a non-zero code: "); found {
				reason = "a setup command exited with " + code
			}
			return fmt.Errorf("building the machine failed: %s (last output: %s)", reason, last)
		}
		if line := strings.TrimSpace(terminalColors.ReplaceAllString(message.Stream, "")); line != "" && !strings.HasPrefix(line, "---> ") {
			last = line
		}
	}
	if response.StatusCode != http.StatusOK {
		return fmt.Errorf("building the machine failed: %s", response.Status)
	}
	return lines.Err()
}

func dockerCall(method, path string, body io.Reader, into any) error {
	request, err := http.NewRequest(method, "http://docker"+path, body)
	if err != nil {
		return err
	}
	request.Header.Set("Content-Type", "application/json")
	response, err := docker.Do(request)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	if response.StatusCode >= 300 {
		var failure struct{ Message string }
		json.NewDecoder(response.Body).Decode(&failure)
		return fmt.Errorf("%s", failure.Message)
	}
	if into == nil {
		return nil
	}
	return json.NewDecoder(response.Body).Decode(into)
}
