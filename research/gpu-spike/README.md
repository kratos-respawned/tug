# GPU spike leftovers

What was worth keeping from `~/hehe/tug-gpu-spike` (desktop Linux guest, Venus over virgl) and `~/hehe/tug-android-gpu-spike` (Android guest), saved before the Mac was reset on 2026-12-18.

- `*/patches/*.patch`: each fork's uncommitted changes, new files included. `BASES.txt` names the upstream and the commit they apply to. To get a fork back: clone the upstream, check out that commit, `git apply --binary <name>.patch`.
- `desktop/`: build and check scripts (`build-kk.sh`, `cmd.sh`), the C probes (`host_device.c`, `venus_check.c`), build and run logs, the SuperTuxKart config, and the frame timing results from the Fedora desktop guest.
- `android/android-cross.txt`: the meson cross file for the Android build of Mesa.

Left out because they rebuild from the above: the Fedora guest disk (`disk.raw`, 8.3 GB), the `mesa-full.git` clone, build folders, Python venvs, the compiled probes and the KosmicKrisp dylib. The guest's SSH key was left out on purpose.
