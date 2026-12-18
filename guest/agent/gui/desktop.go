package gui

import (
	"encoding/json"
	"fmt"
	"io"
	"log"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"golang.org/x/sys/unix"
)

// An app a machine offers through a .desktop file; tugd makes a Mac launcher of each (research/linux-gui-plan.md, 2.6).
type App struct {
	Machine string   `json:"machine"`
	ID      string   `json:"id"`
	Name    string   `json:"name"`
	Command []string `json:"command"`
	Icon    string   `json:"icon,omitempty"`
	WMClass string   `json:"wmClass,omitempty"`
	// Set for an Android app: Machine is then the instance, ID the activity's component and Icon a hash of the picture.
	Android bool `json:"android,omitempty"`
}

// The machines package sets this: each machine's name and its user's home inside it.
var MachineHomes func() map[string]string

const (
	maxEntry = 1 << 20
	maxIcon  = 8 << 20
	// Lets a package manager finish renaming its files before the folders are read again.
	settleTime = 300 * time.Millisecond
	// Where a scalable icon ranks among fixed sizes: above 256 pixels, below 512.
	scalableRank = 384
)

var (
	appsMutex   sync.Mutex
	apps        []App
	machineApps []App
	// Per Android instance, its launcher apps and their icons as PNG.
	androidApps  = map[string][]App{}
	androidIcons = map[string]map[string][]byte{}
	appWatchers  = map[chan struct{}]bool{}
	lookAgain    = make(chan struct{}, 1)
)

// Most important first: a user's own entry hides the system's entry with the same id.
func appFolders(home string) []string {
	return []string{
		home + "/.local/share/applications",
		home + "/.local/share/flatpak/exports/share/applications",
		"/var/lib/flatpak/exports/share/applications",
		"/usr/local/share/applications",
		"/usr/share/applications",
		"/var/lib/snapd/desktop/applications",
	}
}

func iconFolders(home string) []string {
	return []string{
		home + "/.local/share/icons",
		home + "/.local/share/flatpak/exports/share/icons",
		"/var/lib/flatpak/exports/share/icons",
		"/usr/local/share/icons",
		"/usr/share/icons",
		"/var/lib/snapd/desktop/icons",
	}
}

// MachinesChanged has the apps looked for again, after a machine was created or deleted.
func MachinesChanged() {
	select {
	case lookAgain <- struct{}{}:
	default:
	}
}

// WatchApps writes every machine's apps at once and after each change, until the host hangs up.
func WatchApps(host io.Writer) {
	changed := make(chan struct{}, 1)
	changed <- struct{}{}
	appsMutex.Lock()
	appWatchers[changed] = true
	appsMutex.Unlock()
	defer func() {
		appsMutex.Lock()
		delete(appWatchers, changed)
		appsMutex.Unlock()
	}()
	last := ""
	for range changed {
		appsMutex.Lock()
		found := apps
		appsMutex.Unlock()
		if found == nil {
			continue
		}
		data, _ := json.Marshal(found)
		if text := string(data); text != last {
			if _, err := fmt.Fprintf(host, "apps %s\n", text); err != nil {
				return
			}
			last = text
		}
	}
}

// Icon reads an app's icon file from its machine, and says whether it is png or svg.
func Icon(machine, id string) (string, []byte, error) {
	appsMutex.Lock()
	if icon, ok := androidIcons[machine][id]; ok {
		appsMutex.Unlock()
		return "png", icon, nil
	}
	path := ""
	for _, app := range apps {
		if app.Machine == machine && app.ID == id {
			path = app.Icon
		}
	}
	appsMutex.Unlock()
	if path == "" {
		return "", nil, fmt.Errorf("%s has no icon for %s", machine, id)
	}
	root, err := os.Open(MachineRoot(machine))
	if err != nil {
		return "", nil, err
	}
	defer root.Close()
	data, err := readInside(root, path, maxIcon)
	return strings.TrimPrefix(filepath.Ext(path), "."), data, err
}

func findApp(machine, id string) (App, error) {
	appsMutex.Lock()
	defer appsMutex.Unlock()
	for _, app := range apps {
		if app.Machine == machine && app.ID == id {
			return app, nil
		}
	}
	return App{}, fmt.Errorf("%s has no app %s", machine, id)
}

// watchApps reads the apps of every machine, and again whenever a folder they live in changes.
func watchApps() {
	inotify, err := unix.InotifyInit1(unix.IN_CLOEXEC)
	if err != nil {
		log.Print(err)
		return
	}
	go func() {
		events := make([]byte, 64<<10)
		for {
			if _, err := unix.Read(inotify, events); err != nil && err != unix.EINTR {
				log.Print(err)
				return
			}
			MachinesChanged()
		}
	}()
	const changes = unix.IN_CREATE | unix.IN_DELETE | unix.IN_MOVED_FROM | unix.IN_MOVED_TO | unix.IN_CLOSE_WRITE |
		unix.IN_DELETE_SELF | unix.IN_MOVE_SELF | unix.IN_ONLYDIR
	watched := map[string]int{}
	for {
		found := []App{}
		wanted := map[string]bool{}
		for machine, home := range MachineHomes() {
			rootfs := MachineRoot(machine)
			found = append(found, scanApps(machine, rootfs, home)...)
			for _, folder := range appFolders(home) {
				wanted[nearestFolder(rootfs, folder)] = true
			}
		}
		// Added again each time, since a folder that was deleted and made anew is a new watch.
		for path := range wanted {
			if wd, err := unix.InotifyAddWatch(inotify, path, changes); err == nil {
				watched[path] = wd
			}
		}
		for path, wd := range watched {
			if !wanted[path] {
				unix.InotifyRmWatch(inotify, uint32(wd))
				delete(watched, path)
			}
		}
		publish(found)
		<-lookAgain
		time.Sleep(settleTime)
		select {
		case <-lookAgain:
		default:
		}
	}
}

func publish(found []App) {
	appsMutex.Lock()
	defer appsMutex.Unlock()
	machineApps = found
	tellAppWatchers()
}

// SetAndroidApps replaces an instance's launcher apps; nil removes them.
func SetAndroidApps(instance string, found []App, icons map[string][]byte) {
	appsMutex.Lock()
	defer appsMutex.Unlock()
	if found == nil {
		delete(androidApps, instance)
		delete(androidIcons, instance)
	} else {
		androidApps[instance], androidIcons[instance] = found, icons
	}
	tellAppWatchers()
}

// The caller holds appsMutex.
func tellAppWatchers() {
	if machineApps == nil {
		return
	}
	apps = append([]App{}, machineApps...)
	instances := make([]string, 0, len(androidApps))
	for instance := range androidApps {
		instances = append(instances, instance)
	}
	sort.Strings(instances)
	for _, instance := range instances {
		apps = append(apps, androidApps[instance]...)
	}
	for watcher := range appWatchers {
		select {
		case watcher <- struct{}{}:
		default:
		}
	}
}

// nearestFolder is the folder itself when it exists, otherwise the closest folder above it in the machine.
func nearestFolder(rootfs, folder string) string {
	for ; folder != "/" && folder != "."; folder = filepath.Dir(folder) {
		if info, err := os.Stat(filepath.Join(rootfs, folder)); err == nil && info.IsDir() {
			break
		}
	}
	return filepath.Join(rootfs, folder)
}

// scanApps lists a machine's visible apps, sorted by id.
func scanApps(machine, rootfs, home string) []App {
	root, err := os.Open(rootfs)
	if err != nil {
		return nil
	}
	defer root.Close()
	seen := map[string]bool{}
	found := []App{}
	for _, folder := range appFolders(home) {
		for id, path := range desktopFiles(root, folder, "") {
			if seen[id] {
				continue
			}
			seen[id] = true
			data, err := readInside(root, path, maxEntry)
			if err != nil {
				continue
			}
			app, ok := parseEntry(string(data))
			if !ok {
				continue
			}
			command, ok := splitExec(app.exec, app, path)
			if !ok || len(command) == 0 {
				continue
			}
			found = append(found, App{Machine: machine, ID: id, Name: app.name, Command: command,
				Icon: findIcon(root, app.icon, home), WMClass: app.wmClass})
		}
	}
	sort.Slice(found, func(i, j int) bool { return found[i].ID < found[j].ID })
	return found
}

// desktopFiles maps the id of each .desktop file under folder to its path; a file in a subfolder has the
// subfolder's name and a dash in front of its id, as the desktop entry specification says.
func desktopFiles(root *os.File, folder, prefix string) map[string]string {
	files := map[string]string{}
	dir, err := openInside(root, folder, unix.O_RDONLY|unix.O_DIRECTORY)
	if err != nil {
		return files
	}
	entries, _ := dir.ReadDir(-1)
	dir.Close()
	for _, entry := range entries {
		path := folder + "/" + entry.Name()
		if entry.IsDir() {
			for id, inner := range desktopFiles(root, path, prefix+entry.Name()+"-") {
				files[id] = inner
			}
		} else if id, ok := strings.CutSuffix(entry.Name(), ".desktop"); ok {
			files[prefix+id] = path
		}
	}
	return files
}

type desktopEntry struct {
	name, exec, icon, wmClass string
}

// parseEntry reads the main group of a .desktop file, and says whether it is an app to show on the Mac: not
// hidden, not a terminal program, not limited to some Linux desktop.
func parseEntry(text string) (desktopEntry, bool) {
	values := map[string]string{}
	main := false
	for _, line := range strings.Split(text, "\n") {
		line = strings.TrimSpace(line)
		if line == "" || line[0] == '#' {
			continue
		}
		if line[0] == '[' {
			main = line == "[Desktop Entry]"
			continue
		}
		key, value, found := strings.Cut(line, "=")
		key = strings.TrimSpace(key)
		if _, seen := values[key]; main && found && !seen {
			values[key] = unescape(strings.TrimSpace(value))
		}
	}
	shown := values["Type"] == "Application" && values["NoDisplay"] != "true" && values["Hidden"] != "true" &&
		values["Terminal"] != "true" && values["OnlyShowIn"] == "" && values["Name"] != "" && values["Exec"] != ""
	return desktopEntry{name: values["Name"], exec: values["Exec"], icon: values["Icon"], wmClass: values["StartupWMClass"]}, shown
}

func unescape(value string) string {
	return strings.NewReplacer(`\s`, " ", `\n`, "\n", `\t`, "\t", `\r`, "\r", `\\`, `\`).Replace(value)
}

// splitExec turns an Exec value into arguments. The app starts with no files, so %f, %u and their kin
// expand to nothing.
func splitExec(exec string, app desktopEntry, file string) ([]string, bool) {
	var args []string
	var current strings.Builder
	started, quoted := false, false
	for i := 0; i < len(exec); i++ {
		c := exec[i]
		switch {
		case quoted && c == '\\' && i+1 < len(exec) && strings.IndexByte("\"`$\\", exec[i+1]) >= 0:
			i++
			current.WriteByte(exec[i])
		case c == '"':
			quoted, started = !quoted, true
		case !quoted && (c == ' ' || c == '\t'):
			if started {
				args = append(args, current.String())
				current.Reset()
				started = false
			}
		case !quoted && c == '%' && i+1 < len(exec):
			i++
			switch exec[i] {
			case '%':
				current.WriteByte('%')
				started = true
			case 'i':
				if app.icon != "" {
					args = append(args, "--icon", app.icon)
				}
			case 'c':
				current.WriteString(app.name)
				started = true
			case 'k':
				current.WriteString(file)
				started = true
			}
		default:
			current.WriteByte(c)
			started = true
		}
	}
	if quoted {
		return nil, false
	}
	if started {
		args = append(args, current.String())
	}
	return args, true
}

// findIcon finds the file of an Icon value: an absolute path, else the largest hicolor icon of that name in the
// first icon folder that has one, else one in /usr/share/pixmaps.
func findIcon(root *os.File, icon, home string) string {
	if icon == "" {
		return ""
	}
	if strings.HasPrefix(icon, "/") {
		if isFileInside(root, icon) {
			return icon
		}
		return ""
	}
	name := strings.TrimSuffix(strings.TrimSuffix(icon, ".png"), ".svg")
	for _, folder := range iconFolders(home) {
		theme := folder + "/hicolor"
		dir, err := openInside(root, theme, unix.O_RDONLY|unix.O_DIRECTORY)
		if err != nil {
			continue
		}
		sizes, _ := dir.Readdirnames(-1)
		dir.Close()
		best, bestRank := "", 0
		for _, size := range sizes {
			for _, extension := range []string{".png", ".svg"} {
				path := theme + "/" + size + "/apps/" + name + extension
				if rank := iconRank(size, extension); rank > bestRank && isFileInside(root, path) {
					best, bestRank = path, rank
				}
			}
		}
		if best != "" {
			return best
		}
	}
	for _, extension := range []string{".png", ".svg"} {
		if path := "/usr/share/pixmaps/" + name + extension; isFileInside(root, path) {
			return path
		}
	}
	return ""
}

// iconRank is the pixel width of a hicolor size folder such as 256x256 or 256x256@2.
func iconRank(size, extension string) int {
	if size == "scalable" {
		if extension == ".svg" {
			return scalableRank
		}
		return 0
	}
	if extension != ".png" {
		return 0
	}
	var width, height, scale int
	if n, _ := fmt.Sscanf(size, "%dx%d@%d", &width, &height, &scale); n == 3 {
		return width * scale
	}
	return width
}

// The machine's own symbolic links point into the machine, never at the VM's files.
func openInside(root *os.File, path string, flags int) (*os.File, error) {
	fd, err := unix.Openat2(int(root.Fd()), path, &unix.OpenHow{Flags: uint64(flags | unix.O_CLOEXEC),
		Resolve: unix.RESOLVE_IN_ROOT | unix.RESOLVE_NO_MAGICLINKS})
	if err != nil {
		return nil, err
	}
	return os.NewFile(uintptr(fd), path), nil
}

func isFileInside(root *os.File, path string) bool {
	file, err := openInside(root, path, unix.O_PATH)
	if err != nil {
		return false
	}
	defer file.Close()
	info, err := file.Stat()
	return err == nil && info.Mode().IsRegular()
}

func readInside(root *os.File, path string, limit int64) ([]byte, error) {
	file, err := openInside(root, path, unix.O_RDONLY)
	if err != nil {
		return nil, err
	}
	defer file.Close()
	data, err := io.ReadAll(io.LimitReader(file, limit+1))
	if err == nil && int64(len(data)) > limit {
		err = fmt.Errorf("%s is larger than %d bytes", path, limit)
	}
	return data, err
}
