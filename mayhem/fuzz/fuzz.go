// Package fuzz is the go-fuzz harness for github.com/commander-cli/cmd.
//
// The library wraps os/exec. Untrusted input is the command string, the environment
// variables, the working directory and the timeout. To keep execution harmless the base
// command is never a shell: WithCustomBaseCommand appends the command string as a single
// argument to /bin/echo (or /bin/sleep for the timeout/kill path), so fuzz bytes are
// never interpreted as a script.
package fuzz

import (
	"bytes"
	"os/exec"
	"time"

	"github.com/commander-cli/cmd"
)

// Fuzz layout: data[0] = option flags, data[1] = timeout selector, rest = lines:
// line 0 = command string, following lines = "KEY=VALUE" environment entries.
func Fuzz(data []byte) int {
	if len(data) < 2 {
		return -1
	}
	flags, tsel := data[0], data[1]
	lines := bytes.Split(data[2:], []byte("\n"))
	command := string(lines[0])

	var opts []func(*cmd.Command)

	// Base command: echo for output, sleep for the timeout/kill path.
	if flags&1 == 0 {
		opts = append(opts, cmd.WithCustomBaseCommand(exec.Command("/bin/echo")))
	} else {
		// sleep's argument is a fuzz-chosen fraction of a second, never raw input.
		command = "0.0" + string('0'+rune(tsel%10))
		opts = append(opts, cmd.WithCustomBaseCommand(exec.Command("/bin/sleep")))
	}

	env := cmd.EnvVars{}
	for _, l := range lines[1:] {
		kv := bytes.SplitN(l, []byte("="), 2)
		if len(kv) == 2 {
			env[string(kv[0])] = string(kv[1])
		}
	}
	if flags&2 != 0 {
		opts = append(opts, cmd.WithInheritedEnvironment(env))
	} else {
		opts = append(opts, cmd.WithEnvironmentVariables(env))
	}

	switch (flags >> 2) & 3 {
	case 1:
		opts = append(opts, cmd.WithWorkingDir("/tmp"))
	case 2:
		opts = append(opts, cmd.WithWorkingDir(string(lines[len(lines)-1])))
	}

	switch (flags >> 4) & 3 {
	case 0:
		opts = append(opts, cmd.WithTimeout(time.Duration(tsel)*time.Millisecond))
	case 1:
		opts = append(opts, cmd.WithTimeout(time.Minute))
	case 2:
		opts = append(opts, cmd.WithoutTimeout)
	}

	c := cmd.NewCommand(command, opts...)
	c.AddEnv("FUZZ", command)
	if err := c.Execute(); err != nil {
		return 0
	}
	_ = c.Executed()
	_ = c.Stdout()
	_ = c.Stderr()
	_ = c.Combined()
	_ = c.ExitCode()
	return 1
}
