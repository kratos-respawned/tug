package labels

import (
	"encoding/json"
	"errors"
	"os"
)

// Of reads a container's labels from dockerd's own record, which exists before the container starts.
func Of(id string) (map[string]string, error) {
	data, err := os.ReadFile("/var/lib/docker/containers/" + id + "/config.v2.json")
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	var container struct {
		Config struct{ Labels map[string]string }
	}
	if err := json.Unmarshal(data, &container); err != nil {
		return nil, err
	}
	return container.Config.Labels, nil
}
