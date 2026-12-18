package android

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func useHome(t *testing.T) {
	saved := home
	home = t.TempDir()
	t.Cleanup(func() { home = saved })
	os.MkdirAll(filepath.Join(home, "images"), 0o755)
	for kind, sha := range map[string]string{"system": "a7806741ea8ca5be917d", "vendor": "b634f6376cd20accfa83"} {
		data, _ := json.Marshal(release{SHA256: sha})
		os.WriteFile(filepath.Join(home, "images", kind+".json"), data, 0o644)
	}
}

func write(t *testing.T, path, text string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(text), 0o600); err != nil {
		t.Fatal(err)
	}
}

func TestNewInstancesStartFromTheFirstBoot(t *testing.T) {
	useHome(t)
	first, err := create("first")
	if err != nil {
		t.Fatal(err)
	}
	if !isEmpty(first.data()) {
		t.Fatal("with no template yet, /data should start empty for Android's own first boot")
	}
	write(t, filepath.Join(first.data(), "system", "packages.xml"), "<packages/>")
	write(t, filepath.Join(first.data(), "system", "users", "0", "settings_ssaid.xml"), "first's Android ID key")
	if err := makeTemplate(first); err != nil {
		t.Fatal(err)
	}
	write(t, filepath.Join(first.data(), "app", "installed-later.apk"), "")

	second, err := create("second")
	if err != nil {
		t.Fatal(err)
	}
	if text, _ := os.ReadFile(filepath.Join(second.data(), "system", "packages.xml")); string(text) != "<packages/>" {
		t.Errorf("packages.xml %q, want the first boot's", text)
	}
	if _, err := os.Stat(filepath.Join(second.data(), "system", "users", "0", "settings_ssaid.xml")); err == nil {
		t.Error("the copy kept the first instance's Android ID key")
	}
	if _, err := os.Stat(filepath.Join(second.data(), "app", "installed-later.apk")); err == nil {
		t.Error("the copy has what the first instance did after its first boot")
	}
	if second.Slot != 1 {
		t.Errorf("second in slot %d, want 1", second.Slot)
	}
}

func TestSpareIsHandedOutWithItsSlot(t *testing.T) {
	useHome(t)
	lifecycle.Lock()
	// The next spare's boot waits for the lock, and with nobody wanting one it does nothing.
	defer func() {
		wantSpare = false
		lifecycle.Unlock()
	}()
	spare, err := create(spareName)
	if err != nil {
		t.Fatal(err)
	}
	write(t, filepath.Join(spare.data(), "system", "packages.xml"), "booted")
	if user, _ := create("pixel"); user.Slot == spare.Slot {
		t.Fatalf("a user's instance took the spare's slot %d", spare.Slot)
	}
	if listed, _ := Answer([]string{"list"}); listed != `[{"name":"pixel","state":"stopped","address":"192.168.240.3","adbPort":15566}]` {
		t.Errorf("list %s, want the spare hidden", listed)
	}
	if handed, _ := handOutSpare("phone"); handed {
		t.Fatal("a stopped spare was handed out")
	}

	booted := &running{pid: 4242}
	instances[spareName] = booted
	t.Cleanup(func() { delete(instances, "phone") })
	// The test's container has no ksm or cgroup files to write, so only the hand-out itself is checked.
	if handed, _ := handOutSpare("phone"); !handed {
		t.Fatal("the running spare was not handed out")
	}
	phone, err := load("phone")
	if err != nil {
		t.Fatal(err)
	}
	if phone.Slot != spare.Slot || !phone.Running || phone.AdbPort() != 15565 {
		t.Errorf("handed out as %+v, adb port %d, want the spare's slot 0, running", phone, phone.AdbPort())
	}
	if text, _ := os.ReadFile(filepath.Join(phone.data(), "system", "packages.xml")); string(text) != "booted" {
		t.Errorf("phone's /data has %q, want the spare's", text)
	}
	if pid, ok := runningPid("phone"); !ok || pid != 4242 {
		t.Errorf("phone runs as %d, want the spare's init", pid)
	}
	if _, ok := runningPid(spareName); ok {
		t.Error("the spare is still listed as running")
	}
	if _, err := read(spareName); err == nil {
		t.Error("the spare's folder is still there")
	}
}

func TestDeletingAStoppedInstanceFreesItsSlotAndLeavesTheSpare(t *testing.T) {
	useHome(t)
	for _, name := range []string{"work", spareName, "throwaway"} {
		if _, err := create(name); err != nil {
			t.Fatal(err)
		}
	}
	closed, err := remove("throwaway")
	if err != nil || len(closed) != 0 {
		t.Fatalf("delete: %v, closed %v", err, closed)
	}
	if _, err := read("throwaway"); err == nil {
		t.Error("the instance is still there")
	}
	if next, _ := create("next"); next.Slot != 2 {
		t.Errorf("the next instance got slot %d, want the deleted one's 2", next.Slot)
	}
	if _, err := remove(spareName); err == nil {
		t.Error("the spare was deleted")
	}
	if _, err := read(spareName); err != nil {
		t.Errorf("the spare is gone: %v", err)
	}
}
