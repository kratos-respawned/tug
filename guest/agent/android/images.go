package android

import (
	"archive/zip"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"

	"golang.org/x/sys/unix"
)

// What Tug lays over the images, from guest/android on the root disk.
const tugLayer = "/usr/share/tug/android"

type image struct {
	kind string
	feed string
}

// arm64_only: Apple silicon runs no 32-bit ARM code, so a second, 32-bit zygote would be dead weight.
var images = []image{
	{"system", "https://ota.waydro.id/system/lineage/waydroid_arm64_only/VANILLA.json"},
	{"vendor", "https://ota.waydro.id/vendor/waydroid_arm64_only/MAINLINE.json"},
}

type release struct {
	Filename string `json:"filename"`
	SHA256   string `json:"id"`
	Size     int64  `json:"size"`
	URL      string `json:"url"`
	Datetime int64  `json:"datetime"`
}

var (
	rootOnce sync.Mutex
	rootPath string
)

// sharedRoot is Android's root for every instance: each image mounted once, read-only, with Tug's layer over it,
// so all instances read the same page cache of their libraries, dex files and boot image.
func sharedRoot() (string, error) {
	rootOnce.Lock()
	defer rootOnce.Unlock()
	root := filepath.Join(runtime, "root")
	// Mounted by an earlier agent of this boot: its layer must not change under the mount.
	if rootPath != "" || isMountPoint(root+"/vendor") {
		rootPath = root
		return root, nil
	}
	layer, err := buildLayer()
	if err != nil {
		return "", err
	}
	mounted, err := trees()
	if err != nil {
		return "", err
	}
	for _, wanted := range images {
		if mounted[wanted.kind] != "" {
			continue
		}
		path, err := installed(wanted)
		if err != nil {
			return "", err
		}
		target := filepath.Join(runtime, wanted.kind+".img")
		if err := mountOnce("-o", "ro,loop", path, target); err != nil {
			return "", fmt.Errorf("mount %s image: %w", wanted.kind, err)
		}
		mounted[wanted.kind] = target
	}
	if err := mountOnce("-t", "overlay", "-o", "lowerdir="+layer+":"+mounted["system"], "android", root); err != nil {
		return "", err
	}
	if err := mountOnce("-t", "overlay", "-o", "lowerdir="+layer+"/vendor:"+mounted["vendor"], "android-vendor", root+"/vendor"); err != nil {
		return "", err
	}
	rootPath = root
	return root, nil
}

// The DAX share "android" (spike/android/tree.sh) lets Android map its files from the Mac's file cache, not guest
// page cache (bench/android-phase1c.md).
func trees() (map[string]string, error) {
	share := filepath.Join(runtime, "tree")
	if !isMountPoint(share) {
		os.MkdirAll(share, 0o755)
		if exec.Command("mount", "-t", "virtiofs", "-o", "ro,dax=always", "android", share).Run() != nil {
			return map[string]string{}, nil
		}
	}
	mounted := map[string]string{}
	for _, wanted := range images {
		if _, err := os.Stat(filepath.Join(share, wanted.kind)); err != nil {
			return map[string]string{}, unix.Unmount(share, 0)
		}
		mounted[wanted.kind] = filepath.Join(share, wanted.kind)
	}
	return mounted, nil
}

func mountOnce(args ...string) error {
	target := args[len(args)-1]
	if err := os.MkdirAll(target, 0o755); err != nil {
		return err
	}
	if isMountPoint(target) {
		return nil
	}
	if output, err := exec.Command("mount", args...).CombinedOutput(); err != nil {
		return fmt.Errorf("%s", strings.TrimSpace(string(output)))
	}
	return nil
}

func isMountPoint(path string) bool {
	var here, parent unix.Stat_t
	return unix.Stat(path, &here) == nil && unix.Stat(filepath.Dir(path), &parent) == nil && here.Dev != parent.Dev
}

// buildLayer lays guest/android's files out as an overlayfs layer, with a whiteout for each path it removes.
func buildLayer() (string, error) {
	layer := filepath.Join(runtime, "layer")
	os.RemoveAll(layer)
	if err := os.MkdirAll(filepath.Join(layer, "vendor"), 0o755); err != nil {
		return "", err
	}
	if output, err := exec.Command("cp", "-a", tugLayer+"/overlay/.", layer).CombinedOutput(); err != nil {
		return "", fmt.Errorf("android layer: %s", output)
	}
	if hasGPU() {
		if output, err := exec.Command("cp", "-a", tugLayer+"/gpu/.", layer).CombinedOutput(); err != nil {
			return "", fmt.Errorf("android gpu layer: %s", output)
		}
	}
	removed, err := os.ReadFile(filepath.Join(tugLayer, "remove"))
	if err != nil {
		return "", err
	}
	for _, line := range strings.Split(string(removed), "\n") {
		path := strings.TrimSpace(line)
		if path == "" || strings.HasPrefix(path, "#") {
			continue
		}
		whiteout := filepath.Join(layer, path)
		os.MkdirAll(filepath.Dir(whiteout), 0o755)
		os.RemoveAll(whiteout)
		if err := unix.Mknod(whiteout, unix.S_IFCHR, 0); err != nil {
			return "", fmt.Errorf("whiteout %s: %w", path, err)
		}
	}
	return layer, nil
}

// installed returns the unzipped image, fetching it the first time: the newest release in Waydroid's OTA feed,
// checked against the feed's SHA-256. The release is then kept, so a start never waits on the network.
func installed(wanted image) (string, error) {
	folder := filepath.Join(home, "images")
	known := filepath.Join(folder, wanted.kind+".json")
	var chosen release
	if data, err := os.ReadFile(known); err == nil {
		if err := json.Unmarshal(data, &chosen); err != nil {
			return "", err
		}
	} else {
		var err error
		if chosen, err = newest(wanted.feed); err != nil {
			return "", err
		}
	}
	path := filepath.Join(folder, chosen.SHA256+".img")
	if _, err := os.Stat(path); err == nil {
		return path, nil
	}
	if err := os.MkdirAll(folder, 0o755); err != nil {
		return "", err
	}
	archive := filepath.Join(folder, chosen.SHA256+".zip")
	if err := download(chosen, archive); err != nil {
		return "", err
	}
	if err := unzip(archive, wanted.kind+".img", path); err != nil {
		return "", err
	}
	os.Remove(archive)
	data, _ := json.Marshal(chosen)
	return path, os.WriteFile(known, data, 0o644)
}

func newest(feed string) (release, error) {
	response, err := http.Get(feed)
	if err != nil {
		return release{}, err
	}
	defer response.Body.Close()
	var listed struct{ Response []release }
	if err := json.NewDecoder(response.Body).Decode(&listed); err != nil || len(listed.Response) == 0 {
		return release{}, fmt.Errorf("unreadable Android feed %s", feed)
	}
	best := listed.Response[0]
	for _, each := range listed.Response {
		if each.Datetime > best.Datetime {
			best = each
		}
	}
	return best, nil
}

// An archive already in place, say copied in by hand, is used when its checksum matches.
func download(chosen release, archive string) error {
	if checksum(archive) == chosen.SHA256 {
		return nil
	}
	response, err := http.Get(chosen.URL)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	file, err := os.Create(archive + ".part")
	if err != nil {
		return err
	}
	_, err = io.Copy(file, response.Body)
	file.Close()
	if err != nil {
		return err
	}
	if sum := checksum(archive + ".part"); sum != chosen.SHA256 {
		os.Remove(archive + ".part")
		return fmt.Errorf("%s: SHA-256 %s, the feed says %s", chosen.Filename, sum, chosen.SHA256)
	}
	return os.Rename(archive+".part", archive)
}

func checksum(path string) string {
	file, err := os.Open(path)
	if err != nil {
		return ""
	}
	defer file.Close()
	hash := sha256.New()
	if _, err := io.Copy(hash, file); err != nil {
		return ""
	}
	return hex.EncodeToString(hash.Sum(nil))
}

func unzip(archive, name, target string) error {
	reader, err := zip.OpenReader(archive)
	if err != nil {
		return err
	}
	defer reader.Close()
	for _, entry := range reader.File {
		if entry.Name != name {
			continue
		}
		source, err := entry.Open()
		if err != nil {
			return err
		}
		defer source.Close()
		file, err := os.Create(target + ".part")
		if err != nil {
			return err
		}
		_, err = io.Copy(file, source)
		file.Close()
		if err != nil {
			return err
		}
		return os.Rename(target+".part", target)
	}
	return fmt.Errorf("%s has no %s", archive, name)
}
