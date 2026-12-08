package machines

import (
	"bytes"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"

	"tug/gui"
)

func init() {
	gui.InMachine = runProgram
	gui.MachineRoot = func(name string) string { return filepath.Join(directory(name), "rootfs") }
	gui.MachineHomes = func() map[string]string {
		homes := map[string]string{}
		for _, machine := range all() {
			if account, err := lookUp(machine); err == nil {
				homes[machine.Name] = account.home
			}
		}
		return homes
	}
}

// runProgram starts a GUI program as the machine's user, or as the user asked for.
func runProgram(name, userName string, args []string, directory string, env []string, output *os.File) (*exec.Cmd, error) {
	machine, err := load(name)
	if err != nil {
		return nil, err
	}
	lifecycle.Lock()
	err = start(name)
	lifecycle.Unlock()
	if err != nil {
		return nil, err
	}
	if userName != "" {
		machine.User = userName
	}
	account, err := lookUp(machine)
	if err != nil {
		return nil, err
	}
	spec, err := json.Marshal(account.process(machine, args, directory, append(account.runtimeDir(name), env...)))
	if err != nil {
		return nil, err
	}
	command := exec.Command(runc, "--root", runcRoot, "exec", "--process", "/proc/self/fd/0", name)
	command.Stdin = bytes.NewReader(spec)
	command.Stdout, command.Stderr = output, output
	return command, command.Start()
}
